"""Public kernel API of the Project65 V12 ROM, called directly on an emulated board.

    python Firmware/tests/test_v12_kernel.py --rom output/firmware/APPARTUS_OS.bin
"""

import argparse
from pathlib import Path
import random
import sys
import unittest

from py65.devices.mpu65c02 import MPU

ROM = None


class Board:
    """RAM, EXRAM, ROM and an always-ready ACIA; no storage, no interrupts."""

    def __init__(self, banks):
        self.ram = bytearray(0x8000)
        self.exram = [bytearray(b"\x5a" * 0x4000) for _ in range(banks)]
        self.io = bytearray(b"\xff" * 0x100)
        self.bank = 0
        self.tx = bytearray()

    def __len__(self):
        return 0x10000

    def __getitem__(self, address):
        if isinstance(address, slice):
            return [self[a] for a in range(*address.indices(0x10000))]
        if address < 0x8000:
            return self.ram[address]
        if address < 0xC000:
            return self.exram[self.bank][address - 0x8000]
        if address < 0xC002:
            return 0x10 if address == 0xC001 else 0  # ACIA: nothing received
        if address < 0xC100:
            return self.io[address - 0xC000]
        return ROM[address - 0xC000]

    def __setitem__(self, address, value):
        if address < 0x8000:
            self.ram[address] = value
        elif address < 0xC000:
            self.exram[self.bank][address - 0x8000] = value
        elif address == 0xC000:
            self.tx.append(value)
        elif 0xC080 <= address < 0xC090:
            self.bank = address & 7
        elif address < 0xC100 and address != 0xC0FF:
            self.io[address - 0xC000] = value

RD_INIT, RD_FIND, RD_SAVE, RD_DEL, RD_CPY = 0xFF39, 0xFF3F, 0xFF42, 0xFF45, 0xFF4E
FOPEN, FCLOSE, FGETC = 0xFF54, 0xFF57, 0xFF5A
SELECT, MIRROR, READ, WRITE, INFO = 0xFF78, 0xFF7B, 0xFF81, 0xFF84, 0xFF87
ALLOC, FREE, CLAIM, COUNT, COPY = 0xFF8A, 0xFF8D, 0xFF90, 0xFF93, 0xFF96

OSPTR, RDIDX, RDTMP, SRC, DST, SIZE = 0x42, 0x46, 0x47, 0x49, 0x4B, 0x4D
P65, APP, KERNEL = 0x02, 0x10, 0x01
SENTINEL = 0x0200


class Machine:
    def __init__(self, banks=8):
        self.board = Board(banks)
        self.cpu = MPU(memory=self.board)
        self.cpu.pc = ROM[0x3FFC] | ROM[0x3FFD] << 8
        for _ in range(5000):
            for _ in range(2000):
                self.cpu.step()
            if self.board.tx.endswith(b"\r\n> "):
                return
        raise AssertionError(f"no monitor prompt: {bytes(self.board.tx)!r}")

    def call(self, address, a=0, x=0, y=0):
        """JSR address; returns (carry, A, X, Y)."""
        cpu = self.cpu
        cpu.a, cpu.x, cpu.y, cpu.sp = a, x, y, 0xEF
        back = SENTINEL - 1
        self.board[0x1F0], self.board[0x1F1] = back & 255, back >> 8
        cpu.sp = 0xEF
        cpu.pc = address
        for _ in range(3_000_000):
            if cpu.pc == SENTINEL:
                return cpu.p & 1, cpu.a, cpu.x, cpu.y
            cpu.step()
        raise AssertionError(f"${address:04X} did not return, PC=${cpu.pc:04X}")

    def word(self, zp, value):
        self.board[zp], self.board[zp + 1] = value & 255, value >> 8

    def write(self, address, data):
        for offset, value in enumerate(data):
            self.board[address + offset] = value

    def read(self, address, size):
        return bytes(self.board.ram[address:address + size])


class KernelApiTest(unittest.TestCase):
    def test_ram_copy_handles_overlap(self):
        machine = Machine()
        data = random.Random(65).randbytes(1024)
        for size in (0, 1, 255, 256, 257, 600):
            for source, target in ((0x3000, 0x3100), (0x3000, 0x3001), (0x3101, 0x3100),
                                   (0x3180, 0x3000)):
                if target - 0x3000 + size > len(data):
                    continue
                machine.write(0x3000, data)
                expected = bytearray(data)
                expected[target - 0x3000:target - 0x3000 + size] = \
                    data[source - 0x3000:source - 0x3000 + size]
                machine.word(SRC, source)
                machine.word(DST, target)
                machine.word(SIZE, size)
                machine.call(RD_CPY)
                self.assertEqual(machine.read(0x3000, 1024), bytes(expected),
                                 (size, source, target))

    def test_bank_ownership(self):
        machine = Machine()
        carry, banks, _, _ = machine.call(INFO)
        self.assertEqual((carry, banks), (1, 8))
        count = lambda owner=0: machine.call(COUNT, owner)[1]
        free = count()
        self.assertEqual(free, 8)

        self.assertEqual(machine.call(ALLOC, APP)[:2], (0, 7))  # highest bank first
        self.assertEqual(machine.call(CLAIM, P65, 0)[0], 0)
        self.assertEqual(machine.call(CLAIM, APP, 0)[0], 1)     # somebody else's
        self.assertEqual(machine.call(CLAIM, APP, 8)[0], 1)     # no such bank
        self.assertEqual(machine.call(FREE, APP, 0)[0], 1)      # wrong owner
        self.assertEqual(machine.call(FREE, APP, 1)[0], 1)      # not allocated
        for owner in (0x00, 0x05, 0x0F):
            self.assertEqual(machine.call(ALLOC, owner)[0], 1, owner)
        self.assertEqual((count(), count(APP), count(P65)), (6, 1, 1))
        self.assertEqual(machine.call(FREE, APP, 7)[0], 0)
        self.assertEqual(machine.call(FREE, APP, 7)[0], 1)      # double free
        self.assertEqual(machine.call(FREE, P65, 0)[0], 0)
        self.assertEqual(count(), 8)

    def test_exram_access_and_bank_copy(self):
        machine = Machine()
        data = random.Random(12).randbytes(0x4000)
        machine.board.exram[0][:] = data
        for bank in (0, 1):
            self.assertEqual(machine.call(CLAIM, APP, bank)[0], 0)
        machine.call(SELECT, 5)

        machine.word(OSPTR, 0x8123)
        machine.call(WRITE, 0xA5, 3)
        self.assertEqual(machine.board.exram[3][0x123], 0xA5)
        self.assertEqual(machine.call(READ, 0, 3)[1], 0xA5)

        def copy(src, src_offset, dst, dst_offset, size):
            machine.word(SRC, src_offset)
            machine.word(DST, dst_offset)
            machine.word(SIZE, size)
            return machine.call(COPY, APP, src, dst)[:2]

        model = [bytearray(bank) for bank in machine.board.exram]
        for src, src_offset, dst, dst_offset, size in (
                (0, 3, 1, 5, 257), (1, 5, 1, 6, 600), (1, 6, 1, 5, 600),
                (0, 0, 1, 0, 0x4000)):
            self.assertEqual(copy(src, src_offset, dst, dst_offset, size), (0, 0))
            block = model[src][src_offset:src_offset + size]
            model[dst][dst_offset:dst_offset + size] = block
            self.assertEqual(machine.board.exram, model, (src, dst, size))
        for args in ((0, 0, 2, 0, 1), (0, 0, 8, 0, 1), (0, 0x3FFF, 1, 0, 2)):
            self.assertEqual(copy(*args)[0], 1, args)
        self.assertEqual(machine.board.exram, model)
        self.assertEqual(machine.call(MIRROR)[1], 5)
        self.assertEqual(machine.board.bank, 5)

    def test_ramdisk_save_read_replace_delete(self):
        machine = Machine()
        machine.call(RD_INIT)

        def name(text):
            machine.write(0x2F00, text.encode() + b"\0")
            machine.word(OSPTR, 0x2F00)

        def save(text, data):
            machine.write(0x3000, data)
            name(text)
            machine.word(SRC, 0x3000)
            machine.word(SIZE, len(data))
            machine.word(0x40, 0x3000)
            machine.board[RDTMP] = 0
            return machine.call(RD_SAVE)[0]

        def load(text, size):
            name(text)
            carry, fd, _, _ = machine.call(FOPEN, 0x00, 0x2F)
            self.assertEqual(carry, 0, text)
            data = bytearray()
            while True:
                carry, value, _, _ = machine.call(FGETC, 0, fd)
                if carry:
                    break
                data.append(value)
                self.assertLessEqual(len(data), size)
            machine.call(FCLOSE, 0, fd)
            return bytes(data)

        first, second = random.Random(1).randbytes(600), random.Random(2).randbytes(1500)
        self.assertEqual((save("FIRST", first), save("SECOND", second)), (0, 0))
        first = random.Random(3).randbytes(900)
        self.assertEqual(save("FIRST", first), 0)
        self.assertEqual(load("FIRST", 900), first)
        self.assertEqual(load("SECOND", 1500), second)
        name("SECOND")
        self.assertEqual(machine.call(RD_FIND)[0], 0)
        self.assertEqual(machine.call(RD_DEL)[0], 0)
        name("SECOND")
        self.assertEqual(machine.call(RD_FIND)[0], 1)
        self.assertEqual(load("FIRST", 900), first)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--rom", required=True, type=Path)
    args, rest = parser.parse_known_args()
    ROM = args.rom.read_bytes()
    unittest.main(argv=[sys.argv[0], *rest])
