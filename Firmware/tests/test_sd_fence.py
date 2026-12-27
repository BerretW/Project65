"""PicoVGA $C0FF ordering fence: the Studio card queues writes and serves stale
responses, so any unfenced SD access in the firmware fails here.

Runs on every profile; VFS-only checks are skipped on ROMs without OS_VFS.
"""

import argparse
import tempfile
from pathlib import Path

from test_p65 import Studio
from test_vfs import Machine, OPEN, PATH, RESULT, has_vfs, image

OS_SD_OPEN = 0xFF72
BASIC_PROGRAM = [f"{n} PRINT \"LINE {n} OF THE FENCE TEST\"" for n in range(10, 110, 10)]


def failed(result):
    return b"?SD ERROR" in result


def basic(machine, command, expected=b""):
    result = machine.shell(command, expected)
    assert result.endswith(b"BASIC> "), result
    return result


def test_fence(cli, rom, exram, work):
    data = image(1500, 7)
    path = Path(work) / "f.p65"
    path.write_bytes(data)
    machine = Machine(cli, rom, sd=True, exram=exram)
    try:
        machine.command(f"sd-import-p65 /F.P65 {path}")
        machine.command("video-log on")
        listing = machine.shell("SDDIR", b"F F.P65")
        tokens = bytes.fromhex(machine.command("video-log fences")["hex"])
        machine.command("video-log off")
        # Each fence: $F0 or $F1, alternating, followed by the $F2 exit.
        assert len(tokens) >= 8 and tokens[1::2] == bytes([0xF2]) * (len(tokens) // 2), tokens
        assert set(tokens[0::2]) == {0xF0, 0xF1}, tokens
        assert all(a != b for a, b in zip(tokens[0::2], tokens[2::2])), tokens
        assert machine.read(0xC0FF, 1) == b"\xa6", "card left in fence mode"
        for _ in range(3):
            assert machine.shell("SDDIR") == listing

        # BASIC writes and reads back through the shared transport.
        machine.shell("BASIC")
        for line in BASIC_PROGRAM:
            basic(machine, line)
        basic(machine, "SDSAVE /T.BAS", b"Saved to SD.")
        basic(machine, "NEW")
        basic(machine, "SDLOAD /T.BAS", b"Loaded from SD.")
        listed = basic(machine, "LIST")
        assert all(line.encode() in listed for line in BASIC_PROGRAM), listed

        # A short write is reported and never repeated.
        machine.command("sd-fault short 38")
        assert failed(basic(machine, "SDSAVE /S.BAS"))
        basic(machine, "SDSAVE /U.BAS", b"Saved to SD.")

        # A card reset between upload and write loses the block for good.
        machine.command("sd-fault reset 38")
        assert failed(basic(machine, "SDSAVE /R.BAS"))
        basic(machine, "NEW")
        result = basic(machine, "SDLOAD /R.BAS")
        assert failed(result) or BASIC_PROGRAM[-1].encode() not in basic(machine, "LIST")
        basic(machine, "SDLOAD /U.BAS", b"Loaded from SD.")
        machine.shell("BYE")

        # Short reads are continued; a reset during a read is an error.
        if exram:
            machine.command("sd-fault short 37")
            machine.shell("XLOAD SD:/F.P65", b"EXRAM OK")
            machine.command("sd-fault reset 37")
            result = machine.shell("XLOAD SD:/F.P65", b"?")
            assert b"EXRAM OK" not in result, result
            machine.shell("XLOAD SD:/F.P65", b"EXRAM OK")
        for opcode in (32, 43, 44, 45, 33):
            machine.command(f"sd-fault reset {opcode}")
            assert failed(machine.shell("SDDIR")), opcode
            machine.shell("SDDIR", b"F F.P65")

        if has_vfs(machine):
            # A refused second open must not disturb the buffered first file.
            fd = machine.open("SD:/F.P65")
            assert fd == 5, fd
            assert machine.fgetc(fd) == data[0]
            machine.poke(PATH, b"/T.BAS")
            machine.go(bytes((0xA9, PATH & 255, 0x85, 0x42, 0xA9, PATH >> 8, 0x85, 0x43,
                              0xA9, 34, 0xA2, 6, 0x20, OS_SD_OPEN & 255, OS_SD_OPEN >> 8,
                              0x8D, RESULT & 255, RESULT >> 8, 0x60)))
            assert machine.read(RESULT, 1) == b"\x03"  # busy
            for offset in range(1, 200):
                if offset in (1, 127, 128, 199):
                    assert machine.fgetc(fd) == data[offset], offset
                else:
                    assert machine.read_file(fd, 1) == (0, data[offset:offset + 1]), offset
            assert machine.read_file(fd, 2000) == (0, data[200:])
            assert machine.close_fd(fd) == 0

            machine.command("sd-fault reset 37")
            fd = machine.open("SD:/F.P65")
            error, chunk = machine.read_file(fd, 1500)
            assert error and chunk == b"", (error, len(chunk))
            machine.close_fd(fd)
            assert machine.open("SD:/F.P65") == 5
            assert machine.read_file(5, 1500) == (0, data[:1500])
            assert machine.close_fd(5) == 0
    finally:
        machine.close()


def test_legacy_card(cli, rom, exram):
    """Firmware without the fence: SD fails closed, everything else works."""
    machine = Machine(cli, rom, sd=True, exram=exram, legacy=True)
    try:
        result = machine.shell("SDDIR")
        assert failed(result) and b"F " not in result, result
        assert machine.read(0xC0FF, 1) == b"\xa5"
        if has_vfs(machine):
            assert machine.open("SD:/F.P65") < 0
        machine.shell("BASIC")
        assert failed(basic(machine, "SDSAVE /T.BAS"))
        basic(machine, "PRINT 6*7", b"42")
    finally:
        machine.close()


def test_no_card(cli, rom, exram):
    machine = Machine(cli, rom, exram=exram)
    try:
        assert failed(machine.shell("SDDIR"))
        machine.shell("BASIC")
        basic(machine, "PRINT 6*7", b"42")
    finally:
        machine.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True)
    parser.add_argument("--rom", required=True)
    parser.add_argument("--no-exram", action="store_true", help="standard (profile A) ROM")
    args = parser.parse_args()
    exram = not args.no_exram
    with tempfile.TemporaryDirectory() as work:
        test_fence(args.cli, args.rom, exram, work)
    test_legacy_card(args.cli, args.rom, exram)
    test_no_card(args.cli, args.rom, exram)
    print("test_sd_fence: OK")
