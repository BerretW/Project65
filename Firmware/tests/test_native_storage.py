"""Emulated test of the native SPI NOR storage (VIA PORTB bit-bang + P65F1).

    python Firmware/tests/test_native_storage.py

Needs ca65/ld65 on PATH and py65. It proves the 6502 code against a model of a
SPI NOR chip; it is not a replacement for a test on real hardware.
"""

from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from py65.devices.mpu65c02 import MPU

SRC = Path(__file__).resolve().parents[1] / "src"
OBJECTS = ("appartus_flash", "appartus_flash_legacy", "appartus_flash_vfs")

ORB, DDRB, ACR = 0xC010, 0xC012, 0xC01B
REQ, BUF, PATH, PATH2, ENTRY = 0x6000, 0x6100, 0x6800, 0x6880, 0x6900
SENTINEL = 0xFF00

OPEN, CLOSE, READ, WRITE, SEEK, OPENDIR, READDIR, STAT, DELETE, RENAME = range(10)
ABORT = 12
R, W, CREATE, TRUNC = 1, 2, 4, 8
E_INVALID, E_VOLUME, E_MEDIA, E_BUSY, E_NOTFOUND, E_EXISTS = 1, 2, 3, 4, 5, 6
E_FULL, E_BADF, E_CORRUPT = 8, 11, 12


class Nor:
    """SPI mode 0 NOR flash with the common 03/02/20/05/06/9F command set."""

    def __init__(self, jedec=(0xEF, 0x40, 0x17)):
        self.jedec = jedec
        self.size = 1 << jedec[2]
        self.sectors = {}
        self.wel = False
        self.protect = 0
        self.budget = None          # erase/program operations before power loss
        self.command = []
        self.out = 0xFF
        self.bits = self.shift = 0
        self.programs = self.erases = 0

    def byte(self, address):
        sector = self.sectors.get(address >> 12)
        return 0xFF if sector is None else sector[address & 0xFFF]

    def poke(self, address, value):
        self.sectors.setdefault(address >> 12, bytearray(b"\xff" * 4096))[address & 0xFFF] = value

    def select(self):
        self.command = []
        self.bits = self.shift = 0
        self.out = 0xFF

    def powered(self):
        if self.budget is None:
            return True
        if self.budget <= 0:
            return False
        self.budget -= 1
        return True

    def address(self):
        return int.from_bytes(bytes(self.command[1:4]), "big") % self.size

    def deselect(self):
        if not self.command:
            return
        code = self.command[0]
        if code == 0x06:
            self.wel = True
        elif code == 0x02 and self.wel and len(self.command) > 4:
            self.wel = False
            if self.powered():
                self.programs += 1
                start = self.address()
                for i, value in enumerate(self.command[4:]):
                    address = (start & ~0xFF) | ((start + i) & 0xFF)
                    self.poke(address, self.byte(address) & value)
        elif code == 0x20 and self.wel and len(self.command) == 4:
            self.wel = False
            if self.powered():
                self.erases += 1
                self.sectors.pop(self.address() >> 12, None)
        self.command = []

    def received(self, value):
        self.command.append(value)
        code = self.command[0]
        self.out = 0xFF
        if code == 0x9F and len(self.command) <= 3:
            self.out = self.jedec[len(self.command) - 1]
        elif code == 0x05:
            self.out = (2 if self.wel else 0) | self.protect
        elif code == 0x03 and len(self.command) >= 4:
            self.out = self.byte((self.address() + len(self.command) - 4) % self.size)

    def clock(self, mosi):
        miso = (self.out >> (7 - self.bits)) & 1
        self.shift = ((self.shift << 1) | mosi) & 0xFF
        self.bits += 1
        if self.bits == 8:
            self.bits = 0
            self.received(self.shift)
        return miso


class Bus:
    """64 KiB RAM plus the VIA PORTB registers used by the SPI transport."""

    def __init__(self, chips):
        self.ram = bytearray(65536)
        self.chips = chips
        self.port = 0x7C
        self.miso = 1
        self.errors = []

    def __len__(self):
        return 65536

    def exchange(self, cpu):
        """Replace one call of the transfer routine: A out, A in, Y clobbered."""
        value = 0xFF
        for n, chip in self.chips.items():
            if not self.port & (4 << n):
                out = cpu.a
                value = 0
                for bit in range(7, -1, -1):
                    value = value << 1 | chip.clock(out >> bit & 1)
        cpu.a, cpu.y = value, 0
        cpu.p = cpu.p & ~0x02 | (0 if value else 0x02)
        cpu.p = cpu.p & ~0x80 | (value & 0x80)
        low = self.ram[0x100 + ((cpu.sp + 1) & 0xFF)]
        high = self.ram[0x100 + ((cpu.sp + 2) & 0xFF)]
        cpu.sp = (cpu.sp + 2) & 0xFF
        cpu.pc = ((high << 8 | low) + 1) & 0xFFFF

    def __getitem__(self, address):
        if isinstance(address, slice):
            return self.ram[address]
        if address == ORB:
            return (self.port & 0x7F) | (self.miso << 7)
        return self.ram[address]

    def __setitem__(self, address, value):
        if isinstance(address, slice):
            self.ram[address] = value
            return
        self.ram[address] = value
        if address != ORB:
            return
        old, self.port = self.port, value
        active = [n for n in range(5) if not value & (4 << n)]
        if len(active) > 1:
            self.errors.append(f"multiple chip selects {active}")
        for n in range(5):
            was, now = not old & (4 << n), not value & (4 << n)
            chip = self.chips.get(n)
            if chip is None:
                if now:
                    self.miso = 1
                continue
            if now and not was:
                chip.select()
            elif was and not now:
                chip.deselect()
                self.miso = 1
            elif now and value & 2 and not old & 2:
                self.miso = chip.clock(value & 1)


class Machine:
    binary = None
    symbols = None

    @classmethod
    def build(cls):
        work = Path(tempfile.mkdtemp(prefix="p65spi"))
        config = work / "harness.cfg"
        config.write_text(
            "MEMORY { ZP: start=$00, size=$100; RAM: start=$0200, size=$5C00;"
            " ROM: start=$C100, size=$3E00, fill=yes; }\n"
            "SEGMENTS { ZEROPAGE: load=ZP, type=zp; BSS: load=RAM, type=bss;"
            " CODE: load=ROM, type=ro; RODATA: load=ROM, type=ro; }\n")
        objects = []
        for name, source in [(n, SRC / "os" / f"{n}.asm") for n in OBJECTS] + [
                ("harness", Path(__file__).with_name("native_storage_harness.asm"))]:
            obj = work / f"{name}.o"
            subprocess.run(["ca65", "-g", "--cpu", "65c02", "-I", str(SRC), "-I", str(SRC / "os"),
                            str(source), "-o", str(obj)], check=True, cwd=SRC)
            objects.append(str(obj))
        subprocess.run(["ld65", "-C", str(config), "-o", str(work / "t.bin"),
                        "-Ln", str(work / "t.lbl"), *objects], check=True)
        cls.binary = (work / "t.bin").read_bytes()
        cls.symbols = {}
        for line in (work / "t.lbl").read_text().splitlines():
            _, address, name = line.split()
            cls.symbols[name.lstrip(".")] = int(address, 16)

    def __init__(self, chips=None, bitbang=False):
        self.bitbang = bitbang
        self.chips = {0: Nor()} if chips is None else chips
        self.bus = Bus(self.chips)
        self.bus.ram[0xC100:0xC100 + len(self.binary)] = self.binary
        self.cpu = MPU(memory=self.bus)
        # What _flash_vfs_reset establishes without a SYSTEM.CFG: EE0 only.
        self.bus.ram[self.symbols["fv_enabled"]] = 1

    def call(self, name, a=0, x=0, y=0):
        cpu = self.cpu
        cpu.a, cpu.x, cpu.y, cpu.sp = a, x, y, 0xF0
        self.bus.ram[0x1F1:0x1F3] = (SENTINEL - 1).to_bytes(2, "little")
        cpu.pc = self.symbols[name]
        # The byte shifter dominates the run time; model it directly unless a
        # test wants the real bit-banged signals.
        shortcut = None if self.bitbang else self.symbols["transfer"]
        for _ in range(60_000_000):
            if cpu.pc == SENTINEL:
                break
            if cpu.pc == shortcut:
                self.bus.exchange(cpu)
                continue
            cpu.step()
        else:
            raise AssertionError(f"{name} did not return, PC=${cpu.pc:04X}")
        assert not self.bus.errors, self.bus.errors
        assert self.bus.port & 0x7C == 0x7C, "chip select left active"
        return cpu.p & 1, cpu.a

    def string(self, address, text):
        data = text.encode() + b"\0"
        self.bus.ram[address:address + len(data)] = data
        return len(data)

    def request(self, op, fd=0, flags=0, path=None, buffer=BUF, count=0, offset=0):
        ram = self.bus.ram
        if path is not None:
            self.string(PATH, path)
        ram[REQ:REQ + 16] = bytes([fd, flags, PATH & 255, PATH >> 8, buffer & 255, buffer >> 8,
                                   count & 255, count >> 8, 0, 0,
                                   *offset.to_bytes(4, "little"), 0, 0])
        carry, code = self.call("_flash_vfs", a=REQ & 255, x=op, y=REQ >> 8)
        assert carry == (1 if code else 0), (carry, code)
        return code

    def done(self):
        return self.bus.ram[REQ + 8] | self.bus.ram[REQ + 9] << 8

    def fd(self):
        return self.bus.ram[REQ]

    def format(self):
        return self.call("_flash_format")

    def open(self, path, flags=R):
        return self.request(OPEN, flags=flags, path=path)

    def close(self):
        return self.request(CLOSE, fd=self.fd_open)

    def write_file(self, path, data, flags=W | CREATE, chunk=200):
        code = self.open(path, flags)
        if code:
            return code
        fd = self.fd()
        for i in range(0, len(data), chunk):
            part = data[i:i + chunk]
            self.bus.ram[BUF:BUF + len(part)] = part
            code = self.request(WRITE, fd=fd, count=len(part))
            if code:
                self.request(ABORT, fd=fd)
                return code
            assert self.done() == len(part)
        return self.request(CLOSE, fd=fd)

    def read_file(self, path, chunk=300):
        code = self.open(path)
        if code:
            raise AssertionError(f"open {path}: {code}")
        fd, result = self.fd(), bytearray()
        while True:
            assert self.request(READ, fd=fd, count=chunk) == 0
            if not self.done():
                break
            result += self.bus.ram[BUF:BUF + self.done()]
        assert self.request(CLOSE, fd=fd) == 0
        return bytes(result)

    def listing(self, path="EE0:/"):
        code = self.request(OPENDIR, path=path)
        if code:
            raise AssertionError(f"opendir {path}: {code}")
        fd, names = self.fd(), {}
        while True:
            assert self.request(READDIR, fd=fd, buffer=ENTRY, count=102) == 0
            if not self.done():
                break
            entry = self.bus.ram[ENTRY:ENTRY + 102]
            names[entry[6:6 + entry[1]].decode()] = int.from_bytes(entry[2:6], "little")
        assert self.request(ABORT, fd=fd) == 0
        return names

    def rename(self, source, target):
        self.string(PATH2, target)
        return self.request(RENAME, path=source, buffer=PATH2, count=len(target) + 1)


def pattern(length, seed=0):
    return bytes((i * 7 + (i >> 8) + seed) & 255 for i in range(length))


class NativeStorageTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Machine.build()

    def formatted(self, chips=None):
        machine = Machine(chips)
        self.assertEqual(machine.format(), (0, 0))
        return machine

    def test_bit_banged_transport(self):
        machine = Machine(bitbang=True)
        self.assertEqual(machine.open("EE0:/A"), E_CORRUPT)
        self.assertEqual(machine.bus.ram[0xC012], 0x7F)

    def test_blank_media_is_not_formatted_automatically(self):
        machine = Machine()
        self.assertEqual(machine.open("EE0:/A.TXT"), E_CORRUPT)
        self.assertEqual(machine.chips[0].erases + machine.chips[0].programs, 0)

    def test_missing_and_unsupported_devices(self):
        self.assertEqual(Machine({}).open("EE0:/A"), E_MEDIA)
        self.assertEqual(Machine({}).format()[0], 1)
        chip = Nor((0xEF, 0x40, 0x17))
        chip.jedec = (0xEF, 0x40, 0x30)
        self.assertEqual(Machine({0: chip}).open("EE0:/A"), E_MEDIA)
        self.assertEqual(chip.erases, 0)

    def test_write_protected(self):
        machine = self.formatted()
        machine.chips[0].protect = 0x1C
        self.assertNotEqual(machine.write_file("EE0:/A", b"x"), 0)

    def test_files_across_page_and_sector_boundaries(self):
        machine = self.formatted()
        data = pattern(5137)
        self.assertEqual(machine.write_file("EE0:/big.bin", data), 0)
        self.assertEqual(machine.write_file("EE0:/EMPTY", b""), 0)
        self.assertEqual(machine.read_file("EE0:/BIG.BIN"), data)
        self.assertEqual(machine.read_file("EE0:/EMPTY"), b"")
        self.assertEqual(machine.listing(), {"BIG.BIN": 5137, "EMPTY": 0})
        self.assertEqual(machine.write_file("EE0:/BIG.BIN", data), E_EXISTS)

    def test_seek_and_eof(self):
        machine = self.formatted()
        data = pattern(5000)
        machine.write_file("EE0:/S", data)
        machine.open("EE0:/S")
        fd = machine.fd()
        self.assertEqual(machine.request(SEEK, fd=fd, offset=4090), 0)
        self.assertEqual(machine.request(READ, fd=fd, count=20), 0)
        self.assertEqual(bytes(machine.bus.ram[BUF:BUF + 20]), data[4090:4110])
        self.assertEqual(machine.request(SEEK, fd=fd, offset=5000), 0)
        self.assertEqual(machine.request(READ, fd=fd, count=20), 0)
        self.assertEqual(machine.done(), 0)
        self.assertEqual(machine.request(SEEK, fd=fd, offset=5001), E_INVALID)
        self.assertEqual(machine.request(CLOSE, fd=fd), 0)
        self.assertEqual(machine.request(READ, fd=fd, count=1), E_BADF)

    def test_replace_abort_rename_delete_stat(self):
        machine = self.formatted()
        machine.write_file("EE0:/F.TXT", pattern(900))
        self.assertEqual(machine.open("EE0:/F.TXT", W | CREATE | TRUNC), 0)
        fd = machine.fd()
        self.assertEqual(machine.open("EE0:/F.TXT"), E_BUSY)
        machine.bus.ram[BUF:BUF + 300] = pattern(300, 9)
        self.assertEqual(machine.request(WRITE, fd=fd, count=300), 0)
        self.assertEqual(machine.request(ABORT, fd=fd), 0)
        self.assertEqual(machine.read_file("EE0:/F.TXT"), pattern(900))
        for size in (100, 6000):
            self.assertEqual(
                machine.write_file("EE0:/F.TXT", pattern(size, 3), W | CREATE | TRUNC), 0)
            self.assertEqual(machine.read_file("EE0:/F.TXT"), pattern(size, 3))
        self.assertEqual(machine.rename("EE0:/F.TXT", "EE0:/G.TXT"), 0)
        self.assertEqual(machine.open("EE0:/F.TXT"), E_NOTFOUND)
        self.assertEqual(machine.request(STAT, path="EE0:/G.TXT", buffer=ENTRY, count=102), 0)
        self.assertEqual(int.from_bytes(machine.bus.ram[ENTRY + 2:ENTRY + 6], "little"), 6000)
        self.assertEqual(machine.request(STAT, path="EE0:/", buffer=ENTRY, count=102), 0)
        self.assertEqual(machine.bus.ram[ENTRY], 1)
        self.assertEqual(machine.request(DELETE, path="EE0:/G.TXT"), 0)
        self.assertEqual(machine.listing(), {})
        self.assertEqual(machine.request(DELETE, path="EE0:/G.TXT"), E_NOTFOUND)

    def test_all_64_entries(self):
        machine = self.formatted()
        for i in range(64):
            self.assertEqual(machine.write_file(f"EE0:/F{i}", bytes([i])), 0)
        self.assertEqual(machine.write_file("EE0:/ONEMORE", b"x"), E_FULL)
        self.assertEqual(len(machine.listing()), 64)
        self.assertEqual(machine.read_file("EE0:/F63"), bytes([63]))

    def test_other_devices_need_system_cfg(self):
        machine = self.formatted({0: Nor(), 2: Nor((0xC8, 0x40, 0x15))})
        machine.call("_flash_vfs_reset")
        self.assertEqual(machine.open("EE2:/A"), E_VOLUME)
        cfg = b"# chips\r\ncs2=storage\r\nCS1=ACIA\r\n"
        self.assertEqual(machine.write_file("EE0:/SYSTEM.CFG", cfg), 0)
        machine.call("_flash_vfs_reset")
        self.assertEqual(machine.bus.ram[machine.symbols["fv_enabled"]], 5)
        self.assertEqual(machine.open("EE1:/A"), E_VOLUME)
        self.assertEqual(machine.open("EE2:/A"), E_CORRUPT)
        machine.bus.ram[machine.symbols["storage_unit"]] = 2
        self.assertEqual(machine.format(), (0, 0))
        machine.bus.ram[machine.symbols["storage_unit"]] = 0
        self.assertEqual(machine.write_file("EE2:/A", b"second chip"), 0)
        self.assertEqual(machine.read_file("ee2:/a"), b"second chip")
        self.assertEqual(machine.listing("EE2:/"), {"A": 11})
        self.assertEqual(machine.listing(), {"SYSTEM.CFG": len(cfg)})
        self.assertEqual(machine.rename("EE2:/A", "EE0:/A"), E_INVALID)

    def test_capacity_follows_jedec_id(self):
        machine = self.formatted({0: Nor((0xEF, 0x40, 0x11))})      # 128 KiB
        self.assertEqual(machine.write_file("EE0:/A", pattern(30 * 4096)), 0)
        self.assertEqual(machine.write_file("EE0:/B", b"x"), E_FULL)

    def test_corrupt_directory_falls_back_to_older_copy(self):
        machine = self.formatted()
        machine.write_file("EE0:/KEEP", b"old")
        machine.write_file("EE0:/NEW", b"new")
        chip = machine.chips[0]
        generations = [chip.byte(s * 4096 + 5) for s in (0, 1)]
        newest = 4096 * generations.index(max(generations))
        chip.poke(newest + 256, chip.byte(newest + 256) ^ 0x20)
        self.assertEqual(machine.listing(), {"KEEP": 3})
        for sector in (0, 1):
            chip.poke(sector * 4096 + 7, chip.byte(sector * 4096 + 7) ^ 1)
        self.assertEqual(machine.open("EE0:/KEEP"), E_CORRUPT)

    def test_power_loss_keeps_old_or_new_version(self):
        old, new = pattern(600), pattern(5000, 5)
        outcomes = set()
        for budget in range(40):
            machine = self.formatted()
            machine.write_file("EE0:/F", old)
            machine.chips[0].budget = budget
            machine.write_file("EE0:/F", new, W | CREATE | TRUNC)
            after = Machine(machine.chips)
            machine.chips[0].budget = None
            data = after.read_file("EE0:/F")
            self.assertIn(data, (old, new), f"budget {budget}")
            outcomes.add(data == new)
            if data == new:
                break
        self.assertEqual(outcomes, {False, True})

    def test_legacy_loader_abi(self):
        machine = self.formatted()
        data = pattern(700)
        length = machine.string(PATH, "/SHELL.P65") - 1
        machine.bus.ram[0x42:0x44] = PATH.to_bytes(2, "little")
        self.assertEqual(machine.call("_sd_create", x=length)[0], 0)
        machine.bus.ram[BUF:BUF + 700] = data
        for i in range(0, 700, 100):
            machine.bus.ram[0x42:0x44] = (BUF + i).to_bytes(2, "little")
            self.assertEqual(machine.call("_sd_write_block", x=100, y=0)[0], 0)
        self.assertEqual(machine.call("_sd_finish")[0], 0)
        machine.bus.ram[0x42:0x44] = PATH.to_bytes(2, "little")
        self.assertEqual(machine.call("_sd_open", a=34, x=length)[0], 0)
        result = bytearray()
        while True:
            carry, value = machine.call("_sd_getc")
            if carry:
                break
            result.append(value)
        self.assertEqual(bytes(result), data)
        self.assertEqual(machine.call("_sd_close")[0], 0)


if __name__ == "__main__":
    sys.exit(unittest.main(verbosity=1))
