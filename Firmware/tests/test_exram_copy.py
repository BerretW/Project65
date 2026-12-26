"""EXRAM block copy (OS_BANK_COPY) with 32, 8 and 0 banks, plus a cycle benchmark.

All 512 KiB are filled with random bytes. A Python model repeats every copy and
all 32 banks are compared byte for byte after each call. Without --cli128 the
8-bank limits are checked by overriding the kernel's detected count in RAM.
"""

import argparse
from pathlib import Path
import random
import tempfile

from test_exram_bank import APP, KERNEL, P65, RAMDISK, Machine
from p65_format import BANK_SIZE, build_image

SELECT, MIRROR, BANK_CALL, COPY = 0xFF78, 0xFF7B, 0xFF7E, 0xFF96
OK, BAD_OWNER, BAD_BANK, NOT_OWNED, BAD_RANGE = range(5)
SIZES = (0, 1, 127, 128, 129, 255, 256, 257, BANK_SIZE)
CALLER_BANK, CALLER = 2, 0x8100         # code that calls the copy from the window
# Internal RAM that a copy must not touch: program area and RAMDisk.
RAM_RANGES = ((0x1800, 4096), (0x6000, 4096), (0x7000, 4096))


def arguments(src_offset, dst_offset, length):
    """Code storing the three words in rd_src, rd_dst and rd_size ($49-$4E)."""
    values = b"".join(value.to_bytes(2, "little") for value in (src_offset, dst_offset, length))
    return b"".join(bytes((0xA9, value, 0x85, 0x49 + i)) for i, value in enumerate(values))


def registers(owner, src, dst):
    return bytes((0xA9, owner, 0xA2, src, 0xA0, dst))


class Copier:
    def __init__(self, cli, rom, map_path, directory, exram=True):
        self.machine = Machine(cli, rom, map_path, exram=exram)
        self.studio = self.machine.studio
        self.exram = exram
        self.selected = 0
        if exram:
            self.load(directory)

    def load(self, directory):
        source = random.Random(65)
        banks = [bytearray(source.randbytes(BANK_SIZE)) for _ in range(32)]
        stub = registers(APP, 0, 1) + bytes((0x20, COPY & 255, COPY >> 8, 0x8D, 0x00, 0x32, 0x60))
        banks[CALLER_BANK][CALLER - 0x8000:CALLER - 0x8000 + len(stub)] = stub
        image = build_image(banks, "COPYTEST", 0, 0x8040)
        path = Path(directory) / "fill.p65"
        path.write_bytes(image)
        self.studio.command(f"load-p65 {path}")
        self.model = bytearray(image)
        self.check_memory()

    def dump(self):
        return bytearray().join(
            bytes.fromhex(self.studio.command(f"read-bank {bank} {address:x} 4096")["hex"])
            for bank in range(32) for address in range(0x8000, 0xC000, 4096))

    def check_memory(self):
        actual = self.dump()
        if actual != self.model:
            first = next(i for i, pair in enumerate(zip(actual, self.model)) if pair[0] != pair[1])
            raise AssertionError(f"EXRAM differs first in bank {first // BANK_SIZE} "
                                 f"offset ${first % BANK_SIZE:04X}")

    def ram(self):
        return [self.studio.command(f"read {address:x} {size}")["bytes"]
                for address, size in RAM_RANGES]

    def select(self, bank):
        self.machine.call(SELECT, bank)
        self.selected = bank

    def check_selected(self):
        assert self.studio.command("status")["exram_bank"] == self.selected
        assert self.machine.call(MIRROR)[1] == self.selected

    def call(self, owner, src, src_offset, dst, dst_offset, length):
        """Return (carry, A, rd_src/rd_dst/rd_size after the call)."""
        program = arguments(src_offset, dst_offset, length) + registers(owner, src, dst)
        program += bytes((0x20, COPY & 255, COPY >> 8, 0x08, 0x8D, 0x00, 0x32,
                          0x68, 0x8D, 0x01, 0x32,
                          0xA2, 5, 0xB5, 0x49, 0x9D, 0x02, 0x32, 0xCA, 0x10, 0xF8, 0x60))
        self.machine.go(program, 1500000)
        data = self.studio.command("read 3200 8")["bytes"]
        return data[1] & 1, data[0], bytes(data[2:])

    def copy(self, src, src_offset, dst, dst_offset, length, owner=APP):
        case = (src, src_offset, dst, dst_offset, length, owner)
        carry, code, _ = self.call(owner, src, src_offset, dst, dst_offset, length)
        assert (carry, code) == (0, OK), (case, carry, code)
        start = src * BANK_SIZE + src_offset
        target = dst * BANK_SIZE + dst_offset
        self.model[target:target + length] = self.model[start:start + length]
        self.check_memory()
        assert self.studio.command("status")["exram_bank"] == self.selected, case

    def refuse(self, error, src, src_offset, dst, dst_offset, length, owner=APP):
        case = (src, src_offset, dst, dst_offset, length, owner)
        carry, code, left = self.call(owner, src, src_offset, dst, dst_offset, length)
        assert (carry, code) == (1, error), (case, carry, code)
        expected = b"".join(v.to_bytes(2, "little") for v in (src_offset, dst_offset, length))
        assert left == expected, (case, left)
        if self.exram:
            self.check_memory()
            assert self.studio.command("status")["exram_bank"] == self.selected, case

    def close(self):
        self.studio.close()


def check_copies(copier, banks):
    """Every size in one bank, in both overlap directions and across banks."""
    machine = copier.machine
    last = banks - 1
    for bank in (0, 1, last):
        assert machine.claim(bank, APP)
    assert machine.claim(3, KERNEL)
    table = machine.table()
    ram = copier.ram()

    for index, size in enumerate(SIZES):
        copier.select((0, 1, 5, last)[index % 4])       # source, destination, unrelated
        room = BANK_SIZE - size
        low = min(3, room // 2)
        high = max(room - 5, low)
        copier.copy(0, low, 1, high, size)              # cross bank, unaligned
        copier.copy(1, high, 0, low, size)              # and back down
        copier.copy(last, low, last, high, size)        # one bank
        copier.copy(last, high, last, low, size)
        for shift in {1, max(size // 2, 1), 256}:
            if size and size + shift <= BANK_SIZE:
                copier.copy(1, 0, 1, shift, size)       # overlap, destination higher
                copier.copy(1, shift, 1, 0, size)       # overlap, destination lower
        copier.check_selected()

    # A full bank and one byte less, overlapping by one byte.
    copier.copy(0, 0, 1, 0, BANK_SIZE)
    copier.copy(1, 0, 1, 0, BANK_SIZE)                  # onto itself
    copier.copy(0, 0, 0, 1, BANK_SIZE - 1)
    copier.copy(0, 1, 0, 0, BANK_SIZE - 1)

    # Last byte of the window, and the empty range behind it.
    copier.copy(0, 0x3FFF, 1, 0x3FFF, 1)
    copier.copy(0, 0x4000, 1, 0x4000, 0)
    copier.copy(1, 0x3F80, 0, 0, 128)

    # The source may be free or belong to somebody else.
    copier.copy(3, 100, 0, 200, 300)
    copier.copy(4, 100, 0, 200, 300)

    assert machine.table() == table
    assert copier.ram() == ram
    copier.check_selected()


def check_refusals(copier, banks):
    """Nothing changes; the arguments stay in the zero page."""
    machine = copier.machine
    last = banks - 1            # owned by APP since check_copies
    table = machine.table()
    ram = copier.ram()
    copier.select(5)

    for owner in (0x00, 0x05, 0x0F):
        copier.refuse(BAD_OWNER, 0, 0, 1, 0, 16, owner)
        copier.refuse(BAD_OWNER, 0, 0, 1, 0, 0, owner)
    for bank in {banks, 31 if banks < 31 else 32, 255}:
        copier.refuse(BAD_BANK, bank, 0, 1, 0, 16)
        copier.refuse(BAD_BANK, 0, 0, bank, 0, 16)
        copier.refuse(BAD_BANK, bank, 0, bank, 0, 0)

    # Destination free, or owned by a different owner.
    for size in (0, 16):
        copier.refuse(NOT_OWNED, 0, 0, 4, 0, size)
        copier.refuse(NOT_OWNED, 0, 0, 3, 0, size)
        copier.refuse(NOT_OWNED, 3, 0, 1, 0, size, KERNEL)
        copier.refuse(NOT_OWNED, 3, 0, 3, 16, size, APP)
    for owner in (P65, RAMDISK, 0x11, 0xFF):
        copier.refuse(NOT_OWNED, 0, 0, last, 0, 16, owner)

    bad = ((0x4000, 1), (0x3FFF, 2), (0x2000, 0x2001), (0, 0x4001), (1, 0x4000),
           (0x4001, 0), (0x8000, 0), (0x8000, 16),      # window address instead of offset
           (0xFFFF, 1), (1, 0xFFFF), (0x4000, 0xC000), (0xFFFF, 0xFFFF), (0, 0x8000))
    for offset, length in bad:
        copier.refuse(BAD_RANGE, 0, offset, 1, 0, length)
        copier.refuse(BAD_RANGE, 0, 0, 1, offset, length)
        copier.refuse(BAD_RANGE, 1, offset, 1, 0, length)

    assert machine.table() == table
    assert copier.ram() == ram
    copier.check_selected()


def check_caller_in_window(copier):
    """A program running from EXRAM continues in its own bank after the copy."""
    copier.select(6)
    program = arguments(0x1000, 0x2000, 700) + bytes((
        0xA9, CALLER & 255, 0x85, 0x42, 0xA9, CALLER >> 8, 0x85, 0x43,
        0xA9, CALLER_BANK, 0x20, BANK_CALL & 255, BANK_CALL >> 8, 0x60))
    copier.studio.command("write 3200 ff")
    copier.machine.go(program)
    assert copier.studio.command("read 3200 1")["bytes"] == [OK]
    copier.model[BANK_SIZE + 0x2000:BANK_SIZE + 0x2000 + 700] = copier.model[0x1000:0x1000 + 700]
    copier.check_memory()
    copier.check_selected()


def test_card(cli, rom, map_path, directory, banks, forced=False):
    copier = Copier(cli, rom, map_path, directory)
    machine = copier.machine
    try:
        if forced:
            machine.force_count(banks)
        check_copies(copier, banks)
        check_refusals(copier, banks)
        check_caller_in_window(copier)

        # Ownership ends with OS_BANK_FREE.
        assert machine.free(1, APP)
        copier.refuse(NOT_OWNED, 0, 0, 1, 0, 16)
        assert machine.claim(1, APP)
        copier.copy(0, 0, 1, 0, 16)

        # No detected bank: refused with the table and EXRAM intact.
        owned = machine.table()
        machine.force_count(0)
        for size in (0, 16):
            copier.refuse(BAD_BANK, 0, 0, 1, 0, size)
        assert machine.table() == owned
    finally:
        copier.close()


def test_no_card(cli, rom, map_path, directory):
    copier = Copier(cli, rom, map_path, directory, exram=False)
    try:
        ram = copier.ram()
        for size in (0, 16, BANK_SIZE):
            copier.refuse(BAD_BANK, 0, 0, 0, 0, size)
            copier.refuse(BAD_BANK, 0, 0, 1, 0, size)
        assert copier.ram() == ram
    finally:
        copier.close()


def measure(studio, src, src_offset, dst, dst_offset, length):
    """Cycles from JSR to the instruction behind it, with interrupts disabled."""
    setup = b"\x78" + arguments(src_offset, dst_offset, length) + registers(APP, src, dst)
    program = setup + bytes((0x20, COPY & 255, COPY >> 8, 0xEA, 0xEA))
    studio.command("write 1800 " + program.hex())
    studio.command("set pc 1800")
    start = 0x1800 + len(setup)
    first = studio.command(f"run 100 {start:x}")["registers"]
    assert first["pc"] == start
    last = studio.command(f"run 2000000 {start + 3:x}")["registers"]
    assert last["pc"] == start + 3 and not last["p"] & 1, last
    return last["cycles"] - first["cycles"]


def benchmark(cli, rom, map_path):
    machine = Machine(cli, rom, map_path)
    try:
        assert machine.claim(0, APP) and machine.claim(1, APP)
        print("| Bytes | Same bank, forward | Same bank, backward | Cross bank |")
        print("|---:|---:|---:|---:|")
        for size in (16, 128, 1024, BANK_SIZE):
            # The destination address decides the direction, overlapping or not.
            # A full bank leaves only offset 0 for both ends.
            full = size == BANK_SIZE
            cases = ((0, 0 if full else 0x2000, 0, 0, size),
                     None if full else (0, 0, 0, 0x2000, size),
                     (0, 0, 1, 0, size))
            row = []
            for case in cases:
                if case is None:
                    row.append("-")
                    continue
                cycles = measure(machine.studio, *case)
                row.append(f"{cycles} ({cycles / 4000:.3f} ms)")
            print(f"| {size} | " + " | ".join(row) + " |")
    finally:
        machine.studio.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    parser.add_argument("--cli128", type=Path, help="Studio CLI configured with 8 mirrored EXRAM banks")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temporary:
        test_card(args.cli, args.rom, args.map, temporary, 32)
        test_card(args.cli, args.rom, args.map, temporary, 8, forced=True)
        test_no_card(args.cli, args.rom, args.map, temporary)
        if args.cli128:
            test_card(args.cli128, args.rom, args.map, temporary, 8)
    print(f"EXRAM block copy checks passed (32, 8{'' if args.cli128 else ' forced'}, 0 banks).")
    print("CPU cycles from JSR OS_BANK_COPY to return (time at 4 MHz):")
    benchmark(args.cli, args.rom, args.map)
