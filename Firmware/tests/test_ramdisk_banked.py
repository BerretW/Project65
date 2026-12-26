"""EXRAM-banked RAMDisk: every check reads the stored bytes out of the banks.

Needs an EXRAM ROM. PACK and file descriptor cases run when the ROM has them.
BASIC, GO and RUN memory limits are checked with and without a card; the rest of
the fallback without a card is covered by test_ramdisk.py.
"""

import argparse
import random
import re
from pathlib import Path

from test_p65_lifecycle import (APP, FULL, KERNEL, MOD, RAMDISK, SMALL, THREE,
                                Lifecycle)

SOURCE, LIMIT = 0x1800, 0x5800      # internal RAM used as SAVE source
DIRECTORY = 0x7EF0                  # header, then 16 directory entries
BANK = 0x4000
MARKER = bytes((0xF0, 0xF1, 0xF2, 0xF3, 0x0C, 0x0D, 0x0E, 0x0F))


def pattern(size, seed):
    rng = random.Random(seed)
    return bytes(rng.randrange(256) for _ in range(size))


def marked(data, *positions):
    """data with MARKER centred on every position that falls inside it."""
    result = bytearray(data)
    for position in positions:
        for index, value in enumerate(MARKER, position - 4):
            if 0 <= index < len(result):
                result[index] = value
    return bytes(result)


def basic_program(size):
    """A stored BASIC program of exactly size bytes, its lines and its result."""
    last = (30000, "PRINT A")
    lines, used, number = [], 2 + 3 + len(last[1]), 1
    while size - used >= 140:
        lines.append((number, f"A=A+1:REM {number:04d} " + "x" * 45))
        used += 3 + len(lines[-1][1])
        number += 1
    count = len(lines)
    for length in (70, size - used - 70):
        lines.append((number, "REM " + "y" * (length - 7)))
        number += 1
    lines.append(last)
    data = b"".join(n.to_bytes(2, "little") + text.encode() + b"\0"
                    for n, text in lines) + b"\0\0"
    assert len(data) == size
    return data, [f"{n} {text}" for n, text in lines], count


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

    def read(self, address, count):
        data = b""
        while len(data) < count:
            data += bytes(self.peek(address + len(data), min(count - len(data), 4096)))
        return data

    def has_card(self):
        return self.peek(self.rd_mode) == [0x80]

    def type_line(self, line):
        return (self.studio.send(line + "\r", 50000) + self.studio.output(600000)).decode()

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
        assert self.has_card() and self.header()[:4] == b"AP2X"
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
    disk.serial(SMALL)                                  # module 1 in bank 0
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
    assert disk.peek(disk.mod_state) == [2]
    disk.check_banks(SMALL)

    # A partly possible allocation takes nothing.
    disk.format()
    assert disk.claim(banks - 3, APP) and disk.claim(banks - 4, APP)
    disk.save("ONE", pattern(100, 1))
    before = disk.snapshot()
    disk.save("TWO", pattern(0x4000, 2), expected="?RAMDisk full")
    assert disk.snapshot() == before

    # XDEL and FORMAT leave each other's banks alone.
    disk.shell("XDEL ALL", "EXRAM OK")
    disk.check({"ONE": pattern(100, 1)})
    assert disk.table()[0] == 0
    disk.serial(SMALL)
    disk.format()
    assert disk.peek(disk.mod_state) == [2] and disk.table()[0] == MOD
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
    disk.serial_rejected(THREE, b"?NOT ENOUGH BANKS")
    disk.check({"HIGH": pattern(10, 1)})
    disk.shell("XTEST", "EXRAM", 5000000)
    disk.check({"HIGH": pattern(10, 1)})
    for bank in range(3, disk.banks):
        assert disk.free(bank, APP)
    disk.shell("XDEL ALL", "EXRAM OK")
    if disk.banks == 32:
        disk.serial_rejected(full_image, b"?NOT ENOUGH BANKS")
        disk.check({"HIGH": pattern(10, 1)})
        disk.shell("DEL HIGH", "Deleted.")
        disk.serial(full_image)
        assert disk.table() == [MOD] * 32
        disk.save("NOPE", b"x", expected="?RAMDisk full")
        disk.check({})
        disk.check_banks(full_image)
    else:
        disk.format()
        disk.serial(THREE)
        assert disk.table()[:3] == [MOD] * 3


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


def test_boundaries(disk):
    """Exact byte order around page, bank and 64 KiB boundaries, written and read."""
    sizes = (("S255", 255), ("S256", 256), ("S257", 257), ("PAD0", 59 * 256),
             ("BANK", 0x300), ("PAD1", 0x3F00), ("PAD2", 0x3F00), ("PAD3", 0x3F00),
             ("WIDE", 0x301))
    files, page = {}, 0
    for seed, (name, size) in enumerate(sizes):
        start = page * 256
        positions = [255, 256] + [edge - start for edge in (BANK, 0x10000)]
        files[name] = b"\x60" + marked(pattern(size, seed), *positions)[1:]    # RTS
        disk.save(name, files[name], kind="")
        assert disk.entries()[name]["page"] == page, name
        page += (size + 255) // 256
    assert disk.entries()["BANK"]["page"] == 63 and disk.entries()["WIDE"]["page"] == 255
    disk.check(files)
    banks = disk.banks_used()
    for low, high in ((0, 1), (3, 4)):          # the second pair straddles 64 KiB
        assert disk.bank(banks[low], BANK)[-4:] == MARKER[:4]
        assert disk.bank(banks[high], 4) == MARKER[4:]
    for name, data in files.items():
        disk.load(SOURCE, bytes(len(data)))
        disk.shell(f"RUN {name}", "Done.", 5000000)
        assert disk.read(SOURCE, len(data)) == data, name


def test_corrupt_map(disk):
    """A damaged bank map or counter is refused without releasing anything."""
    banks = disk.banks
    files = {"ONE": pattern(0x3F00, 1), "TWO": pattern(600, 2)}
    for name, data in files.items():
        disk.save(name, data)
    first, second = disk.banks_used()
    sentinels = disk.own(APP, 0) | disk.own(KERNEL, 1)

    def state():
        return (disk.header(), disk.table(), disk.peek(disk.rd_banks),
                disk.peek(disk.rd_map, 32), disk.bank(first, BANK), disk.bank(second, BANK))

    free, count, table = DIRECTORY + 5, disk.rd_banks, disk.rd_map
    cases = [
        [(count, (1,))], [(count, (3,))], [(count, (200,))],
        [(free, ((banks + 1) * 64).to_bytes(2, "little")), (count, (banks + 1,))],
        [(free, (33 * 64).to_bytes(2, "little")), (count, (33,))],
        [(table + 1, (first,))],            # duplicate
        [(table, (0,))],                    # an application's bank
        [(table, (2,))],                    # a free bank
        [(table + 1, (banks,))], [(table + 1, (200,))],
    ]
    for case in cases:
        originals = [(address, disk.peek(address, len(value))) for address, value in case]
        for address, value in case:
            disk.poke(address, *value)
        before = state()
        for line in ("DEL ONE", "DEL TWO", f"SAVE ONE {SOURCE:04X} 000A DATA"):
            disk.shell(line, "?INVALID RAMDISK")
        disk.shell("RUN ONE", "?")
        assert state() == before, case
        disk.intact(sentinels)
        for address, value in originals:
            disk.poke(address, *value)
        disk.check(files)

    disk.poke(disk.rd_map, 0)
    disk.poke(disk.rd_banks, 200)
    disk.format()
    disk.check({})
    assert disk.table()[:2] == [APP, KERNEL] and RAMDISK not in disk.table()
    disk.intact(sentinels)


def test_basic_capacity(disk):
    """With a card the program area ends at $6F00 instead of $4F00."""
    limit = 0x6F00 - 0x2000
    big, lines, count = basic_program(limit)
    over = basic_program(limit + 1)[0]
    for name, data in (("BIG", big), ("OVER", over)):
        disk.load(SOURCE, data)
        disk.shell(f"SAVE {name} {SOURCE:04X} {len(data):04X} DATA", "Saved.")
    disk.shell("BASIC", "BASIC>")
    disk.type_line("10 PRINT 7")
    disk.shell("LOAD OVER", "?BAD FILE")
    disk.shell("LIST", "10 PRINT 7")
    disk.shell("LOAD BIG", "Loaded.")
    assert disk.read(0x2000, limit) == big
    disk.shell("RUN", f"\r\n{count}\r\n")
    disk.shell("DIM Z(1790)", "BASIC>")         # fills the whole array area
    disk.shell("Z(1790)=7", "BASIC>")
    disk.shell("PRINT Z(1790)", "\r\n7\r\n")
    assert disk.read(0x2000, limit) == big
    assert "?PROG FULL" in disk.type_line("31000 REM")
    assert disk.read(0x2000, limit) == big
    disk.type_line("30000")
    assert "?PROG FULL" not in disk.type_line("30000 PRINT A")
    assert disk.read(0x2000, limit) == big

    disk.shell("SAVE COPY", "Saved.")
    item = disk.entries()["COPY"]
    assert disk.stored(item["page"], item["size"]) == big
    disk.shell("NEW", "OK")
    disk.shell("LOAD COPY", "Loaded.")
    listed = disk.shell("LIST", "BASIC>").decode().split("\r\n")
    assert listed[1:len(lines) + 1] == lines
    disk.shell("RUN", f"\r\n{count}\r\n")
    disk.shell("BYE", "> ")
    disk.check({"BIG": big, "OVER": over, "COPY": big})


def test_basic_limit_without_card(disk):
    """Without a card the program area still ends at $4F00."""
    text = "REM " + "z" * 60
    size = 3 + len(text)
    accepted = (0x4EFF - 0x2000) // size
    header = disk.header()
    disk.shell("BASIC", "BASIC>")
    for number in range(1, accepted + 1):
        assert "?PROG FULL" not in disk.type_line(f"{number} {text}"), number
    end = 0x2000 + accepted * size
    program = disk.read(0x2000, end + 2 - 0x2000)
    assert program[-2:] == b"\0\0" and program[-size - 2:-size] == accepted.to_bytes(2, "little")
    assert "?PROG FULL" in disk.type_line(f"{accepted + 1} {text}")
    assert disk.read(0x2000, len(program)) == program
    assert disk.header() == header


def test_arrays_strings(disk):
    """Arrays grow up and strings down in 3584 bytes below $7E00 or $5E00."""
    top = 0x7E00 if disk.has_card() else 0x5E00
    base, header = top - 0xE00, disk.header()
    text = "ABCDEFGHIJKLMNOPQRST"               # exactly what DIM A(1780) leaves
    disk.shell("BASIC", "BASIC>")
    for line in ("10 DIM A(1780)", "20 A(0)=111:A(1780)=12345", f'30 B$="{text}"',
                 "40 PRINT A(0):PRINT A(1780):PRINT B$"):
        disk.type_line(line)
    disk.shell("RUN", f"111\r\n12345\r\n{text}\r\n")
    program = disk.read(0x2000, 0x100)
    assert disk.read(top - len(text), len(text)) == text.encode()
    assert disk.read(base + 2 + 2 * 1780, 2) == (12345).to_bytes(2, "little")
    disk.shell('C$="X"', "?RANGE ERROR")
    disk.shell("DIM D(0)", "?RANGE ERROR")
    disk.shell("PRINT B$", f"\r\n{text}\r\n")
    disk.shell("PRINT A(1780)", "\r\n12345\r\n")
    disk.shell('B$="Q"', "BASIC>")
    disk.shell('C$="X"', "BASIC>")
    disk.shell("PRINT B$:PRINT C$:PRINT A(1780)", "\r\nQ\r\nX\r\n12345\r\n")
    assert disk.read(0x2000, 0x100) == program and disk.header() == header


def test_native_memory(disk):
    """GO and RUN reach the reclaimed RAM, but never the directory."""
    card = disk.has_card()
    go_end, run_end = (0x7E00, 0x7EF0) if card else (0x5E00, 0x6000)
    code = bytes((0xA9, 0x5A, 0x8D, 0x00, 0x30, 0x60))      # STA $3000

    disk.load(go_end - 0x100, code)
    disk.poke(0x3000, 0)
    disk.shell(f"GO {go_end - 0x100:04X}", "Done.")
    assert disk.peek(0x3000) == [0x5A]
    disk.shell(f"GO {go_end:04X}", "?Args.")

    programs = [("TOP", run_end - 0x80, 0x80)]
    if card:
        programs.append(("CROSS", 0x5F80, 0x100))           # across the old limit
    for name, address, size in programs:
        body = code + pattern(size - len(code), size)
        disk.load(address, body)
        disk.shell(f"SAVE {name} {address:04X} {size:04X}", "Saved.")
        disk.load(address, bytes(size))
        disk.poke(0x3000, 0)
        disk.shell(f"RUN {name}", "Done.")
        assert disk.peek(0x3000) == [0x5A] and disk.read(address, size) == body, name

    load = DIRECTORY + 0x10 + 8                             # load address of TOP
    header = disk.header()
    for target in (run_end - 0x7F, run_end, 0x7EF0, 0x7F00):
        disk.poke(load, *target.to_bytes(2, "little"))
        before = disk.header()
        disk.shell("RUN TOP", "?Run error.")
        assert disk.header() == before, hex(target)
    disk.poke(load, *(run_end - 0x80).to_bytes(2, "little"))
    assert disk.header() == header


def test_without_card(disk):
    assert disk.peek(disk.rd_mode) == [1] and disk.header()[:4] == b"AP2S"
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
             test_p65_conflicts, test_programs, test_boundaries, test_corrupt,
             test_corrupt_map, test_reset, test_basic, test_basic_capacity,
             test_arrays_strings, test_native_memory, test_open_files)]
    cases += [(test, 0) for test in (test_without_card, test_basic_limit_without_card,
                                     test_arrays_strings, test_native_memory)]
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
