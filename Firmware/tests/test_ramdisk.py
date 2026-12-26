"""RAMDisk regression tests: every check compares stored bytes, not messages only."""

import argparse
import random
from pathlib import Path

from test_os_extensions import boot, disk, layout, memory, shell


SOURCE = 0x3000
BASE = 0x6000       # start of the region returned by disk()


def pattern(size, seed):
    rng = random.Random(seed)
    return bytes(rng.randrange(256) for _ in range(size))


def load(studio, address, data):
    for offset in range(0, len(data), 1024):
        studio.command(f"write {address + offset:x} " + data[offset:offset + 1024].hex())


def save(studio, name, data, kind=" DATA", expected="Saved."):
    load(studio, SOURCE, data)
    shell(studio, f"SAVE {name} {SOURCE:04X} {len(data):04X}{kind}", expected)


def entries(studio):
    header, directory, _, _ = layout(studio)
    image = disk(studio)
    result = {}
    for slot in range(16):
        offset = directory - BASE + slot * 16
        entry = image[offset:offset + 16]
        if entry[12] & 1:
            start = int.from_bytes(entry[13:15], "little")
            size = int.from_bytes(entry[10:12], "little")
            result[entry[:8].rstrip(b"\0").decode()] = {
                "slot": slot, "start": start, "size": size, "flags": entry[12],
                "load": int.from_bytes(entry[8:10], "little"),
                "data": image[start - BASE:start - BASE + size],
            }
    assert image[header - BASE + 4] == len(result), result.keys()
    return result


def free_pointer(studio):
    return int.from_bytes(memory(studio, layout(studio)[0] + 5, 2), "little")


def check(studio, expected):
    """The disk holds exactly these files, without overlaps, below the free pointer."""
    _, _, end, data_end = layout(studio)
    found = entries(studio)
    assert {name: item["data"] for name, item in found.items()} == expected
    for item in sorted(found.values(), key=lambda item: item["start"]):
        assert item["start"] >= end, found
        end = item["start"] + item["size"]
    assert end <= free_pointer(studio) <= data_end


def test_sizes_and_replacement(cli, rom):
    for size in (1, 255, 256, 257):
        for new_size in (1, 255, 256, 257, 600):
            studio = boot(cli, rom)
            try:
                kernel = memory(studio, 0x0300, 4)
                first, target, last = pattern(40, 1), pattern(size, 2), pattern(300, 3)
                replacement = pattern(new_size, 4)
                save(studio, "FIRST", first)
                save(studio, "TARGET", target)
                check(studio, {"FIRST": first, "TARGET": target})
                # The last file is replaced in place, in both directions.
                save(studio, "TARGET", replacement)
                check(studio, {"FIRST": first, "TARGET": replacement})
                assert free_pointer(studio) == layout(studio)[2] + 40 + new_size
                save(studio, "TARGET", target)
                save(studio, "LAST", last)
                # A file in the middle must not damage its neighbours.
                save(studio, "TARGET", replacement)
                check(studio, {"FIRST": first, "TARGET": replacement, "LAST": last})
                assert memory(studio, 0x0300, 4) == kernel
            finally:
                studio.close()


def test_full_directory(cli, rom):
    studio = boot(cli, rom)
    try:
        files = {f"F{i}": pattern(20 + i, i) for i in range(16)}
        for name, data in files.items():
            save(studio, name, data)
        check(studio, files)
        before = disk(studio)
        save(studio, "EXTRA", b"x", expected="?RAMDisk full")
        assert disk(studio) == before
        for name, size in (("F3", 23), ("F7", 5), ("F9", 400), ("F15", 200)):
            files[name] = pattern(size, size)
            save(studio, name, files[name])
            check(studio, files)
        shell(studio, "DEL F4", "Deleted.")
        del files["F4"]
        files["EXTRA"] = pattern(33, 99)
        save(studio, "EXTRA", files["EXTRA"])
        check(studio, files)
    finally:
        studio.close()


def test_no_space(cli, rom):
    studio = boot(cli, rom)
    try:
        files = {"A": pattern(100, 1), "B": pattern(7700, 2)}
        for name, data in files.items():
            save(studio, name, data)
        for name, size in (("A", 121), ("B", 7821), ("C", 121)):
            before = disk(studio)
            save(studio, name, pattern(size, 9), expected="?RAMDisk full")
            assert disk(studio) == before, name
        files["B"] = pattern(7820, 5)       # the last file can grow to the very end
        save(studio, "B", files["B"])
        check(studio, files)
        assert free_pointer(studio) == layout(studio)[3]
        files["A"] = pattern(99, 6)
        save(studio, "A", files["A"])       # replacement in place on a full disk
        check(studio, files)
    finally:
        studio.close()


def test_invalid_ranges(cli, rom):
    studio = boot(cli, rom)
    try:
        save(studio, "KEEP", pattern(50, 1))
        before = disk(studio)
        for arguments in ("3000 0000", "7FFF 0002", "8000 0001", "FFFF 0002",
                          "3000 FFFF", "7000 9001", "C000 0010"):
            shell(studio, f"SAVE KEEP {arguments}", "?Args.")
            shell(studio, f"SAVE OTHER {arguments}", "?Args.")
            assert disk(studio) == before, arguments
        shell(studio, "SAVE", "?Args.")
        assert disk(studio) == before
    finally:
        studio.close()


def test_invalid_metadata(cli, rom):
    studio = boot(cli, rom)
    try:
        header, entry, data, data_end = layout(studio)  # entry: directory slot 0
        save(studio, "BAD", pattern(50, 1))
        original = memory(studio, entry, 16)
        signature, pointer = memory(studio, header, 1), memory(studio, header + 5, 2)
        for offset, value in (
            (13, "0002"),       # stored in kernel memory
            (13, (data - 0x100).to_bytes(2, "little").hex()),       # before the data area
            (13, "00c0"),       # stored in I/O space
            (13, (data_end - 1).to_bytes(2, "little").hex()),       # runs past the end
            (10, "0000"),       # empty
            (10, "ffff"),       # longer than the disk
        ):
            studio.command(f"write {entry + offset:x} {value}")
            before = disk(studio)
            low = memory(studio, 0x0200, 0x100)
            save(studio, "BAD", pattern(10, 2), expected="?INVALID RAMDISK")
            assert disk(studio) == before, (offset, value)
            studio.command(f"write {entry + 12:x} 03")
            shell(studio, "RUN BAD", "?INVALID RAMDISK")
            assert memory(studio, 0x0200, 0x20) == low[:0x20]
            studio.command(f"write {entry:x} " + original.hex())
        studio.command(f"write {header + 5:x} 0002")   # free pointer in kernel memory
        before = disk(studio)
        save(studio, "NEW", pattern(10, 2), expected="?")
        assert disk(studio) == before
        studio.command(f"write {header:x} 00")         # damaged signature
        shell(studio, "SAVE NEW 3000 0001", "?INVALID RAMDISK")
        # A damaged entry must not make deleting it impossible.
        studio.command(f"write {header:x} " + signature.hex())
        studio.command(f"write {header + 5:x} " + pointer.hex())
        studio.command(f"write {entry + 13:x} 0002")
        shell(studio, "DEL BAD", "Deleted.")
        assert entries(studio) == {}
    finally:
        studio.close()


def test_executables(cli, rom):
    studio = boot(cli, rom)
    try:
        def program(value):                 # LDA #value; STA $1900; RTS
            return bytes((0xA9, value, 0x8D, 0x00, 0x19, 0x60))

        save(studio, "PROG", program(0x11), kind="")
        shell(studio, "RUN PROG", "Done.")
        assert memory(studio, 0x1900, 1) == b"\x11"
        save(studio, "PROG", program(0x22), kind="")
        assert entries(studio)["PROG"]["flags"] == 3
        load(studio, SOURCE, bytes(16))     # the program must come from the disk
        shell(studio, "RUN PROG", "Done.")
        assert memory(studio, 0x1900, 1) == b"\x22"
        save(studio, "PROG", program(0x33))
        assert entries(studio)["PROG"]["flags"] == 1
        shell(studio, "RUN PROG", "?Run error.")
        assert memory(studio, 0x1900, 1) == b"\x22"
        save(studio, "PROG", program(0x44), kind="")
        shell(studio, "RUN PROG", "Done.")
        assert memory(studio, 0x1900, 1) == b"\x44"
        # Load addresses in kernel memory, over the disk, in EXRAM and I/O.
        directory = layout(studio)[1]
        for target in (0x0200, 0x0100, 0x17FF, 0x5FFB, 0x6000, 0x8000, 0xC000, 0xFFFE):
            studio.command(f"write {directory + 8:x} " + target.to_bytes(2, "little").hex())
            before = disk(studio)
            shell(studio, "RUN PROG", "?Run error.")
            assert disk(studio) == before, hex(target)
    finally:
        studio.close()


def test_basic_save_load(cli, rom):
    studio = boot(cli, rom)

    def basic(text, steps=3000000):
        studio.send(text)
        studio.command(f"run {steps}")
        return studio.read_serial()

    try:
        guard = pattern(77, 1)
        save(studio, "GUARD", guard)
        assert "BASIC>" in basic("BASIC\r")
        programs = {}
        for round_number, lines in enumerate((3, 12, 5, 40, 1, 25)):
            source = [f"{10 * i} REM ROUND {round_number} LINE {i}" for i in range(1, lines + 1)]
            basic("NEW\r" + "\r".join(source) + "\r", 6000000)
            assert "Saved." in basic("SAVE PROG\r")
            programs["PROG"] = source
            if round_number == 2:
                assert "Saved." in basic("SAVE OTHER\r")
                programs["OTHER"] = source
            assert entries(studio)["GUARD"]["data"] == guard
            for name, expected in programs.items():
                assert "Loaded." in basic(f"NEW\rLOAD {name}\r")
                listing = basic("LIST\r", 6000000).split("\r\n")
                assert listing[1:1 + len(expected)] == expected, listing
        # Damaged program files are refused and the program in memory survives.
        start = entries(studio)["OTHER"]["start"]
        good = memory(studio, start, 1)
        studio.command(f"write {start:x} ff")
        assert "?BAD FILE" in basic("LOAD OTHER\r")
        assert "REM ROUND" in basic("LIST\r", 6000000)
        studio.command(f"write {start:x} " + good.hex())
        assert "?BAD FILE" in basic("LOAD GUARD\r")
        assert "Not found." in basic("LOAD MISSING\r")
        assert "Loaded." in basic("LOAD OTHER\r")
    finally:
        studio.close()


def test_open_files(cli, rom):
    """Only in builds with file descriptors: an open file must not change."""
    studio = boot(cli, rom)
    try:
        save(studio, "LIVE", b"ABC")
        save(studio, "IDLE", b"XYZ")
        # LDA #<name; LDX #>name; JSR OS_FOPEN; STA $1900; RTS; name.
        opener = bytes.fromhex("a90ba2302054ff8d001960") + b"LIVE\0"
        save(studio, "OPENER", opener, kind="")
        # LDX $1900; JSR OS_FCLOSE; RTS.
        save(studio, "CLOSER", bytes.fromhex("ae00192057ff60"), kind="")
        shell(studio, "RUN OPENER", "Done.")
        if memory(studio, 0x1900, 1) == b"\xff":
            return                          # file descriptors are not built in
        before = disk(studio)
        save(studio, "LIVE", b"Q", expected="?CLOSE FILES FIRST")
        shell(studio, "DEL LIVE", "?CLOSE FILES FIRST")
        assert disk(studio) == before
        save(studio, "IDLE", b"123")
        shell(studio, "RUN CLOSER", "Done.")
        save(studio, "LIVE", b"Q")
        assert entries(studio)["LIVE"]["data"] == b"Q"
        shell(studio, "DEL LIVE", "Deleted.")
    finally:
        studio.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    args = parser.parse_args()
    failed = 0
    for name, test in list(globals().items()):
        if name.startswith("test_") and callable(test):
            try:
                test(args.cli, args.rom)
                print("ok  ", name)
            except AssertionError as error:
                failed += 1
                print("FAIL", name, str(error)[:300])
    raise SystemExit(f"{failed} RAMDisk tests failed" if failed else 0)
