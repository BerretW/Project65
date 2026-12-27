"""RDPACK.P65: compaction of the EXRAM RAMDisk on 32, 8 and 0 banks.

Needs an EXRAM ROM, its map and the ramdisk listing, and the built examples.
A ROM with OS_RD_MAINT (profile D) gets the full checks; a ROM without it
(profile B) must refuse and leave the disk alone.
"""

import argparse
import random
from pathlib import Path

from test_exram_bank import APP, RAMDISK
from test_p65_lifecycle import MOD
from test_ramdisk_banked import BANK, DIRECTORY, SOURCE, Disk, pattern

PACKED = "RAMDisk packed."
RD_MAINT = 0xFFB1


class Pack:
    def __init__(self, cli, rom, map_path, listing, examples, **options):
        self.disk = Disk(cli, rom, map_path, listing, **options)
        self.examples = examples
        self.external_basic = rom.read_bytes()[0xFFB8 - 0xC000:0xFFBA - 0xC000] == b"\x01\x4c"

    def image(self, name="RDPACK"):
        return (self.examples / f"{name}.P65").read_bytes()

    def load(self):
        self.disk.serial(self.image())

    def run(self, expected=PACKED):
        result = self.disk.shell("XRUN RDPACK", "EXRAM OK", 10000000)
        assert expected.encode() in result, result

    def run_hex(self, expected=PACKED):
        disk = self.disk
        disk.studio.send("LOAD\r", 500000)
        for record in (self.examples / "RDPACK.hex").read_text().split():
            result = disk.studio.send(record + "\r\n", 200000)
        result = disk.finish(result)
        assert b"iHEX OK." in result, result[-200:]
        disk.shell("GO 1800", expected, 10000000)

    def save(self, name, data, address=SOURCE, kind=" DATA"):
        self.disk.load(address, data)
        self.disk.shell(f"SAVE {name} {address:04X} {len(data):04X}{kind}", "Saved.")

    def records(self):
        """Directory entries by slot, without the storage page."""
        image = self.disk.header()
        entries = [image[0x10 + 16 * i:0x20 + 16 * i] for i in range(16)]
        return image[:5], [e[:13] + e[15:] for e in entries], (self.disk.read(0x7e70,128) if self.disk.ap3 else b"")

    def delete(self, files, *names):
        for name in names:
            self.disk.shell(f"DEL {name}", "Deleted.")
            del files[name]

    def packed(self, files, run=None):
        """Pack, then check contents, metadata, banks and the other owners."""
        disk = self.disk
        metadata = self.records()
        others = [o if o != RAMDISK else 0 for o in disk.table()]
        (run or self.run)()
        disk.check(files)
        assert self.records() == metadata
        ordered = sorted(disk.entries().values(), key=lambda item: item["page"])
        page = 0
        for item in ordered:
            assert item["page"] == page, ordered
            page += (item["size"] + 255) // 256
        assert disk.free_page() == page
        assert [o if o != RAMDISK else 0 for o in disk.table()] == others


def fragmented(pack):
    """Files over several banks (more than 64 KiB when there is room)."""
    free = pack.disk.table()[:pack.disk.banks].count(0)
    files = {"ONE": pattern(10, 1)}
    pack.save("ONE", files["ONE"])
    for number in range(min(6, free - 1)):
        name = f"BIG{number}"
        files[name] = pattern(0x3F00 - 300 + number * 101, 10 + number)
        pack.save(name, files[name])
    for name, size, address in (("B", 256, 0x2000), ("C", 1, 0x3000), ("D", 257, 0x3500),
                                ("E", 5000, 0x2100)):
        files[name] = pattern(size, size)
        pack.save(name, files[name], address)
    files["PROG"] = bytes((0xA9, 0x42, 0x8D, 0x00, 0x30, 0x60)) + pattern(900, 3)
    pack.save("PROG", files["PROG"], 0x2000, "")
    return files


def test_compaction(pack):
    disk = pack.disk
    pack.load()
    rdpack = disk.table()
    disk.shell("XBANK 5", "EXRAM OK")
    pack.packed({})                             # empty disk
    assert disk.table() == rdpack

    files = fragmented(pack)
    before = disk.snapshot()
    pack.packed(files)                          # nothing to move
    assert disk.snapshot() == before

    pack.delete(files, "ONE", "BIG1", "BIG3", "C", "E")     # first page only: overlapping
    used = len(disk.banks_used())
    pack.packed(files)
    assert len(disk.banks_used()) < used        # released
    disk.check_free()

    before = disk.snapshot()
    pack.packed(files)                          # repeated
    assert disk.snapshot() == before
    disk.selected(5)

    disk.poke(0x3000, 0)
    disk.shell("RUN PROG", "Done.")
    assert disk.peek(0x3000) == [0x42]

    rng = random.Random(disk.banks)
    for number in range(4):                     # more holes, random sizes
        name = f"R{number}"
        files[name] = pattern(rng.randrange(1, 0x2000), number)
        pack.save(name, files[name])
    pack.delete(files, *rng.sample(sorted(files), 5))
    pack.packed(files)

    pack.delete(files, *list(files))
    pack.packed({})
    assert disk.table() == rdpack
    disk.selected(5)


def test_resident(pack):
    """Loaded applications, a driver and BASICEXT are neither moved nor changed."""
    disk = pack.disk
    for name in ("COUNTER", "TESTDRV", "BASIC" if pack.external_basic else "BASICEXT"):
        disk.serial(pack.image(name))
    pack.load()
    files = fragmented(pack)
    pack.delete(files, "ONE", "BIG0", "BIG2", "D")
    owners = disk.table()
    banks = [owners.index(MOD + slot) for slot in range(3)]     # not RDPACK's own

    def modules():
        return disk.peek(disk.mod_state, 8), [disk.bank(bank, BANK) for bank in banks]

    before, listing = modules(), disk.shell("XLIST", "COUNTER")
    pack.packed(files)
    assert modules() == before and disk.shell("XLIST", "COUNTER") == listing
    disk.command("XRUN COUNTER")
    disk.shell("BASIC", "BASIC>")
    disk.type_line("10 PRINT 1")
    disk.type_line("RENUM 100")
    disk.shell("LIST", "100 PRINT 1")


def test_invalid(pack):
    """Damaged metadata is reported and nothing is moved."""
    disk = pack.disk
    pack.load()
    files = {"ONE": pattern(0x3F00, 1), "TWO": pattern(600, 2), "GAP": pattern(300, 3),
             "END": pattern(0x3000, 4)}
    for name, data in files.items():
        pack.save(name, data)
    pack.delete(files, "GAP")                   # something to move
    entries = disk.entries()
    two = DIRECTORY + 0x10 + entries["TWO"]["slot"] * 16
    end = DIRECTORY + 0x10 + entries["END"]["slot"] * 16
    first = disk.banks_used()[0]
    free = disk.free_page()
    cases = [
        (end + 13, (entries["TWO"]["page"], 0)),            # overlap
        (two + 13, (1, 0)),
        (end + 10, (0, 0)),                                 # empty
        (end + 10, (0xFF, 0xFF)),
        (end + 13, (free & 255, free >> 8)),                # past the free page
        (end + 13, (0xFF, 0xFF)),
        (DIRECTORY + 4, (2,)),                              # file count
        (DIRECTORY + 4, (4,)),
        (DIRECTORY + 3, (ord("S"),)),                       # signature
        (disk.rd_banks, (1,)),
        (disk.rd_map, (first + 1,)),
        (disk.table_address + first, (APP,)),
    ]
    stored = list(disk.banks_used())

    def state():
        return (disk.header(), disk.table(), disk.peek(disk.rd_banks),
                disk.peek(disk.rd_map, 32), [disk.bank(b, BANK) for b in stored])

    for address, value in cases:
        original = disk.peek(address, len(value))
        disk.poke(address, *value)
        before = state()
        pack.run("?INVALID RAMDISK")
        assert state() == before, (address, value)
        disk.poke(address, *original)
    pack.packed(files)


def test_busy(pack):
    """An open file descriptor keeps the disk in place."""
    disk = pack.disk
    pack.load()
    pack.save("PAD", pattern(300, 1))
    pack.save("LIVE", pattern(700, 2))
    disk.shell("DEL PAD", "Deleted.")
    name, fd = SOURCE + 0x40, 0x1900
    disk.load(SOURCE, bytes((0xA9, name & 255, 0xA2, name >> 8, 0x20, 0x54, 0xFF,
                             0x8D, fd & 255, fd >> 8, 0x60)))
    disk.load(name, b"LIVE\0")
    disk.shell(f"GO {SOURCE:04X}", "Done.")
    before = disk.snapshot()
    pack.run("?CLOSE FILES FIRST")
    assert disk.snapshot() == before
    disk.load(SOURCE, bytes((0xAE, fd & 255, fd >> 8, 0x20, 0x57, 0xFF, 0x60)))
    disk.shell(f"GO {SOURCE:04X}", "Done.")
    pack.packed({"LIVE": pattern(700, 2)})


def test_full(pack):
    """No bank left for the module: RDPACK.hex packs from internal RAM."""
    disk = pack.disk
    for bank in range(3, disk.banks):
        assert disk.claim(bank, APP)
    files = {f"F{number}": pattern(0x3F00, number) for number in range(3)}
    for name, data in files.items():
        pack.save(name, data)
    pack.delete(files, "F0")
    assert RAMDISK in disk.table() and 0 not in disk.table()[:disk.banks]
    disk.serial_rejected(pack.image(), b"?NOT ENOUGH BANKS")
    disk.check(files)
    pack.packed(files, pack.run_hex)
    assert disk.table()[:disk.banks].count(0) == 1
    pack.load()
    pack.packed(files)


def test_sd(pack):
    disk = pack.disk
    disk.studio.command(f"sd-import-p65 /RDPACK.P65 {pack.examples / 'RDPACK.P65'}")
    disk.command("XLOAD /RDPACK.P65")
    files = {"A": pattern(600, 1), "B": pattern(700, 2)}
    for name, data in files.items():
        pack.save(name, data)
    pack.delete(files, "A")
    pack.packed(files)


def test_no_service(pack):
    """An EXRAM ROM without VFS/PACK refuses and leaves the disk alone."""
    disk = pack.disk
    pack.load()
    files = {"A": pattern(600, 1), "B": pattern(700, 2)}
    for name, data in files.items():
        pack.save(name, data)
    disk.shell("DEL A", "Deleted.")
    before = disk.snapshot()
    pack.run("?NO PACK SERVICE")
    pack.run_hex("?NO PACK SERVICE")
    assert disk.snapshot() == before
    disk.shell("PACK", "?Cmd: PACK")


def test_no_card(pack):
    """Without EXRAM the module is refused and everything else keeps working."""
    disk = pack.disk
    disk.serial_rejected(pack.image())
    disk.shell("PACK", "?Cmd: PACK")
    pack.run_hex("?NO PACK SERVICE")

    body = bytes((0xA9, 0x42, 0x8D, 0x00, 0x30, 0x60))
    pack.save("KEEP", body, 0x2000, "")
    disk.shell("DIR", "KEEP")
    disk.load(0x2000, bytes(len(body)))
    disk.shell("RUN KEEP", "Done.")             # loaded from the RAMDisk
    assert disk.peek(0x3000) == [0x42]
    if pack.external_basic:
        disk.shell("BASIC", "?NO SUCH P65")
    else:
        disk.shell("BASIC", "BASIC>")
        disk.type_line("10 PRINT 6*7")
        disk.shell("SAVE PRG", "Saved.")
        disk.shell("NEW", "BASIC>")
        disk.shell("LOAD PRG", "Loaded.")
        disk.shell("RUN", "42")
        disk.shell("BYE", "> ")
    disk.shell("DEL KEEP", "Deleted.")
    disk.format()
    disk.shell("DIR", "empty")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    parser.add_argument("--listing", type=Path, required=True,
                        help="appartus_ramdisk.lst of the same build")
    parser.add_argument("--examples", type=Path, required=True)
    args = parser.parse_args()
    rom = args.rom.resolve()
    service = rom.read_bytes()[RD_MAINT - 0x10000] == 0x4C
    has_vfs = "_rd_verify" in args.map.read_text(encoding="utf-8")

    if service:
        runs = [(test, {"banks": banks}) for banks in (32, 8)
                for test in (test_compaction, test_resident, test_invalid, test_busy, test_full)
                if test is not test_busy or has_vfs]
        runs.append((test_sd, {"sd": True}))
    else:
        runs = [(test_no_service, {"banks": banks}) for banks in (32, 8)]
    runs.append((test_no_card, {"exram": False}))

    for test, options in runs:
        pack = Pack(args.cli.resolve(), rom, args.map.resolve(), args.listing.resolve(),
                    args.examples.resolve(), **options)
        try:
            test(pack)
        finally:
            pack.disk.studio.close()
        print("OK", test.__name__, options)
    print("RDPACK checks passed")


if __name__ == "__main__":
    main()
