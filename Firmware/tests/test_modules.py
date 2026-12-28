"""System modules (drivers, libraries, services): extension tables, interfaces,
dependencies, init/shutdown, the block interface and the FDC.P65 driver.

Needs an EXRAM build with its map and appartus_p65 listing, ca65/ld65 on PATH
and a Studio CLI with the 82077AA model (fdc command). The examples are built
into a temporary directory.
"""

import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

from test_p65 import frame, start
from test_resident import FIRMWARE, RESULTS, Apps, Resident, patched
from p65_format import MODULE_TYPES, build_image

sys.path.insert(0, str(FIRMWARE.parent / "examples" / "p65"))
from build_examples import build

IFACE_FLOPPY, IFACE_LIB, IFACE_PROBE = 0x10, 0x40, 0x20
FIND, CALL, UNLOAD = 0xFFA5, 0xFFA8, 0xFFAB
DOR, MOTORS_OFF = 0xC0E2, 0x0C
SECTORS = 2880

# A driver exporting $20 version 2 and requiring TESTLIB. init records its
# arguments and calls into the library; RESULTS+$30/$31 make init or shutdown fail.
PROBE_DRIVER = """
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    JMP nothing             ; $8040
    JMP init                ; $8043
    JMP shutdown            ; $8046
    .byte 1, 2, 1           ; $8049: two exports, one requirement
    .byte $20, 2, 0
    .addr nothing
    .byte $21, 1, 0
    .addr nothing
    .byte $40, 1
nothing:
    CLC
    RTS
init:
    SAVEREGS RESULTS
    JSR OS_EXRAM_BANK
    STA RESULTS+4
    JSR OS_MOD_CURRENT
    STA RESULTS+5
    LDA #2
    LDY #3
    JSR OS_IFACE_CALL
    .byte $40, 1
    STA RESULTS+6           ; 5
    LDX #1
    JSR OS_MOD_UNLOAD       ; the manager is busy while loading
    STA RESULTS+7
    INC RESULTS+8
    LDA RESULTS+$30
    CMP #1                  ; C=1 (failure) when the flag is set
    RTS
shutdown:
    INC RESULTS+9
    LDA RESULTS+$31
    CMP #1
    RTS
"""

# An application requiring $20 with the given minimum version; tries to unload
# itself and its provider.
PROBE_APP = """
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    JMP main                ; $8040
    .byte 1, 0, 1           ; $8043
    .byte $20, VERSION
main:
    JSR OS_MOD_CURRENT
    TAX
    JSR OS_MOD_UNLOAD
    STA RESULTS+$0A
    LDA #$20
    LDY #1
    JSR OS_IFACE_FIND
    STX RESULTS+$0B
    JSR OS_MOD_UNLOAD
    STA RESULTS+$0C
    CLC
    RTS
"""


def xload(machine, data, expected=b"EXRAM OK"):
    """XLOAD SERIAL of a whole image; init may take much longer than usual."""
    start(machine.studio)
    for i in range(0, len(data), 128):
        assert machine.send(frame((i // 128 + 1) & 255, data[i:i + 128])) == b"\x06", i
    result = machine.finish(machine.send(b"\x04", 4000000))
    assert expected in result, (expected, result)
    return result


def lines(result, *expected):
    text = result.decode("latin1").splitlines()
    for line in expected:
        assert line in text, (line, text)


def registers(machine, call, a=0, x=0, y=0):
    """Run JSR call (with inline bytes) from GO; returns (carry, A, X, Y)."""
    program = bytes((0xA9, a, 0xA2, x, 0xA0, y)) + call + bytes(
        (0x08, 0x8D, 0x00, 0x32, 0x8E, 0x01, 0x32, 0x8C, 0x02, 0x32,
         0x68, 0x8D, 0x03, 0x32, 0x60))
    machine.poke(0x3000, *program)
    machine.finish(machine.send("GO 3000\r", 4000000))
    a, x, y, flags = machine.peek(0x3200, 4)
    return flags & 1, a, x, y


def jsr(address, *inline):
    return bytes((0x20, address & 255, address >> 8, *inline))


def test_reference_modules(machine, examples):
    machine.command("XLIST", b"NO P65")
    empty = machine.table()
    xload(machine, examples["MODCLIENT"], b"?MISSING IFACE")
    assert machine.table() == empty and machine.states() == [0] * 8
    for name in ("TESTLIB", "MODCLIENT", "TESTDRV"):
        xload(machine, examples[name])
    lines(machine.command("XLIST", b""), "1 LIB 01 TESTLIB", "2 APP 01 MODCLIENT",
          "3 DRV 01 TESTDRV")
    lines(machine.command("XRUN MODCLIENT"), "TESTLIB MODULE 01 VERSION 01 BANK 00",
          "02+03=05 CALL 01", "10+20=30 CALL 02", "TESTDRV SECTOR 03: 03 02 01 00")
    lines(machine.command("XINFO TESTLIB", b""), "EXP 40 01")
    lines(machine.command("XINFO MODCLIENT", b""), "REQ 40 01 @1")
    machine.command("XDEL TESTLIB", b"?IN USE")
    before = machine.snapshot(1, 2, 3)
    xload(machine, examples["TESTLIB"], b"?CONFLICT")
    xload(machine, examples["TESTDRV"], b"?CONFLICT")
    assert machine.snapshot(1, 2, 3) == before

    machine.finish(machine.send("RESET\r", 1000000))
    lines(machine.command("XRUN MODCLIENT"), "02+03=05 CALL 03")
    machine.command("XDEL TESTDRV")
    lines(machine.command("XRUN MODCLIENT"), "TESTDRV NOT LOADED")
    machine.command("XDEL MODCLIENT")
    machine.command("XDEL TESTLIB")
    assert machine.table() == empty


def test_lifecycle(machine, apps, examples):
    driver = apps.image("PROBE", PROBE_DRIVER, module_type=MODULE_TYPES["driver"],
                        init_address=0x8043, shutdown_address=0x8046,
                        extension_address=0x8049)

    def app(version):
        return apps.image(f"NEED{version}", f"VERSION = {version}\n" + PROBE_APP,
                          extension_address=0x8043)

    xload(machine, driver, b"?MISSING IFACE")
    xload(machine, examples["TESTLIB"])
    owners = machine.table()
    machine.poke(RESULTS, *bytes(0x40))
    machine.poke(RESULTS + 0x30, 1)
    xload(machine, driver, b"?INIT FAILED")
    assert machine.table() == owners and machine.states()[1] == 0
    assert machine.results(8) == [1]
    xload(machine, app(2), b"?MISSING IFACE")

    machine.poke(RESULTS + 0x30, 0)
    xload(machine, driver)
    a, x, y, flags = machine.results(0, 4)
    assert (a, x, y, flags & 1) == (2, 0, 0, 0)
    assert machine.results(4, 4) == [machine.banks_of(2)[0], 2, 5, 0xF7]
    assert machine.results(8) == [2]
    lines(machine.command("XINFO PROBE", b""), "EXP 20 02", "EXP 21 01", "REQ 40 01 @1")
    xload(machine, app(3), b"?MISSING IFACE")       # version too new
    xload(machine, app(2))
    machine.command("XDEL PROBE", b"?IN USE")
    machine.command("XRUN NEED2")
    assert machine.results(0x0A, 3) == [0xF4, 2, 0xF5]  # running; required
    machine.command("XDEL NEED2")
    machine.command("XDEL TESTLIB", b"?IN USE")

    machine.poke(RESULTS + 0x31, 1)
    before = machine.snapshot(1, 2)
    machine.command("XDEL PROBE", b"?REFUSED")
    assert machine.snapshot(1, 2) == before and machine.results(9) == [1]
    machine.serial(apps.counter("KEEP"))
    machine.command("XDEL ALL", b"?REFUSED")        # consumers first, rest stays
    assert machine.states()[:3] == [2, 2, 0]
    machine.poke(RESULTS + 0x31, 0)
    machine.command("XDEL ALL")
    assert machine.results(9) == [3]
    assert machine.states() == [0] * 8


def test_kernel_calls(machine, examples):
    assert registers(machine, jsr(FIND), IFACE_LIB, y=1)[:2] == (1, 0xF3)
    assert registers(machine, jsr(CALL, IFACE_LIB, 1), 2, 0x77, 3) == (1, 0xF3, 0x77, 3)
    xload(machine, examples["TESTLIB"])
    assert registers(machine, jsr(FIND), IFACE_LIB, y=1)[:3] == (0, 1, 1)
    assert registers(machine, jsr(FIND), IFACE_LIB, y=2)[:2] == (1, 0xF3)
    assert registers(machine, jsr(CALL, IFACE_LIB, 1), 2, y=3)[:2] == (0, 5)
    assert registers(machine, jsr(CALL, IFACE_LIB, 2), 2, y=3)[:2] == (1, 0xF3)
    assert registers(machine, jsr(UNLOAD), x=9)[:2] == (1, 0xF0)
    assert registers(machine, jsr(UNLOAD), x=1)[0] == 0
    assert registers(machine, jsr(UNLOAD), x=1)[:2] == (1, 0xF0)
    assert machine.states() == [0] * 8 and machine.table() == [0] * 32


def test_bad_tables(machine, apps):
    good = apps.image("PROBE", PROBE_DRIVER.replace(".byte 1, 2, 1", ".byte 1, 2, 0")
                      .replace(".byte $40, 1\n", ""), module_type=MODULE_TYPES["driver"],
                      extension_address=0x8049)
    xload(machine, good)
    machine.command("XDEL ALL")
    # Offsets in the image: $49 version, $4A exports, $4B requirements, $4C entries.
    cases = [(0x49, 2), (0x4A, 9), (0x4B, 9), (0x4C, 0x21), (0x4C, 0xFF),
             (0x4D, 0), (0x4E, 1), (0x4F, 0, 0x70), (0x4F, 0, 0x80), (0x4F, 0, 0xC0)]
    for offset, *values in cases:
        xload(machine, patched(good, offset, *values), b"?EXRAM")
        assert machine.states() == [0] * 8 and machine.table() == [0] * 32, (offset, values)


def pattern(lba):
    return bytes((lba * 7 + i + (i >> 8)) & 255 for i in range(512))


def raw_disk():
    disk = bytearray(b"".join(pattern(i) for i in range(SECTORS)))
    disk[510:512] = b"\x55\xAA"
    return disk


def fat_disk(name, data):
    """A 1.44 MB FAT12 image with one root file in consecutive clusters."""
    disk = bytearray(SECTORS * 512)
    for offset, value in ((0x0C, 2), (0x0D, 1), (0x0E, 1), (0x10, 2), (0x11, 0xE0),
                          (0x16, 9), (0x18, 18), (0x1A, 2)):
        disk[offset] = value
    disk[510:512] = b"\x55\xAA"
    fat = bytearray(9 * 512)
    clusters = (len(data) + 511) // 512
    for i in range(clusters):
        cluster, value = i + 2, 0xFFF if i == clusters - 1 else i + 3
        offset = cluster + cluster // 2
        if cluster & 1:
            fat[offset] |= (value & 15) << 4
            fat[offset + 1] = value >> 4
        else:
            fat[offset] = value & 255
            fat[offset + 1] |= value >> 8
    disk[512:512 + len(fat)] = fat
    disk[10 * 512:10 * 512 + len(fat)] = fat
    entry = 19 * 512
    disk[entry:entry + 12] = name.ljust(8).encode() + b"P65\x20"
    disk[entry + 26:entry + 28] = (2).to_bytes(2, "little")
    disk[entry + 28:entry + 32] = len(data).to_bytes(4, "little")
    disk[33 * 512:33 * 512 + len(data)] = data
    return disk


def insert(machine, work, disk):
    path = Path(work) / "floppy.img"
    path.write_bytes(disk)
    machine.studio.command(f"fdc insert {path}")


def block(machine, function, lba=0, count=1, buffer=0x4000, unit=0):
    """One block request at $1800; returns (carry, A)."""
    machine.poke(0x1800, unit, 0, *lba.to_bytes(4, "little"), count,
                 *buffer.to_bytes(2, "little"), 0)
    carry, a, x, y = registers(machine, jsr(CALL, IFACE_FLOPPY, 1), 0, function, 0x18)
    return carry, a


def test_fdc_driver(machine, examples, work):
    machine.studio.command("fdc off")
    xload(machine, examples["FDC"], b"?INIT FAILED")
    assert machine.states() == [0] * 8 and machine.table() == [0] * 32

    disk = raw_disk()
    insert(machine, work, disk)
    xload(machine, examples["FDC1440"])
    assert machine.peek(DOR) == [MOTORS_OFF]
    lines(machine.command("XINFO FDC", b""), "EXP 10 01")

    assert block(machine, 0, buffer=0x4000) == (0, 0)
    assert bytes(machine.peek(0x4000, 8)) == bytes((0, 2, 0x40, 0x0B, 0, 0, 2, 0))
    # Head and cylinder changes into an unaligned buffer.
    for lba, count in ((17, 3), (35, 2), (SECTORS - 1, 1)):
        assert block(machine, 1, lba, count, 0x40FF) == (0, 0), lba
        data = bytes(machine.peek(0x40FF, count * 512))
        assert data == bytes(disk[lba * 512:(lba + count) * 512]), lba
        assert machine.peek(DOR) == [MOTORS_OFF]
    # Real block writes across the head boundary, using an unaligned buffer.
    pattern = bytes((i * 13 + 19) & 255 for i in range(1536))
    machine.poke(0x40FF, *pattern)
    assert block(machine, 2, 17, 3, 0x40FF) == (0, 0)
    machine.poke(0x40FF, *bytes(1536))
    assert block(machine, 1, 17, 3, 0x40FF) == (0, 0)
    assert bytes(machine.peek(0x40FF, 1536)) == pattern
    machine.studio.command("fdc wp 1")
    assert block(machine, 2, 17, 1, 0x40FF) == (1, 7)
    machine.studio.command("fdc wp 0")
    machine.studio.command("fdc fail-write 17 1")
    assert block(machine, 2, 17, 1, 0x40FF) == (1, 9)
    machine.poke(0x40FF, *disk[17*512:20*512])
    assert block(machine, 2, 17, 3, 0x40FF) == (0, 0)
    assert machine.peek(DOR) == [MOTORS_OFF]
    assert block(machine, 1, unit=1) == (1, 8)
    assert block(machine, 1, count=0) == (1, 1)
    assert block(machine, 1, buffer=0x7F00) == (1, 1)
    assert block(machine, 1, lba=SECTORS - 1, count=2) == (1, 6)
    assert block(machine, 5) == (1, 1)

    xload(machine, examples["FDCTEST"])
    passed = ("DRIVER MODULE 01 VERSION 01", "STATUS 03 MEDIA",
              "SECTOR 0200 COUNT 00000B40", "RECALIBRATE OK",
              "READ 0000 OK SIGNATURE 55AA", "READ 0012 OK", "READ 0B3F OK",
              "REPEAT 0000 IDENTICAL", "ERRORS 06 08 01", "BANK RESTORED",
              "OTHER MODULES UNCHANGED", "FDCTEST PASSED")
    lines(machine.command("XRUN FDCTEST", steps=4000000), *passed)
    machine.command("XDEL FDC", b"?IN USE")
    machine.studio.command("fdc fail 18 2")             # retried
    lines(machine.command("XRUN FDCTEST", steps=4000000), *passed)
    machine.studio.command("fdc fail 18 20")
    lines(machine.command("XRUN FDCTEST", steps=4000000), "READ 0012 ERROR 05",
          "READ 0B3F OK", "FDCTEST FAILED")
    machine.studio.command("fdc fail 0 0")
    # A missing requested sector with a readable ID is still a read error.
    machine.studio.command("fdc fail-missing 18 3")
    assert block(machine, 1, 18, 1, 0x40FF) == (1, 5)
    machine.studio.command("fdc fail 0 0")
    machine.studio.command("fdc wp 1")
    lines(machine.command("XRUN FDCTEST", steps=4000000), "STATUS 07 MEDIA WRITE PROTECTED",
          "FDCTEST PASSED")
    machine.studio.command("fdc wp 0")
    machine.studio.command("fdc eject")
    # The physical controller may return a result immediately instead of
    # waiting forever for index pulses. Both forms mean unavailable media.
    for mode in (0, 1, 2, 3):
        machine.studio.command(f"fdc empty-mode {mode}")
        lines(machine.command("XRUN FDCTEST", steps=4000000), "STATUS 01 NO MEDIA",
              "NO MEDIA READ 03", "FDCTEST PASSED")
        assert block(machine, 2, 17, 1, 0x40FF) == (1, 3)
        assert machine.peek(DOR) == [MOTORS_OFF]
    machine.studio.command("fdc empty-mode 0")
    machine.command("XDEL ALL")


def test_floppy_load(machine, examples, work):
    """FDCLOAD.P65 loads a library from FAT12 through the resident driver."""
    insert(machine, work, fat_disk("TESTLIB", examples["TESTLIB"]))
    xload(machine, examples["FDC1440"])
    xload(machine, examples["FDCLOAD"])
    result = machine.send("XRUN FDCLOAD\r", 4000000)
    for _ in range(30):
        if b"SELECT" in result:
            break
        result += machine.studio.output(2000000)
    assert b"SELECT" in result, result
    result = machine.finish(machine.send("1", 4000000))
    assert b"CRC OK - LOADED. MODULE 3" in result, result  # a library cannot XRUN
    machine.holds(3, examples["TESTLIB"])
    assert machine.peek(DOR) == [MOTORS_OFF]
    xload(machine, examples["MODCLIENT"])
    lines(machine.command("XRUN MODCLIENT"), "TESTLIB MODULE 03 VERSION 01 BANK 02")
    machine.command("XDEL ALL")


def run(cli, rom, map_path, listing):
    with tempfile.TemporaryDirectory() as work:
        build(Path(work) / "examples")
        examples = {path.stem: path.read_bytes()
                    for path in (Path(work) / "examples").glob("*.P65")}
        apps = Apps(work)
        machine = Resident(cli, rom, map_path, listing)
        try:
            test_reference_modules(machine, examples)
            test_lifecycle(machine, apps, examples)
            test_kernel_calls(machine, examples)
            test_bad_tables(machine, apps)
            test_fdc_driver(machine, examples, work)
            test_floppy_load(machine, examples, work)
        finally:
            machine.studio.close()
    print("system modules OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True)
    parser.add_argument("--rom", required=True)
    parser.add_argument("--map", required=True, type=Path)
    parser.add_argument("--listing", required=True, type=Path)
    args = parser.parse_args()
    run(args.cli, args.rom, args.map, args.listing)
