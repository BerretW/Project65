"""Integration tests for RAMDisk packing, DUMP and BASIC timing."""

import argparse
import re
from pathlib import Path

from test_sprite_game import Studio


def boot(cli, rom):
    studio = Studio(cli, rom)
    studio.command("run 500000")
    assert "> " in studio.read_serial()
    return studio


def shell(studio, command, expected):
    studio.send(command + "\r")
    studio.command("run 1000000")
    output = studio.read_serial()
    assert expected in output, (command, output)
    return output


def memory(studio, address, count):
    return bytes(studio.command(f"read {address:x} {count}")["bytes"])


def disk(studio):
    return memory(studio, 0x6000, 4096) + memory(studio, 0x7000, 4096)


def layout(studio):
    """(header, directory, data, data end) of the internal RAMDisk after boot."""
    if memory(studio, 0x7EF0, 3) == b"AP2":     # EXRAM builds
        return 0x7EF0, 0x7F00, 0x6000, 0x7EF0
    return 0x6000, 0x6010, 0x6110, 0x8000


def le16(value):
    return value.to_bytes(2, "little").hex()


def has_pack(help_text):
    """EXRAM builds have no PACK command; RDPACK.P65 (test_rdpack.py) replaces it."""
    return " PACK " in help_text


def test_shell_dispatch(cli, rom):
    studio = boot(cli, rom)
    try:
        for command in ("HELP", "?", "  help  "):
            help_text = shell(studio, command, "HELP VER DIR")
        unknown = ["HEL", "HELPER", "GOO", "RESETX"]
        if "XINFO" not in help_text:        # known only on EXRAM builds
            unknown.append("XINFO")
        if not has_pack(help_text):
            unknown.append("PACK")
        for command in unknown:
            shell(studio, command, "?Cmd: " + command)
        shell(studio, "VER", "AppartusOS")
        shell(studio, "SAVE A 3000 0001 DATA", "Saved.")
        shell(studio, "SAVE B 3000 0001 DATAX", "Saved.")
        listing = shell(studio, "DIR", "[DAT]")
        assert listing.count("[DAT]") == 1, listing
    finally:
        studio.close()


def test_go(cli, rom):
    studio = boot(cli, rom)
    try:
        before = disk(studio)
        for command in ("GO", "GO 17FF", "GO 5E00", "GO 18000", "GO 1800 EXTRA"):
            shell(studio, command, "?Args.")
        studio.command("write 1800 a92a8d001960")  # LDA #42; STA $1900; RTS
        assert "Starting RAM." in shell(studio, "GO 1800", "Done.")
        assert memory(studio, 0x1900, 1) == b"*"
        assert disk(studio) == before
    finally:
        studio.close()


def test_pack(cli, rom):
    studio = boot(cli, rom)
    try:
        header, directory, data, data_end = layout(studio)

        def free():
            return int.from_bytes(memory(studio, header + 5, 2), "little")

        shell(studio, "PACK", "RAMDisk packed.")
        assert free() == data
        payload = bytes((i * 13 + 7) & 255 for i in range(700))
        studio.command("write 3000 " + payload.hex())
        for command in (
            "SAVE A 3000 0011 DATA",
            "SAVE B 3011 0140 DATA",
            "SAVE C 3151 0101 DATA",
        ):
            shell(studio, command, "Saved.")
        shell(studio, "DEL A", "Deleted.")
        shell(studio, "SAVE D 3252 000B DATA", "Saved.")
        before = disk(studio)
        assert free() == data + 17 + 320 + 257 + 11
        shell(studio, "PACK EXTRA", "?")
        assert disk(studio) == before
        shell(studio, "PACK", "RAMDisk packed.")
        after = disk(studio)
        assert free() == data + 320 + 257 + 11
        assert memory(studio, data, 588) == payload[17:605]

        def start(slot):
            return int.from_bytes(memory(studio, directory + slot * 16 + 13, 2), "little")

        # D reused directory slot 0, although its data was allocated last.
        assert start(0) == data + 320 + 257
        assert start(1) == data
        assert start(2) == data + 320
        shell(studio, "PACK", "RAMDisk packed.")
        assert disk(studio) == after
        shell(studio, "SAVE E 3000 0003 DATA", "Saved.")
        assert memory(studio, data + 588, 3) == payload[:3]

        # A corrupt overlapping extent must be rejected before any bytes move.
        studio.command(f"write {directory + 0x1D:x} {le16(data)}")
        studio.command(f"write {directory + 0x2D:x} {le16(data + 1)}")
        corrupt = disk(studio)
        shell(studio, "PACK", "?INVALID RAMDISK")
        assert disk(studio) == corrupt
        # Also reject an out-of-range free pointer and a zero-size entry.
        studio.command(f"write {directory + 0x1D:x} {le16(data)}")
        studio.command(f"write {directory + 0x2D:x} {le16(data + 320)}")
        for address, invalid, valid in (
            (header + 5, data_end + 1, data + 591),
            (header + 5, data - 1, data + 591),
            (directory + 0x1A, 0, 320),
        ):
            studio.command(f"write {address:x} {le16(invalid)}")
            corrupt = disk(studio)
            shell(studio, "PACK", "?INVALID RAMDISK")
            assert disk(studio) == corrupt
            studio.command(f"write {address:x} {le16(valid)}")
        shell(studio, "PACK", "RAMDisk packed.")
    finally:
        studio.close()


def test_open_file(cli, rom):
    studio = boot(cli, rom)
    try:
        studio.command("write 3000 414243")
        shell(studio, "SAVE LIVE 3000 0003 DATA", "Saved.")
        # LDA #<name; LDX #>name; JSR OS_FOPEN; RTS; name.
        studio.command("write 3000 a908a2302054ff604c49564500")
        shell(studio, "SAVE OPENER 3000 000D", "Saved.")
        studio.command("write 3100 a2052057ff60")
        shell(studio, "SAVE CLOSER 3100 0006", "Saved.")
        shell(studio, "RUN OPENER", "Done.")
        before = disk(studio)
        shell(studio, "PACK", "?CLOSE FILES FIRST")
        assert disk(studio) == before
        shell(studio, "RUN CLOSER", "Done.")
        shell(studio, "PACK", "RAMDisk packed.")
    finally:
        studio.close()


def test_full_disk(cli, rom, packing):
    studio = boot(cli, rom)
    try:
        header, _, data, data_end = layout(studio)
        studio.command("write 3000 " + ("a5" * 7920))
        shell(studio, "SAVE FULL 3000 1EF0 DATA", "Saved.")
        assert int.from_bytes(memory(studio, header + 5, 2), "little") == data_end
        if packing:
            shell(studio, "PACK", "RAMDisk packed.")
        assert memory(studio, data, 4096) == bytes([0xA5]) * 4096
        assert memory(studio, data + 4096, 3824) == bytes([0xA5]) * 3824
        shell(studio, "SAVE MORE 3000 0001 DATA", "?RAMDisk full")
        shell(studio, "DEL FULL", "Deleted.")
        if packing:
            shell(studio, "PACK", "RAMDisk packed.")
        assert int.from_bytes(memory(studio, header + 5, 2), "little") == data
    finally:
        studio.close()


def test_dump(cli, rom):
    studio = boot(cli, rom)
    try:
        studio.command("write 3000 4142434445464748494a4b4c4d4e4f5051525354")
        output = shell(studio, "DUMP 3000 3013", "3010: 51 52 53 54 |QRST|")
        assert "3000: 41 42 43 44 45 46 47 48 49 4A 4B 4C 4D 4E 4F 50 |ABCDEFGHIJKLMNOP|" in output
        for command in ("DUMP C000 C000", "DUMP 7FFF C100", "DUMP 3001 3000",
                        "DUMP 10000 10001", "DUMP 3000", "DUMP 3000 3001 EXTRA"):
            shell(studio, command, "?DUMP RANGE")
        shell(studio, "DUMP FFFF FFFF", "FFFF:")
        shell(studio, "MON", "?Cmd: MON")
        shell(studio, "LOAD", "Send iHEX")
        shell(studio, ":01310000418D\n:00000001FF", "iHEX OK.")
        assert memory(studio, 0x3100, 1) == b"A"
        shell(studio, "LOAD", "Send iHEX")
        shell(studio, ":01C0000041FE\n:00000001FF", "?iHEX record or address.")
        shell(studio, "LOAD", "Send iHEX")
        studio.send("\x1b")
        studio.command("run 1000000")
        assert "Cancel." in studio.read_serial()
        shell(studio, "VER", "AppartusOS")
    finally:
        studio.close()


def tick_address(map_path, listing_path):
    mapping = map_path.read_text(encoding="utf-8")
    listing = listing_path.read_text(encoding="utf-8")
    bss = re.search(r"^BSS\s+([0-9A-Fa-f]+)", mapping, re.MULTILINE)
    module = re.search(r"^appartus_tick\.o:\s*\n(?:.*\n)*?\s+BSS\s+Offs=([0-9A-Fa-f]+)",
                       mapping, re.MULTILINE)
    tick = re.search(r"^([0-9A-Fa-f]+)r.*tick_count:\s*\.res", listing, re.MULTILINE)
    if not (bss and module and tick):
        raise RuntimeError("Cannot locate tick count")
    return sum(int(item.group(1), 16) for item in (bss, module, tick))


def test_basic_timer(cli, rom, tick):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send("10 A=TICKS():WAIT 5:B=TICKS():PRINT B-A:END\r")
        studio.command("run 500000")
        studio.read_serial()
        studio.command(f"write {tick:x} fcff")
        studio.send("RUN\r")
        studio.command("run 1000000")
        output = studio.read_serial()
        match = re.search(r"\r\n(\d+)\r\nReady\.", output)
        assert match and 5 <= int(match.group(1)) <= 10, output
        assert int.from_bytes(memory(studio, tick, 2), "little") < 1000
        studio.send("NEW\r10 WAIT 0:PRINT 123:END\rRUN\r")
        studio.command("run 500000")
        output = studio.read_serial()
        assert "\r\n123\r\nReady." in output, output
        studio.send("NEW\r10 WAIT -1:PRINT 999\rRUN\r")
        studio.command("run 500000")
        output = studio.read_serial()
        assert "?RANGE ERROR" in output and "\r\n999\r\n" not in output, output
        studio.send("NEW\r10 A=TICKS(1):PRINT 999\rRUN\r")
        studio.command("run 500000")
        output = studio.read_serial()
        assert "?SYNTAX ERROR" in output and "\r\n999\r\n" not in output, output
    finally:
        studio.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    parser.add_argument("--tick-listing", type=Path, required=True)
    args = parser.parse_args()
    test_shell_dispatch(args.cli, args.rom)
    test_go(args.cli, args.rom)
    studio = boot(args.cli, args.rom)
    try:
        packing = has_pack(shell(studio, "HELP", "HELP VER DIR"))
    finally:
        studio.close()
    if packing:
        test_pack(args.cli, args.rom)
        test_open_file(args.cli, args.rom)
    test_full_disk(args.cli, args.rom, packing)
    test_dump(args.cli, args.rom)
    test_basic_timer(args.cli, args.rom, tick_address(args.map, args.tick_listing))
    print("AppartusOS extension checks passed.")
