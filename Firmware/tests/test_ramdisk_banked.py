"""EXRAM-banked RAMDisk: every check reads the stored bytes out of the banks.

Needs an EXRAM ROM. PACK and file descriptor cases run when the ROM has them.
The 8 KiB fallback without a card is covered by test_ramdisk.py.
"""

import argparse
import random
import re
from pathlib import Path

from test_p65_lifecycle import (APP, FULL, KERNEL, P65, RAMDISK, SMALL, THREE,
                                Lifecycle)

SOURCE, LIMIT = 0x1800, 0x5800      # internal RAM used as SAVE source
DIRECTORY = 0x6000
BANK = 0x4000


def pattern(size, seed):
    return bytes(random.Random(seed).randrange(256) for _ in range(size))


class Disk(Lifecycle):
    def __init__(self, cli, rom, map_path, listing, **options):
        super().__init__(cli, rom, map_path, **options)
        text = map_path.read_text(encoding="utf-8")
        bss = re.search(r"^BSS\s+([0-9A-F]{6})", text, re.MULTILINE)
        module = re.search(r"^appartus_ramdisk\.o:\n(?:    .*\n)*?    BSS +Offs=([0-9A-F]+)",
                           text, re.MULTILINE)
        base = int(bss[1], 16) + int(module[1], 16)
        lines = listing.read_text(encoding="utf-8", errors="replace")
        for name in ("rd_mode", "rd_banks", "rd_map"):
            offset = re.search(rf"^([0-9A-F]{{6}})r.*\s{name}:", lines, re.MULTILINE)
            setattr(self, name, base + int(offset[1], 16))
        self.has_vfs = "_rd_verify" in text

    def shell(self, line, expected, steps=2000000):
        result = self.finish(self.send(line + "\r", steps))
        assert expected.encode() in result, (line, result)
        return result

    def format(self):
        self.send("FORMAT\r")
        self.finish(self.send("Y", 2000000))

    def load(self, address, data):
        for offset in range(0, len(data), 1024):
            self.studio.command(f"write {address + offset:x} " + data[offset:offset + 1024].hex())

    def save(self, name, data, kind=" DATA", expected="Saved."):
        assert SOURCE + len(data) <= LIMIT
        self.load(SOURCE, data)
        self.shell(f"SAVE {name} {SOURCE:04X} {len(data):04X}{kind}", expected)

    def banks_used(self):
        count = self.peek(self.rd_banks)[0]
        return self.peek(self.rd_map, 32)[:count]

    def header(self):
        return bytes(self.peek(DIRECTORY, 0x110))

    def free_page(self):
        return int.from_bytes(self.header()[5:7], "little")

    def stored(self, page, size):
        """Read the logical disk through the bank map."""
        mapping, data = self.banks_used(), b""
        while len(data) < size:
            bank, inside = divmod(page * 256 + len(data), BANK)
            chunk = min(size - len(data), BANK - inside, 4096)
            data += bytes.fromhex(self.studio.command(
                f"read-bank {mapping[bank]} {0x8000 + inside:x} {chunk}")["hex"])
        return data

    def entries(self):
        image, result = self.header(), {}
        for slot in range(16):
            entry = image[0x10 + slot * 16:0x20 + slot * 16]
            if entry[12] & 1:
                result[entry[:8].rstrip(b"\0").decode()] = {
                    "slot": slot, "page": int.from_bytes(entry[13:15], "little"),
                    "size": int.from_bytes(entry[10:12], "little")}
        assert image[4] == len(result), (image[4], result)
        return result

    def check(self, expected):
        """Exactly these files, not overlapping, in exactly the banks they need."""
        assert self.peek(self.rd_mode) == [0x80] and self.header()[:4] == b"APOX"
        found = self.entries()
        assert set(found) == set(expected), (sorted(found), sorted(expected))
        end = 0
        for name, item in sorted(found.items(), key=lambda pair: pair[1]["page"]):
            assert item["page"] >= end, found
            end = item["page"] + (item["size"] + 255) // 256
            assert self.stored(item["page"], item["size"]) == expected[name], name
        free = self.free_page()
        banks = self.banks_used()
        assert end <= free and len(banks) == (free + 63) // 64, (end, free, banks)
        owned = [bank for bank, owner in enumerate(self.table()) if owner == RAMDISK]
        assert sorted(banks) == owned, (banks, owned)

    def snapshot(self):
        return (self.header(), self.banks_used(), self.table(),
                [self.bank(bank, BANK) for bank in self.banks_used()])

    def check_free(self):
        available = sum(1 for owner in self.table()[:self.banks] if owner in (0, RAMDISK))
        value = available * BANK - self.free_page() * 256
        self.shell("FREE", f"{value:06X}\r\n")

    def has_pack(self):
        return b"?Cmd" not in self.finish(self.send("PACK\r", 2000000))

    def selected(self, bank):
        assert self.studio.command("status")["exram_bank"] == bank
        assert self.peek(self._ex_bank) == [bank]


def test_storage(disk):
    """Lazy allocation, sharing, bank crossings, more than 64 KiB, delete and replace."""
    banks = disk.banks
    assert disk.table() == [0] * 32
    disk.check({})
    disk.check_free()
    disk.shell("DIR", "empty")
    disk.shell("XBANK 5", "EXRAM OK")

    files = {"A": pattern(100, 1), "B": pattern(300, 2)}
    disk.save("A", files["A"])
    assert disk.banks_used() == [banks - 1]
    disk.save("B", files["B"])
    assert disk.banks_used() == [banks - 1]     # files share a bank
    disk.check(files)

    for number in range(5):                     # over 64 KiB, crossing banks
        files[f"BIG{number}"] = pattern(0x3F00 - 100 + number * 51, 10 + number)
        disk.save(f"BIG{number}", files[f"BIG{number}"])
    assert sum(map(len, files.values())) > 0x10000
    assert disk.banks_used() == [banks - 1 - i for i in range(6)]
    disk.check(files)
    disk.check_free()
    disk.selected(5)

    for name, size in (("A", 700), ("BIG1", 3), ("BIG2", 0x4000), ("B", 1), ("BIG4", 257)):
        files[name] = pattern(size, size)
        disk.save(name, files[name])
        disk.check(files)

    for position in (0, 3, -1):                 # first, middle, last stored file
        ordered = sorted(disk.entries().items(), key=lambda pair: pair[1]["page"])
        name = ordered[position][0]
        disk.shell(f"DEL {name}", "Deleted.")
        del files[name]
        disk.check(files)
    disk.check_free()
    disk.selected(5)

    if disk.has_pack():
        disk.check(files)
        ends = sum((len(data) + 255) // 256 for data in files.values())
        assert disk.free_page() == ends
        files["AFTER"] = pattern(5000, 99)
        disk.save("AFTER", files["AFTER"])
        disk.check(files)
        disk.selected(5)

    for name in list(files):
        disk.shell(f"DEL {name}", "Deleted.")
    assert disk.table() == [0] * 32 and disk.free_page() == 0
    disk.save("A", b"z")
    disk.format()
    disk.check({})
    assert disk.table() == [0] * 32
    disk.selected(5)


def test_full(disk):
    """Running out of banks changes nothing, and no other owner is touched."""
    banks = disk.banks
    disk.serial(SMALL)                                  # P65 in bank 0
    sentinels = disk.own(KERNEL, 1) | disk.own(APP, banks - 1)
    others = [bank for bank in range(2, banks - 4)]
    for bank in others:
        assert disk.claim(bank, APP)
    # Free: banks-4, banks-3 and banks-2.
    disk.shell("XBANK 4", "EXRAM OK")
    files = {"KEEP": pattern(1000, 1), "MID": pattern(9000, 2)}
    for name, data in files.items():
        disk.save(name, data)
    for number in range(2):
        files[f"F{number}"] = pattern(0x3F00, 3 + number)
        disk.save(f"F{number}", files[f"F{number}"])
    disk.check(files)
    assert disk.banks_used() == [banks - 2, banks - 3, banks - 4]
    disk.check_free()

    before = disk.snapshot()
    for name in ("NEW", "MID"):
        disk.save(name, pattern(0x3F01, 7), expected="?RAMDisk full")
        assert disk.snapshot() == before, name
    disk.selected(4)
    disk.intact(sentinels)
    assert disk.peek(disk.p65_valid) == [1]
    disk.check_banks(SMALL)

    # A partly possible allocation takes nothing.
    disk.format()
    assert disk.claim(banks - 3, APP) and disk.claim(banks - 4, APP)
    disk.save("ONE", pattern(100, 1))
    before = disk.snapshot()
    disk.save("TWO", pattern(0x4000, 2), expected="?RAMDisk full")
    assert disk.snapshot() == before

    # XDEL and FORMAT leave each other's banks alone.
    disk.shell("XDEL", "EXRAM OK")
    disk.check({"ONE": pattern(100, 1)})
    assert disk.table()[0] == 0
    disk.serial(SMALL)
    disk.format()
    assert disk.peek(disk.p65_valid) == [1] and disk.table()[0] == P65
    assert RAMDISK not in disk.table() and disk.table()[1] == KERNEL
    disk.intact(sentinels)
    disk.check_banks(SMALL)

    # Sixteen entries, then the directory is full.
    for slot in range(16):
        disk.save(f"E{slot}", bytes((slot,)))
    before = disk.snapshot()
    disk.save("E16", b"x", expected="?RAMDisk full")
    assert disk.snapshot() == before


def test_p65_conflicts(disk, full_image):
    """RAMDisk banks refuse overlapping loads; an empty disk frees the whole card."""
    disk.serial(SMALL)
    for bank in range(3, disk.banks):
        assert disk.claim(bank, APP)
    disk.save("HIGH", pattern(10, 1))
    assert disk.banks_used() == [2]
    disk.serial_rejected(THREE)
    disk.check({"HIGH": pattern(10, 1)})
    disk.shell("XTEST", "EXRAM", 5000000)
    disk.check({"HIGH": pattern(10, 1)})
    for bank in range(3, disk.banks):
        assert disk.free(bank, APP)
    if disk.banks == 32:
        disk.serial_rejected(full_image)
        disk.check({"HIGH": pattern(10, 1)})
        disk.shell("DEL HIGH", "Deleted.")
        disk.serial(full_image)
        assert disk.table() == [P65] * 32
        disk.save("NOPE", b"x", expected="?RAMDisk full")
        disk.check({})
        disk.check_banks(full_image)
    else:
        disk.format()
        disk.serial(THREE)
        assert disk.table()[:3] == [P65] * 3


def test_programs(disk):
    """SAVE/RUN of a program stored across a bank boundary, and bad arguments."""
    disk.save("PAD", pattern(0x3F00, 1))
    body = bytes((0xA9, 0x6B, 0x8D, 0x00, 0x30, 0x60)) + pattern(1500, 2)
    disk.save("PROG", body, kind="")
    assert disk.entries()["PROG"]["page"] == 63
    disk.check({"PAD": pattern(0x3F00, 1), "PROG": body})
    disk.load(SOURCE, bytes(len(body)))
    disk.poke(0x3000, 0)
    disk.shell("XBANK 3", "EXRAM OK")
    disk.shell("RUN PROG", "Done.")
    assert disk.peek(0x3000) == [0x6B] and bytes(disk.peek(SOURCE, len(body))) == body
    disk.selected(3)
    disk.shell("RUN PAD", "?Run error.")
    before = disk.snapshot()
    for arguments in ("1800 0000", "7FFF 0002", "8000 0001", "FFFF 0002", "1800 FFFF"):
        disk.shell(f"SAVE PROG {arguments}", "?Args.")
        assert disk.snapshot() == before, arguments
    disk.selected(3)


def test_corrupt(disk):
    """Damaged metadata is refused before anything is written."""
    disk.save("BAD", pattern(500, 1))
    entry = DIRECTORY + 0x10
    original = bytes(disk.peek(entry, 16))
    bank = disk.banks_used()[0]

    def refused(restore):
        before = (disk.header(), disk.table(), disk.bank(bank, 1024))
        disk.save("BAD", pattern(10, 2), expected="?INVALID RAMDISK")
        disk.shell("RUN BAD", "?")
        assert (disk.header(), disk.table(), disk.bank(bank, 1024)) == before
        restore()

    for offset, value in ((13, (1, 0)), (13, (0xFF, 0xFF)), (10, (0, 0)), (10, (0xFF, 0xFF))):
        disk.poke(entry + offset, *value)
        refused(lambda: disk.poke(entry, *original))
    for address, value, good in (
            (DIRECTORY + 6, 0x10, 0),                   # free pointer
            (disk.rd_banks, 2, 1),
            (disk.rd_map, 0, bank),                     # not our bank
            (disk.table_address + bank, APP, RAMDISK),
            (DIRECTORY + 3, ord("S"), ord("X"))):
        disk.poke(address, value)
        refused(lambda: disk.poke(address, good))
    disk.check({"BAD": pattern(500, 1)})


def test_reset(disk):
    """Soft RESET keeps the files, hardware reset empties the disk."""
    data = pattern(0x3F80, 1)
    disk.save("PAD", pattern(100, 2))
    disk.save("STAY", data)                             # crosses into a second bank
    disk.shell("XBANK 6", "EXRAM OK")
    disk.shell("RESET", "> ")
    disk.check({"PAD": pattern(100, 2), "STAY": data})

    disk.poke(disk.rd_map, 0)                           # inconsistent: reformatted
    disk.shell("RESET", "> ")
    disk.check({})
    assert disk.table() == [0] * 32

    disk.save("GONE", data)
    disk.studio.command("reset")
    disk.finish()
    disk.check({})
    assert disk.table() == [0] * 32
    disk.shell("DIR", "empty")


def test_basic(disk):
    """SAVE/NEW/LOAD/LIST with the program file across a bank boundary."""
    pad = pattern(0x3F00, 1)
    disk.save("PAD", pad)

    def basic(text, expected="", steps=8000000):
        result = disk.studio.send(text, 50000) + disk.studio.output(steps)
        assert expected.encode() in result, (text[:40], result[-200:])
        return result.decode()

    basic("BASIC\r", "BASIC>")
    source = [f"{10 * i} REM LINE NUMBER {i} OF THE PROGRAM" for i in range(1, 31)]
    for line in source:
        basic(line + "\r", steps=600000)
    basic("SAVE PROG\r", "Saved.")
    program = disk.entries()["PROG"]
    assert program["page"] == 63 and program["size"] > 256, program
    basic("NEW\r")
    basic("LOAD PROG\r", "Loaded.")
    assert basic("LIST\r").split("\r\n")[1:31] == source
    first = disk.stored(63, 1)
    bank = disk.banks_used()[0]

    basic("BYE\r", "> ")
    disk.shell(f"XBANK {bank}", "EXRAM OK")
    disk.load(0x2000, bytes((0xA9, 0xFF, 0x8D, 0x00, 0xBF, 0x60)))
    disk.shell("GO 2000", "Done.")
    assert disk.stored(63, 1) == b"\xff" != first
    basic("BASIC\r", "BASIC>")
    basic("LOAD PROG\r", "?BAD FILE")
    basic("LOAD PAD\r", "?BAD FILE")
    basic("LOAD MISSING\r", "Not found.")


def test_open_files(disk):
    """OS_FGETC across a bank boundary; an open file cannot be changed."""
    pad, data = pattern(0x3F00, 1), pattern(700, 2)
    disk.save("PAD", pad)
    disk.save("LIVE", data)
    buffer, fd = 0x3000, 0x1900
    name = SOURCE + 0x40
    code = bytearray((0xA9, name & 255, 0xA2, name >> 8, 0x20, 0x54, 0xFF, 0x8D, fd & 255, fd >> 8))
    loop = len(code)
    code += bytes((0xAE, fd & 255, fd >> 8, 0x20, 0x5A, 0xFF, 0xB0, 0))
    branch = len(code) - 1
    store = len(code)
    code += bytes((0x8D, buffer & 255, buffer >> 8))
    low = SOURCE + store + 1
    code += bytes((0xEE, low & 255, low >> 8, 0xD0, 3, 0xEE, (low + 1) & 255, (low + 1) >> 8))
    code += bytes((0x80, (loop - (len(code) + 2)) & 255))
    code[branch] = len(code) - (branch + 1)
    code.append(0x60)
    disk.shell("XBANK 7", "EXRAM OK")
    disk.load(SOURCE, bytes(code))
    disk.load(name, b"LIVE\0")
    disk.shell(f"GO {SOURCE:04X}", "Done.", 5000000)
    assert bytes(disk.peek(buffer, len(data))) == data
    disk.selected(7)
    before = disk.snapshot()
    disk.save("LIVE", b"Q", expected="?CLOSE FILES FIRST")
    disk.shell("DEL LIVE", "?CLOSE FILES FIRST")
    assert disk.snapshot() == before
    disk.load(SOURCE, bytes((0xAE, fd & 255, fd >> 8, 0x20, 0x57, 0xFF, 0x60)))
    disk.shell(f"GO {SOURCE:04X}", "Done.")
    disk.save("LIVE", b"Q")
    disk.check({"PAD": pad, "LIVE": b"Q"})


def test_without_card(disk):
    assert disk.peek(disk.rd_mode) == [1] and disk.header()[:4] == b"APOS"
    disk.save("A", pattern(100, 1))
    assert disk.table() == [0] * 32
    disk.shell("RESET", "> ")
    disk.shell("DIR", "[DAT]")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    parser.add_argument("--listing", type=Path, required=True, help="appartus_ramdisk.lst")
    parser.add_argument("--examples", type=Path, help="built examples/p65 output")
    parser.add_argument("--only", help="run tests whose name contains this")
    args = parser.parse_args()
    full = (args.examples / "FULL512.P65").read_bytes() if args.examples else FULL
    cases = [(test, banks) for banks in (32, 8) for test in (test_storage, test_full,
             test_p65_conflicts, test_programs, test_corrupt, test_reset, test_basic,
             test_open_files)] + [(test_without_card, 0)]
    failed = 0
    for test, banks in cases:
        if args.only and args.only not in test.__name__:
            continue
        options = {"banks": banks} if banks else {"exram": False}
        disk = Disk(args.cli.resolve(), args.rom.resolve(), args.map.resolve(),
                    args.listing.resolve(), **options)
        try:
            if test is test_open_files and not disk.has_vfs:
                print("skip", test.__name__, banks, "(no file descriptors)")
                continue
            test(disk, full) if test is test_p65_conflicts else test(disk)
            print("ok  ", test.__name__, banks)
        except AssertionError as error:
            import traceback
            failed += 1
            line = traceback.extract_tb(error.__traceback__)
            print("FAIL", test.__name__, banks, [f.lineno for f in line], str(error)[:400])
        finally:
            disk.studio.close()
    if failed:
        raise SystemExit(f"{failed} banked RAMDisk tests failed")


if __name__ == "__main__":
    main()
