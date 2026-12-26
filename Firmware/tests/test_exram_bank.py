"""EXRAM bank ownership: OS_BANK_ALLOC/FREE/CLAIM/COUNT with 32, 8 and 0 banks.

The 8-bank card uses Studio's mirroring model (--exram-banks 8).
"""

import argparse
from pathlib import Path
import re

from test_p65 import Studio

SHELL, EXRAM_INFO = 0xFF36, 0xFF87
ALLOC, FREE, CLAIM, COUNT = 0xFF8A, 0xFF8D, 0xFF90, 0xFF93
KERNEL, P65, RAMDISK, APP = 0x01, 0x02, 0x04, 0x10
INVALID_OWNERS = (0x00, 0x05, 0x0F)


class Machine:
    def __init__(self, cli, rom, map_path, exram=True, sd=False, banks=32):
        self.banks = banks if exram else 0
        text = map_path.read_text(encoding="utf-8")
        bss = re.search(r"^BSS\s+([0-9A-F]{6})", text, re.MULTILINE)
        module = re.search(r"^appartus_exram\.o:\n(?:    .*\n)*?    BSS +Offs=([0-9A-F]+)",
                           text, re.MULTILINE)
        self.table_address = int(bss[1], 16) + int(module[1], 16)
        self.count_address = int(re.search(r"\b_ex_count\s+([0-9A-F]{6})", text)[1], 16)
        self.studio = Studio(cli, rom, exram=exram, sd=sd, banks=banks)
        assert b"> " in self.studio.output(1000000)

    def go(self, program, steps=200000):
        self.studio.command("write 3000 " + program.hex())
        output = self.studio.send("GO 3000\r", steps)
        assert b"> " in output, output

    def call(self, address, a=0, x=0):
        """Call a kernel entry; returns (carry, A, X, Y). Y is $5A on entry."""
        self.go(bytes((0xA9, a, 0xA2, x, 0xA0, 0x5A, 0x20, address & 255, address >> 8,
                       0x08, 0x8D, 0x00, 0x32, 0x8E, 0x01, 0x32, 0x8C, 0x03, 0x32,
                       0x68, 0x8D, 0x02, 0x32, 0x60)))
        a, x, flags, y = self.studio.command("read 3200 4")["bytes"]
        return flags & 1, a, x, y

    def table(self):
        return self.studio.command(f"read {self.table_address:x} 32")["bytes"]

    def force_count(self, banks):
        self.studio.command(f"write {self.count_address:x} {banks:02x}")

    def alloc(self, owner):
        carry, a, _, _ = self.call(ALLOC, owner)
        assert carry or self.table()[a] == owner, (owner, a)
        return None if carry else a

    def claim(self, bank, owner):
        carry, a, x, _ = self.call(CLAIM, owner, bank)
        assert (a, x) == (owner, bank), (a, x)
        return not carry

    def free(self, bank, owner):
        carry, a, x, y = self.call(FREE, owner, bank)
        assert (a, x, y) == (owner, bank, 0x5A), (a, x, y)
        return not carry

    def count(self, owner=0):
        carry, a, _, _ = self.call(COUNT, owner)
        assert not carry, owner
        return a


def check_ownership(machine, banks):
    """Every rule of the four calls, ending with all banks free again."""
    expected = [0] * 32
    assert machine.table() == expected
    assert machine.count() == banks and machine.count(APP) == 0

    # Highest bank first; $01 and $10-$FF are valid owners.
    for owner, bank in ((KERNEL, banks - 1), (APP, banks - 2), (0xFF, banks - 3)):
        assert machine.alloc(owner) == bank
        expected[bank] = owner

    assert machine.claim(0, P65)
    expected[0] = P65
    for bank, owner in ((0, P65), (0, APP), (banks - 1, APP)):
        assert not machine.claim(bank, owner), (bank, owner)
    for bank in {banks, 32, 255}:
        assert not machine.claim(bank, APP), bank
        assert not machine.free(bank, APP), bank

    for owner in INVALID_OWNERS:
        assert machine.alloc(owner) is None, owner
        assert not machine.claim(1, owner), owner
        assert not machine.free(1, owner), owner    # bank 1 is free: $00 must not match
    for owner in INVALID_OWNERS[1:]:
        assert machine.call(COUNT, owner)[:2] == (1, 0), owner
    assert not machine.free(0, APP)                 # somebody else's bank
    assert not machine.free(1, APP)                 # free bank
    assert machine.table() == expected

    assert machine.free(banks - 1, KERNEL)
    assert not machine.free(banks - 1, KERNEL)      # double free
    assert machine.alloc(RAMDISK) == banks - 1
    expected[banks - 1] = RAMDISK

    # Allocation steps over a claimed bank and stops when nothing is left.
    assert machine.claim(banks - 4, APP)
    expected[banks - 4] = APP
    for bank in reversed([i for i in range(banks) if not expected[i]]):
        assert machine.alloc(APP) == bank
        expected[bank] = APP
    assert machine.alloc(APP) is None
    assert machine.table() == expected
    assert machine.count() == 0
    assert machine.count(APP) == expected.count(APP)
    assert machine.count(P65) == 1 and machine.count(0xFF) == 1

    for bank, owner in enumerate(expected[:banks]):
        assert machine.free(bank, owner), (bank, owner)
    assert machine.count() == banks and machine.table() == [0] * 32


def test_cards(cli, rom, map_path, banks):
    """Ownership rules on a probed card, then preservation across later probes."""
    machine = Machine(cli, rom, map_path, banks=banks)
    studio = machine.studio
    try:
        assert b"EXRAM OK" in studio.send("XBANK 7\r")
        studio.command("write 3300 a9a58d008060")          # marker in bank 7
        assert b"> " in studio.send("GO 3300\r", 200000)
        marker = studio.command("read-bank 7 8000 1")["hex"]
        assert marker == "A5", marker
        check_ownership(machine, banks)
        assert studio.command("status")["exram_bank"] == 7
        assert studio.command("read-bank 7 8000 1")["hex"] == marker

        assert machine.alloc(KERNEL) == banks - 1
        assert machine.claim(0, P65)
        owned = machine.table()
        for _ in range(2):
            assert f"/{banks:02X} ".encode() in studio.send("XINFO\r")
            assert machine.call(EXRAM_INFO)[:3] == (1, banks, 64)
        # OS_SHELL and soft RESET ($FF00) release the P65 banks only.
        owned[0] = 0
        machine.go(bytes((0x4C, SHELL & 255, SHELL >> 8)), 1000000)  # reprobes too
        assert machine.table() == owned
        assert b"?EXRAM IN USE" in studio.send("XTEST\r", 1000000)
        assert machine.claim(0, P65)
        assert b"> " in studio.send("RESET\r", 1000000)
        assert machine.table() == owned and machine.count() == banks - 1

        # Only a hardware reset releases everything.
        studio.command("reset")
        assert b"> " in studio.output(1000000)
        assert machine.table() == [0] * 32 and machine.count() == banks
    finally:
        studio.close()


def test_mirroring(cli, rom, map_path):
    """The CPU sees banks 8-31 of a 128 KiB card as banks 0-7, which XBANK refuses."""
    machine = Machine(cli, rom, map_path, banks=8)
    try:
        # Fill banks 0-7, then read $8000 through every other bank register.
        machine.go(bytes((0xA2, 0, 0x9D, 0x80, 0xC0, 0x8A, 0x49, 0x5A, 0x8D, 0x00, 0x80,
                          0xE8, 0xE0, 8, 0xD0, 0xF2,
                          0xA2, 8, 0x9D, 0x80, 0xC0, 0xAD, 0x00, 0x80, 0x9D, 0x00, 0x32,
                          0xE8, 0xE0, 32, 0xD0, 0xF2,
                          0x8D, 0x80, 0xC0, 0x60)))
        seen = machine.studio.command("read 3208 24")["bytes"]
        assert seen == [(bank % 8) ^ 0x5A for bank in range(8, 32)], seen
        assert b"?EXRAM" in machine.studio.send("XBANK 8\r")
        assert b"EXRAM OK" in machine.studio.send("XBANK 7\r")
    finally:
        machine.studio.close()


def test_failed_probe(cli, rom, map_path):
    """A probe that finds nothing (count 0) refuses every call, keeping the table."""
    machine = Machine(cli, rom, map_path, banks=8)
    try:
        assert machine.alloc(APP) == 7
        owned = machine.table()
        machine.force_count(0)
        assert machine.alloc(APP) is None
        assert not machine.claim(0, APP) and not machine.free(7, APP)
        assert machine.count() == 0 and machine.table() == owned
        machine.studio.send("XINFO\r")
        assert machine.count() == 7 and machine.count(APP) == 1
    finally:
        machine.studio.close()


def test_no_card(cli, rom, map_path):
    machine = Machine(cli, rom, map_path, exram=False)
    try:
        assert machine.call(EXRAM_INFO)[:2] == (0, 0)
        assert machine.alloc(APP) is None
        assert not machine.claim(0, APP) and not machine.free(0, APP)
        assert machine.count() == 0 and machine.count(APP) == 0
        assert machine.table() == [0] * 32
    finally:
        machine.studio.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    args = parser.parse_args()
    for banks in (32, 8):
        test_cards(args.cli, args.rom, args.map, banks)
    test_mirroring(args.cli, args.rom, args.map)
    test_failed_probe(args.cli, args.rom, args.map)
    test_no_card(args.cli, args.rom, args.map)
    print("EXRAM bank ownership checks passed (32, 8, 0 banks).")
