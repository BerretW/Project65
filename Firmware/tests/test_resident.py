"""Resident module manager: several P65 v2 applications, the call gate, XLIST,
XRUN, XDEL, failed loads, RESET and coexistence with the RAMDisk.

Needs an EXRAM build with its map and appartus_p65 listing, and ca65/ld65 on
PATH for the probe applications. Checks read the bank contents, the ownership
table and the registry, not only the shell messages.
"""

import argparse
from pathlib import Path
import re
import subprocess
import tempfile

from test_exram_bank import APP, KERNEL, P65, RAMDISK, SHELL, Machine
from test_p65 import frame, send_image, start
from p65_format import BANK_SIZE, HEADER_SIZE, build_image

FIRMWARE = Path(__file__).resolve().parents[1]
MOD_OWNER = 0x08
RESULTS = 0x3400                # probe applications report here

PROLOGUE = """.setcpu "65C02"
.include "kernel_api.inc"
RESULTS = $3400
.macro FAR module, logical, target
    JSR OS_MOD_CALL
    .byte module, logical
    .addr target
.endmacro
.macro SAVEREGS at
    STA at
    STX at+1
    STY at+2
    PHP
    PLA
    STA at+3
.endmacro
"""

# Counts its own runs in bank 0 and prints "<tag><count>".
COUNTER = """
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    JSR OS_MOD_CURRENT
    STA RESULTS+$21
    INC counter
    LDA #TAG
    JSR ROM_PUTC
    LDA counter
    ORA #'0'
    JSR ROM_PUTC
    CLC
    RTS
counter: .byte 0
"""

# Bank 0 -> bank 1 -> bank 2 and back, then refused calls.
FAR0 = """
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    STA RESULTS+$20             ; module ID
    LDA #$11
    LDX #$22
    LDY #$33
    SEC
    FAR 0, 1, $8000
    SAVEREGS RESULTS+$10
    JSR OS_EXRAM_BANK
    STA RESULTS+$14
    LDX #0
    LDA #1
    JSR OS_MOD_BANK
    STA RESULTS+$15
    STX RESULTS+$16
    LDA #$EE
    FAR 0, 9, $8000             ; bank outside the module
    SAVEREGS RESULTS+$18
    FAR 0, 1, $7000             ; outside the window
    STA RESULTS+$1C
    FAR 9, 0, $8000             ; no such module
    STA RESULTS+$1D
    FAR 8, 0, $8000             ; empty slot
    STA RESULTS+$1E
    JSR OS_EXRAM_BANK
    STA RESULTS+$1F
    LDA #'F'
    JSR ROM_PUTC
    CLC
    RTS
"""
FAR1 = """
.segment "CODE"
    SAVEREGS RESULTS
    JSR OS_EXRAM_BANK
    STA RESULTS+4
    JSR OS_MOD_CURRENT
    STA RESULTS+5
    LDA marker
    STA RESULTS+6
    LDA #$44
    FAR 0, 2, $8000
    STA RESULTS+7
    JSR OS_EXRAM_BANK
    STA RESULTS+8
    LDA marker
    STA RESULTS+9
    ; copy the marker into this module's own bank 2 at offset $3000
    LDX #0
    LDA #2
    JSR OS_MOD_BANK
    PHA                         ; physical bank of logical 2
    PHX                         ; owner
    LDA #<(marker-$8000)
    STA OS_ZP_RDSRC
    LDA #>(marker-$8000)
    STA OS_ZP_RDSRC+1
    STZ OS_ZP_RDDST
    LDA #$30
    STA OS_ZP_RDDST+1
    LDA #1
    STA OS_ZP_SIZELO
    STZ OS_ZP_SIZEHI
    JSR OS_EXRAM_BANK
    TAX
    PLA
    PLY
    JSR OS_BANK_COPY
    LDA #0
    ROL A
    STA RESULTS+$0D             ; carry of the copy
    LDA #$55
    LDX #$66
    LDY #$77
    CLC
    RTS
marker: .byte $B1
"""
FAR2 = """
.segment "CODE"
    STA RESULTS+$0A
    JSR OS_EXRAM_BANK
    STA RESULTS+$0B
    LDA marker
    STA RESULTS+$0C
    LDA #$99
    SEC
    RTS
marker: .byte $B2
"""

# Calls another resident module's entry; the test patches its ID.
CALLER = """
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    LDA RESULTS+$22
    STA target
    JSR OS_MOD_CALL
target: .byte 0, 0
    .addr $8040
    JSR OS_MOD_CURRENT
    STA RESULTS+$23
    CLC
    RTS
"""

# Leaves through OS_SHELL, keeping a scratch bank that the shell must free.
LEAVE = """
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    LDA #BANK_OWNER_P65
    JSR OS_BANK_ALLOC
    JMP OS_SHELL
"""

SCRATCH = """
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    LDA #BANK_OWNER_P65
    JSR OS_BANK_ALLOC
    STA RESULTS
    LDA #$08
    JSR OS_BANK_ALLOC           ; module owners are not for applications
    LDA #0
    ROL A
    STA RESULTS+1
    SEI
    SED
    SEC                         ; XRUN ignores the carry and restores I and D
    RTS
"""

# Loads an image staged at $4000 through OS_P65_LOAD with a RAM source.
RAM_SOURCE = """
.setcpu "65C02"
.include "kernel_api.inc"
.segment "CODE"
    LDA #<table
    LDX #>table
    JSR OS_P65_LOAD
    STA $3400
    LDA #0
    ROL A
    STA $3401
    RTS
table:
    .byte 0
    .word open, read, close
open:
    STZ done
    CLC
    RTS
read:
    LDA #<$4000
    STA OS_ZP_RDSRC
    LDA #>$4000
    STA OS_ZP_RDSRC+1
    LDA done
    BNE @end
    INC done
    LDA $4008                   ; the image is shorter than 256 bytes
    CLC
    RTS
@end:
    LDA #0
    CLC
    RTS
close:
    LDA #0
    ROL A
    STA $3402                   ; 1 = abort
    CLC
    RTS
done: .byte 0
"""


class Apps:
    def __init__(self, work):
        self.work = Path(work)
        self.count = 0

    def assemble(self, source, config="p65_bank0.cfg", prologue=PROLOGUE):
        self.count += 1
        path = self.work / f"a{self.count}.asm"
        path.write_text(prologue + source, encoding="ascii")
        obj, raw = path.with_suffix(".o"), path.with_suffix(".bin")
        subprocess.run(["ca65", "-I", str(FIRMWARE / "src"), str(path), "-o", str(obj)], check=True)
        cfg = FIRMWARE / "config" / config
        subprocess.run(["ld65", "-C", str(cfg), str(obj), "-o", str(raw)], check=True)
        return raw.read_bytes()

    def image(self, name, *sources, **options):
        banks = [self.assemble(sources[0])]
        banks += [self.assemble(source, "p65_bank.cfg") for source in sources[1:]]
        banks = [bank.ljust(BANK_SIZE, b"\0") for bank in banks[:-1]] + banks[-1:]
        return build_image(banks, name, 0, 0x8040, **options)

    def counter(self, name, tag=None):
        return self.image(name, f"TAG = '{tag or name[0]}'\n" + COUNTER)


def filled(name, banks, fill, last=200):
    """A plain image of the given size, each bank with its own contents."""
    data = [(bytes(HEADER_SIZE) + b"\x18\x60").ljust(BANK_SIZE, bytes((fill,)))]
    data += [bytes((fill ^ i,)) * BANK_SIZE for i in range(1, banks - 1)]
    if banks > 1:
        data.append(bytes((fill ^ (banks - 1),)) * last)
    else:
        data = [bytes(HEADER_SIZE) + b"\x18\x60" + bytes((fill,)) * last]
    return build_image(data, name, 0, 0x8040)


def patched(image, offset, *values):
    """The image with bytes replaced and the CRC recomputed."""
    import zlib
    data = bytearray(image)
    data[offset:offset + len(values)] = bytes(values)
    data[0x10:0x14] = bytes(4)
    data[0x10:0x14] = zlib.crc32(data).to_bytes(4, "little")
    return bytes(data)


class Resident(Machine):
    def __init__(self, cli, rom, map_path, listing, **options):
        super().__init__(cli, rom, map_path, **options)
        text = map_path.read_text(encoding="utf-8")
        self.state_address = int(re.search(r"\bmod_state\s+([0-9A-F]{6})", text)[1], 16)
        self.bank_address = int(re.search(r"\b_ex_bank\s+([0-9A-F]{6})", text)[1], 16)
        self.mod_run_address = int(re.search(r"\b_mod_run\s+([0-9A-F]{6})", text)[1], 16)
        bss = int(re.search(r"^BSS\s+([0-9A-F]{6})", text, re.MULTILINE)[1], 16)
        offset = re.search(r"^appartus_p65\.o:\n(?:    .*\n)*?    BSS +Offs=([0-9A-F]+)",
                           text, re.MULTILINE)
        source = listing.read_text(encoding="utf-8")
        left = re.search(r"^([0-9A-F]{6})r .*\bleft:", source, re.MULTILINE)
        self.left_address = bss + int(offset[1], 16) + int(left[1], 16)
        self.files = {}

    def send(self, data, steps=200000):
        return self.studio.send(data, steps)

    def finish(self, result=b""):
        for _ in range(200):
            if result.endswith(b"> "):
                return result
            result += self.studio.output(2000000)
        raise AssertionError(result[-200:])

    def command(self, line, expected=b"EXRAM OK", steps=200000):
        result = self.finish(self.send(line + "\r", steps))
        assert expected in result, (line, result)
        return result

    def peek(self, address, count=1):
        return self.studio.command(f"read {address:x} {count}")["bytes"]

    def poke(self, address, *values):
        self.studio.command(f"write {address:x} {bytes(values).hex()}")

    def bank(self, bank, count=BANK_SIZE, offset=0):
        data = b""
        while len(data) < count:
            chunk = min(4096, count - len(data))
            data += bytes.fromhex(self.studio.command(
                f"read-bank {bank} {0x8000 + offset + len(data):x} {chunk}")["hex"])
        return data

    def states(self):
        return self.peek(self.state_address, 8)

    def banks_of(self, module):
        return [i for i, owner in enumerate(self.table()) if owner == MOD_OWNER + module - 1]

    def serial(self, data):
        send_image(self.studio, data)
        self.studio.output(200000)

    def rejected(self, data, message=b"?EXRAM"):
        start(self.studio)
        result = self.finish(self.send(frame(1, data[:128])))
        assert result.startswith(b"\x18\x18") and message in result, (message, result)

    def sd_file(self, path, data):
        with tempfile.TemporaryDirectory() as work:
            file = Path(work) / "a.p65"
            file.write_bytes(data)
            self.studio.command(f"sd-import-p65 {path} {file}")

    def sd(self, path, expected=b"EXRAM OK"):
        return self.command(f"XLOAD {path}", expected, 2000000)

    def snapshot(self, *modules):
        """Ownership, registry and the contents of the modules' banks."""
        return (self.table(), self.states(),
                [self.bank(i) for module in modules for i in self.banks_of(module)])

    def holds(self, module, data):
        """Logical bank L of the module contains part L of the image."""
        banks = self.banks_of(module)
        assert len(banks) == data[7], (module, banks)
        for logical, physical in enumerate(banks):
            part = data[logical * BANK_SIZE:(logical + 1) * BANK_SIZE]
            assert self.bank(physical, len(part)) == part, (module, logical, physical)

    def changed(self, module, data):
        """Offsets of logical bank 0 that differ from the image."""
        part = self.bank(self.banks_of(module)[0], min(len(data), BANK_SIZE))
        return {i: b for i, (a, b) in enumerate(zip(data, part)) if a != b}

    def results(self, offset=0, count=1):
        return self.peek(RESULTS + offset, count)


def test_three_applications(machine, apps):
    """A, B, C stay resident, keep their own data and run without reloading."""
    images = {name: apps.counter(name) for name in ("ALPHA", "BETA", "GAMMA")}
    machine.sd_file("/BETA.P65", images["BETA"])
    machine.serial(images["ALPHA"])
    result = machine.sd("BETA.P65")
    assert b"2 APP 01 BETA\r\nEXRAM OK" in result, result
    machine.serial(images["GAMMA"])
    assert machine.banks_of(1) == [0] and machine.banks_of(2) == [1]
    assert machine.banks_of(3) == [2]
    assert machine.states() == [2, 2, 2, 0, 0, 0, 0, 0]
    for module, name in enumerate(images, 1):
        machine.holds(module, images[name])
    listing = machine.command("XLIST", b"")
    assert (b"1 APP 01 ALPHA\r\n2 APP 01 BETA\r\n3 APP 01 GAMMA\r\n> " in listing), listing
    assert b"00/20\r\n1 APP 01 ALPHA" in machine.command("XINFO", b"")
    detail = machine.command("XINFO 2", b"")
    assert b"2 APP 01 BETA\r\n 01 " in detail and b" @ 01\r\n" in detail, detail

    for line, output in (("XRUN 1", b"A1"), ("XRUN BETA", b"B1"), ("XRUN 3", b"G1"),
                         ("XRUN  alpha ", b"A2"), ("XRUN", b"G2"), ("XRUN 2", b"B2")):
        machine.command(line, output + b"EXRAM OK")
    assert machine.results(0x21) == [2]         # the running module's ID
    for module, (name, count) in enumerate((("ALPHA", 2), ("BETA", 2), ("GAMMA", 2)), 1):
        difference = machine.changed(module, images[name])
        assert list(difference.values()) == [count], (name, difference)
    return images


def test_far_calls(machine, apps, images):
    """Logical banks resolve to other physical banks; nesting restores them."""
    far = apps.image("FAR", FAR0, FAR1, FAR2)
    machine.serial(far)
    assert machine.banks_of(4) == [3, 4, 5]
    check_far(machine, far, 4)

    # Delete B: A, C and FAR are untouched, only B's bank is released.
    before = machine.snapshot(1, 3, 4)
    machine.command("XDEL BETA")
    after = machine.snapshot(1, 3, 4)
    assert after[2] == before[2] and after[0][1] == 0
    assert after[0] == [o if o != MOD_OWNER + 1 else 0 for o in before[0]]
    assert after[1] == [2, 0, 2, 2, 0, 0, 0, 0]
    machine.command("XRUN BETA", b"?NO SUCH P65")
    machine.command("XRUN 2", b"?NO SUCH P65")
    machine.command("XRUN 1", b"A3EXRAM OK")
    machine.command("XRUN 3", b"G3EXRAM OK")

    # The released slot and bank are reused; the banks need not be contiguous.
    second = apps.image("FAR2ND", FAR0, FAR1, FAR2)
    machine.serial(second)
    assert machine.banks_of(2) == [1, 6, 7], machine.table()
    machine.holds(2, second)
    check_far(machine, second, 2)

    # Calls into another module, which runs in its own context.
    caller = apps.image("CALLER", CALLER)
    machine.serial(caller)
    machine.poke(RESULTS + 0x22, 1)             # ALPHA
    machine.command("XRUN CALLER", b"A4EXRAM OK")
    assert machine.results(0x21) == [1] and machine.results(0x23) == [5]
    machine.command("XDEL ALL")
    assert machine.table() == [0] * 32 and machine.states() == [0] * 8


def check_far(machine, data, module):
    b0, b1, b2 = machine.banks_of(module)
    machine.poke(RESULTS, *bytes(0x20))
    result = machine.command("XRUN " + str(module))
    assert b"FEXRAM OK" in result, result
    r = machine.results(0, 0x21)
    assert r[0:3] == [0x11, 0x22, 0x33] and r[3] & 1, r     # parameters arrive
    assert r[4] == b1 and r[5] == module and r[6] == 0xB1, r
    assert r[7] == 0x99 and r[10] == 0x44 and r[11] == b2 and r[12] == 0xB2, r
    assert r[8] == b1 and r[9] == 0xB1, r                   # restored after nesting
    assert r[13] == 0, r                                    # copy to own bank allowed
    assert r[0x10:0x13] == [0x55, 0x66, 0x77] and not r[0x13] & 1, r
    assert r[0x14] == b0 and r[0x1F] == b0, r
    assert r[0x15] == b1 and r[0x16] == MOD_OWNER + module - 1, r
    assert r[0x18] == 0xF1 and r[0x1B] & 1, r
    assert r[0x1C:0x1F] == [0xF2, 0xF0, 0xF0], r
    assert r[0x20] == module
    assert machine.bank(b2, 1, 0x3000) == b"\xB1"


def test_names(machine, apps):
    one = apps.counter("TWIN", "X")
    machine.serial(one)
    machine.serial(apps.counter("TWIN", "Y"))
    machine.command("XRUN TWIN", b"?AMBIGUOUS NAME")
    machine.command("XDEL TWIN", b"?AMBIGUOUS NAME")
    machine.command("XRUN NOPE", b"?NO SUCH P65")
    machine.command("XRUN 9", b"?NO SUCH P65")
    machine.command("XRUN 2", b"Y1EXRAM OK")
    assert b"?Args" in machine.command("XDEL", b"")
    assert machine.states()[:2] == [2, 2]
    machine.command("XDEL 1")
    machine.command("XRUN TWIN", b"Y2EXRAM OK")
    machine.command("XDEL ALL")
    machine.command("XLIST", b"NO P65\r\n")
    machine.command("XRUN", b"?EXRAM")


def test_full_table(machine, apps):
    images = [apps.counter(f"APP{i}", str(i)) for i in range(1, 10)]
    for data in images[:8]:
        machine.serial(data)
    assert machine.states() == [2] * 8
    before = machine.snapshot(*range(1, 9))
    machine.rejected(images[8], b"?NO FREE SLOT")
    assert machine.snapshot(*range(1, 9)) == before
    for module in (1, 8, 5):
        machine.command(f"XRUN {module}", f"{module}1EXRAM OK".encode())
    machine.command("XDEL 5")
    machine.serial(images[8])
    assert machine.banks_of(5) == [4]
    machine.command("XRUN APP9", b"91EXRAM OK")
    machine.command("XRUN 8", b"82EXRAM OK")
    machine.command("XDEL ALL")


def test_invalid_images(machine, apps):
    keep = apps.counter("KEEP")
    machine.serial(keep)
    machine.serial(filled("TWO", 2, 0x20))
    machine.command("XBANK 9")
    before = machine.snapshot(1, 2)
    good = filled("BAD", 3, 0x30)
    cases = [
        (b"!" + good[1:], b"?EXRAM"),
        (patched(good, 4, 1), b"?OLD P65 (V1)"),
        (patched(good, 4, 3), b"?EXRAM"),
        (patched(good, 6, 1), b"?EXRAM"),
        (patched(good, 7, 2), b"?EXRAM"),
        (patched(good, 15, 4), b"?EXRAM"),              # newer kernel ABI
        (patched(good, 20, 0x04), b"?EXRAM"),           # no audio hardware
        (patched(good, 24, 0x1B), b"?EXRAM"),
        (patched(good, 56, 6), b"?EXRAM"),              # unknown module type
        (patched(good, 57, 2), b"?EXRAM"),
    ]
    for data, message in cases:
        machine.rejected(data, message)
        assert machine.snapshot(1, 2) == before, data[:64]
    assert machine.peek(machine.bank_address) == [9]
    # Entry, init and table addresses and the CRC are checked after loading;
    # a bad one releases only the new banks.
    for bad in (good[:-1] + bytes((good[-1] ^ 1,)),
                patched(good, 12, 3),                   # bank outside the image
                patched(good, 13, 0, 0x80),             # entry inside the header
                patched(good, 13, 0, 0x70),
                patched(good, 12, 2, 200, 0x80),        # past the image end
                patched(good, 58, 0x40), patched(good, 63, 1)):
        start(machine.studio)
        for i in range(0, len(bad), 128):
            assert machine.send(frame((i // 128 + 1) & 255, bad[i:i + 128])) == b"\x06", i
        result = machine.finish(machine.send(b"\x04"))
        assert b"\x18\x18?EXRAM" in result, result
        assert machine.snapshot(1, 2) == before, bad[:64]
        assert machine.peek(machine.bank_address) == [9]
    machine.command("XRUN KEEP", b"K1EXRAM OK")
    machine.command("XDEL ALL")


def test_interrupted_serial(machine, apps):
    keep = apps.counter("KEEP")
    machine.serial(keep)
    before = machine.snapshot(1)
    data = filled("NEW", 3, 0x40)

    def cancel():
        return machine.send(b"\x18\x18")

    def silence():
        return machine.studio.output(2000000)

    def corrupt():
        damaged = frame(131 & 255, data[130 * 128:131 * 128])
        damaged = damaged[:-1] + bytes((damaged[-1] ^ 1,))
        for _ in range(9):
            assert machine.send(damaged) == b"\x15"
        return machine.send(damaged)

    def truncated():
        return machine.send(b"\x04")

    for failure in (cancel, silence, corrupt, truncated):
        start(machine.studio)
        for i in range(130):                    # into the second bank
            assert machine.send(frame((i + 1) & 255, data[i * 128:(i + 1) * 128])) == b"\x06"
        assert machine.states()[1] == 1 and len(machine.banks_of(2)) == 3
        result = machine.finish(failure())
        assert b"?EXRAM" in result and b"\x18\x18" in result, result
        assert machine.snapshot(1) == before, failure.__name__
    machine.serial(data)
    machine.holds(2, data)
    machine.command("XDEL ALL")


def test_sd_errors(machine, apps):
    keep = apps.counter("KEEP")
    data = filled("NEW", 3, 0x50)
    machine.sd_file("/KEEP.P65", keep)
    machine.sd_file("/NEW.P65", data)
    machine.sd("KEEP.P65")
    before = machine.snapshot(1)
    machine.sd("NOFILE.P65", b"?EXRAM")
    assert machine.snapshot(1) == before
    crc = machine.state_address + 56 + 4        # mod_crc of slot 2

    def bad_checksum():
        machine.poke(crc, machine.peek(crc)[0] ^ 1)

    def short_file():
        address = machine.left_address + 1
        machine.poke(address, (machine.peek(address)[0] + 1) & 255)

    def long_file():
        machine.poke(machine.left_address, 1, 0, 0)

    for damage in (bad_checksum, short_file, long_file):
        result = machine.send("XLOAD NEW.P65\r", 20000)
        for _ in range(2000):
            if len(machine.banks_of(2)) == 3 and machine.bank(
                    machine.banks_of(2)[1], 1) == data[BANK_SIZE:BANK_SIZE + 1]:
                break
            result += machine.studio.output(20000)
        assert not result.endswith(b"> "), result
        damage()
        result = machine.finish(result)
        assert b"?EXRAM" in result, (damage.__name__, result)
        assert machine.snapshot(1) == before, damage.__name__
        # Make sure the next round waits for freshly written data again.
        for bank in (1, 2, 3):
            assert machine.table()[bank] == 0
            assert machine.claim(bank, APP)
            machine.go(bytes((0xA9, 0, 0x8D, 0x80 + bank, 0xC0, 0x8D, 0, 0x80,
                              0x8D, 0x80, 0xC0, 0x60)))
            assert machine.free(bank, APP)
    machine.sd("NEW.P65")
    machine.holds(2, data)
    machine.command("XDEL ALL")


def test_ramdisk(machine, apps):
    """RAMDisk banks stay the RAMDisk's; applications take the low ones."""
    machine.poke(0x4000, *(i & 255 for i in range(0x800)))
    machine.command("SAVE ONE 4000 0800 DATA", b"Saved.")
    keep = apps.counter("KEEP")
    machine.serial(keep)
    table = machine.table()
    used = [i for i, owner in enumerate(table) if owner == RAMDISK]
    assert used and min(used) > max(machine.banks_of(1)), table
    contents = [machine.bank(i) for i in used]
    free = table.count(0)

    too_big = filled("BIG", free + 1, 0x60)
    machine.rejected(too_big, b"?NOT ENOUGH BANKS")
    assert machine.table() == table
    fits = filled("FITS", free, 0x61)
    machine.serial(fits)
    machine.holds(2, fits)
    assert [machine.bank(i) for i in used] == contents
    assert machine.table().count(0) == 0
    machine.command("XDEL ALL")
    assert [i for i, o in enumerate(machine.table()) if o == RAMDISK] == used
    assert [machine.bank(i) for i in used] == contents
    machine.command("SAVE TWO 4000 0100 DATA", b"Saved.")
    result = machine.command("DIR", b"ONE")
    assert b"TWO" in result, result
    machine.command("DEL ONE", b"")
    machine.command("DEL TWO", b"")


def test_ram_source(machine, apps):
    """OS_P65_LOAD with a driver-style source in internal RAM."""
    keep = apps.counter("KEEP")
    machine.serial(keep)
    ram = apps.counter("RAMLOAD")
    assert len(ram) < 256
    config = apps.work / "ram.cfg"
    config.write_text("MEMORY { RAM: start = $2000, size = $400, file = %O; }\n"
                      "SEGMENTS { CODE: load = RAM, type = rw; }\n", encoding="ascii")
    code = apps.assemble(RAM_SOURCE, config, prologue="")
    machine.poke(0x2000, *code)
    for damaged, carry in ((False, 0), (True, 1)):
        data = ram[:-1] + bytes((ram[-1] ^ damaged,))
        machine.poke(0x4000, *data.ljust(256, b"\0"))
        machine.command("GO 2000", b"")
        assert machine.results(0, 3)[1:] == [carry, int(damaged)], machine.results(0, 3)
    assert machine.results() == [1]             # P65_ERR_IMAGE
    assert machine.states()[:3] == [2, 2, 0]
    machine.holds(2, ram)
    machine.command("XDEL ALL")


# Replaces the floppy loader's sector reader: LBA_LO selects two RAM pages
# (page 0 = read error, unlisted sectors read as zeros).
FAKE_DISK = """
.setcpu "65C02"
SECTOR_BUF = $2800
ERROR_CODE = $2A07
LBA_LO = $2A10
.segment "CODE"
    ldx #0
find:
    lda lbas,x
    cmp #$FF
    beq blank
    cmp LBA_LO
    beq found
    inx
    bra find
blank:
    ldy #0
    lda #0
zero:
    sta SECTOR_BUF,y
    sta SECTOR_BUF+$100,y
    iny
    bne zero
    bra done
found:
    lda pages,x
    beq fail
    sta first+2
    inc a
    sta second+2
    ldy #0
copy:
first:
    lda $4400,y
    sta SECTOR_BUF,y
second:
    lda $4500,y
    sta SECTOR_BUF+$100,y
    iny
    bne copy
done:
    stz ERROR_CODE
    clc
    rts
fail:
    lda #3
    sta ERROR_CODE
    sec
    rts
lbas:  .byte 0, 1, 19, 33, 36, $FF
pages: .byte $44, $46, $48, $4A, $4C
"""


def test_floppy_loader(machine, apps):
    """The floppy loader goes through OS_P65_LOAD and keeps resident modules."""
    keep = apps.counter("KEEP")
    machine.serial(keep)
    image = apps.image("FLOPPY", "TAG = 'F'\n" + COUNTER + '\n.segment "CODE"\n.res 600, $A7\n')
    assert 512 < len(image) <= 1024

    def assemble(source, config, name):
        obj, raw, labels = (apps.work / (name + suffix) for suffix in (".o", ".bin", ".lbl"))
        subprocess.run(["ca65", "-g", str(source), "-o", str(obj)], check=True)
        subprocess.run(["ld65", "-C", str(config), str(obj), "-o", str(raw),
                        "-Ln", str(labels)], check=True)
        symbols = {m[2]: int(m[1], 16) for m in
                   re.finditer(r"al ([0-9A-F]+) \.(\w+)", labels.read_text())}
        return raw.read_bytes(), symbols

    loader, symbols = assemble(FIRMWARE.parent / "examples" / "p65" / "p65_fdc_loader.asm",
                               FIRMWARE / "config" / "p65_fdc_loader.cfg", "fdc")
    stub_source, stub_config = apps.work / "stub.asm", apps.work / "stub.cfg"
    stub_source.write_text(FAKE_DISK, encoding="ascii")
    stub_config.write_text("MEMORY { RAM: start = $5000, size = $100, file = %O; }\n"
                           "SEGMENTS { CODE: load = RAM, type = rw; }\n", encoding="ascii")
    stub, stub_symbols = assemble(stub_source, stub_config, "stub_out")

    disk = [bytearray(512) for _ in range(5)]
    boot, fat, root = disk[0], disk[1], disk[2]
    for offset, value in ((0x0C, 2), (0x0D, 1), (0x0E, 1), (0x10, 2), (0x11, 0xE0),
                          (0x16, 9), (0x18, 18), (0x1A, 2)):
        boot[offset] = value
    for cluster, value in ((2, 5), (5, 0xFFF)):
        offset = cluster + cluster // 2
        if cluster & 1:
            fat[offset] |= (value & 15) << 4
            fat[offset + 1] = value >> 4
        else:
            fat[offset] = value & 255
            fat[offset + 1] |= value >> 8
    root[:12] = b"FLOPPY  P65\x20"
    root[26:28] = (2).to_bytes(2, "little")
    root[28:32] = len(image).to_bytes(4, "little")

    def install(data):
        disk[3][:], disk[4][:] = data[:512], data[512:].ljust(512, b"\0")
        raw = b"".join(disk)
        for offset in range(0, len(raw), 256):
            machine.poke(0x4400 + offset, *raw[offset:offset + 256])
        machine.poke(0x5000, *stub)
        machine.poke(0x1800, *loader)
        jump = symbols["read_boot_sector"].to_bytes(2, "little")
        machine.poke(symbols["loader_start"] + 4, *jump)     # no controller to initialise
        machine.poke(symbols["read_sector"] + 1, 0x00, 0x50)

    def run(expected):
        result = machine.send("GO 1800\r", 1000000)
        for _ in range(20):
            if b"SELECT" in result:
                break
            result += machine.studio.output(2000000)
        assert b"SELECT" in result, result
        result = machine.finish(machine.send("1", 4000000))
        assert expected in result, (expected, result)

    install(image)
    before = machine.snapshot(1)
    run(b"CRC OK - LOADED. XRUN 2")
    assert machine.states()[:3] == [2, 2, 0]
    machine.holds(2, image)
    assert machine.banks_of(1) == [0] and machine.snapshot(1)[2] == before[2]
    machine.command("XRUN FLOPPY", b"F1EXRAM OK")

    before = machine.snapshot(1, 2)
    install(image[:-1] + bytes((image[-1] ^ 1,)))
    run(b"P65 ERROR: 01")
    assert machine.snapshot(1, 2) == before
    install(image)
    machine.poke(stub_symbols["pages"] + 4, 0)              # second cluster unreadable
    run(b"FDC ERROR: 03")
    assert machine.snapshot(1, 2) == before
    machine.command("XRUN KEEP", b"K1EXRAM OK")
    machine.command("XDEL ALL")


def test_lifecycle_and_reset(machine, apps):
    keep = apps.counter("KEEP")
    scratch = apps.image("SCRATCH", SCRATCH)
    leave = apps.image("LEAVE", LEAVE)
    machine.serial(keep)
    machine.serial(scratch)
    machine.serial(leave)
    owners = machine.table()

    # Foreground scratch banks are freed; the program's flags are not kept.
    machine.command("XRUN SCRATCH")
    # Do not sample P asynchronously: the emulator can stop inside the 100 Hz
    # IRQ handler, where I is legitimately set until RTI. PHP executes in
    # foreground code, so it captures the shell's real I/D state after XRUN.
    machine.poke(RESULTS + 2, 0xFF)
    machine.go(bytes((0x08, 0x68, 0x8D, (RESULTS + 2) & 255,
                      (RESULTS + 2) >> 8, 0x60)))  # PHP / PLA / STA / RTS
    flags = machine.results(2, 1)[0]
    assert not flags & 0x0C, f"XRUN left I/D set: P={flags:#04x}"
    assert machine.results(0, 2) == [31, 1]
    assert machine.table() == owners
    # Also sample the exact return from _mod_run, before any shell processing.
    carry, _, _, _ = machine.call(machine.mod_run_address, x=1)
    flags = machine.peek(0x3202)[0]  # Machine.call captures P immediately after JSR
    assert not carry and not flags & 0x0C, (carry, flags)
    assert machine.results(0, 2) == [31, 1]
    assert machine.table() == owners
    assert b"AppartusOS" in machine.finish(machine.send("XRUN LEAVE\r", 1000000))
    assert machine.table() == owners and machine.states()[:3] == [2, 2, 2]

    machine.command("XRUN KEEP", b"K1EXRAM OK")
    machine.command("XBANK 5")
    assert b"AppartusOS" in machine.finish(machine.send("RESET\r", 1000000))
    assert machine.table() == owners and machine.states()[:3] == [2, 2, 2]
    assert machine.peek(machine.bank_address) == [0]
    machine.command("XRUN KEEP", b"K2EXRAM OK")

    # An unfinished load is dropped on soft reset.
    machine.poke(machine.state_address + 3, 1)
    machine.poke(machine.table_address + 9, MOD_OWNER + 3)
    assert b"AppartusOS" in machine.finish(machine.send("RESET\r", 1000000))
    assert machine.states()[3] == 0 and machine.table() == owners

    # A changed image is removed with its banks only.
    bank = machine.banks_of(2)[0]
    machine.go(bytes((0xA9, 0, 0x8D, 0x80 + bank, 0xC0, 0xCE, 0x10, 0x80,
                      0x8D, 0x80, 0xC0, 0x60)))
    machine.command("XRUN SCRATCH", b"?EXRAM")
    assert machine.states()[:3] == [2, 0, 2] and machine.banks_of(2) == []
    machine.command("XRUN KEEP", b"K3EXRAM OK")

    result = machine.send("XTEST\r", 1000000)
    assert b"?EXRAM IN USE" in result and b"ERASE" not in result, result

    machine.studio.command("reset")             # hardware reset
    machine.finish(machine.studio.output(2000000))
    assert machine.states() == [0] * 8 and machine.table() == [0] * 32
    machine.command("XLIST", b"NO P65")
    machine.command("XRUN 1", b"?NO SUCH P65")


def test_capacity(machine, apps):
    """8 banks: a module that does not fit is refused; freed banks are reused."""
    first, second = filled("FIRST", 6, 0x70), filled("SECOND", 3, 0x71)
    machine.serial(first)
    before = machine.snapshot(1)
    machine.rejected(second, b"?NOT ENOUGH BANKS")
    assert machine.snapshot(1) == before
    machine.command("XDEL FIRST")
    machine.serial(second)
    machine.serial(filled("THIRD", 5, 0x72))
    assert machine.banks_of(1) == [0, 1, 2] and machine.banks_of(2) == [3, 4, 5, 6, 7]
    machine.holds(1, second)
    machine.command("XDEL ALL")


def test_no_card(machine, apps):
    machine.command("XLIST", b"NO P65")
    machine.command("XINFO", b"00/00 NO P65")
    machine.command("XRUN 1", b"?NO SUCH P65")
    machine.command("XDEL ALL")
    machine.rejected(apps.counter("KEEP"))
    assert b"ERASE ALL EXRAM?" in machine.send("XTEST\r")
    assert b"Cancel." in machine.send("N")
    # OS_MOD_CALL outside any module is refused without switching banks.
    machine.go(bytes((0x20, 0x99, 0xFF, 0, 0, 0, 0x80, 0x8D, 0x00, 0x34, 0x60)))
    assert machine.results() == [0xF0]


def run(cli, rom, map_path, listing):
    with tempfile.TemporaryDirectory() as work:
        apps = Apps(work)
        machine = Resident(cli, rom, map_path, listing, sd=True)
        try:
            images = test_three_applications(machine, apps)
            test_far_calls(machine, apps, images)
            test_names(machine, apps)
            test_full_table(machine, apps)
            test_invalid_images(machine, apps)
            test_interrupted_serial(machine, apps)
            test_sd_errors(machine, apps)
            test_ramdisk(machine, apps)
            test_ram_source(machine, apps)
            test_floppy_loader(machine, apps)
            test_lifecycle_and_reset(machine, apps)
        finally:
            machine.studio.close()
        for banks, test in ((8, test_capacity), (32, test_no_card)):
            options = {"banks": banks} if test is test_capacity else {"exram": False}
            machine = Resident(cli, rom, map_path, listing, **options)
            try:
                test(machine, apps)
            finally:
                machine.studio.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    parser.add_argument("--listing", type=Path, required=True, help="appartus_p65.lst")
    args = parser.parse_args()
    run(args.cli, args.rom, args.map, args.listing)
    print("Resident module manager checks passed.")
