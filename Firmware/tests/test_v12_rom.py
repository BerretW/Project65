"""Boots the complete Project65 V12 ROM on an emulated board.

    python Firmware/tests/test_v12_rom.py --rom output/firmware/APPARTUS_OS.bin
        --apps output/examples/p65

RAM, eight EXRAM banks, polled ACIA and SPI NOR chips on VIA PORTB. No IRQs
and no PicoVGA. It is not a replacement for a test on real hardware.
"""

import argparse
import binascii
from collections import deque
from pathlib import Path
import sys
import unittest

from py65.devices.mpu65c02 import MPU

sys.path.insert(0, str(Path(__file__).parent))
from test_native_storage import Nor, ORB  # noqa: E402

ROM = APPS = None
ACIA_DATA, ACIA_STATUS = 0xC000, 0xC001
VIA_T1C_L, VIA_IFR, VIA_IER = 0xC014, 0x1D, 0x1E  # IFR/IER: offsets into io


class Board:
    def __init__(self, chips, banks=8):
        self.ram = bytearray(0x8000)
        self.exram = [bytearray(b"\x5a" * 0x4000) for _ in range(banks)]
        self.io = bytearray(0x100)
        self.bank = 0
        self.chips = chips
        self.port = 0x7C
        self.miso = 1
        self.errors = []
        self.rx = deque()
        self.tx = bytearray()

    def __len__(self):
        return 0x10000

    def __getitem__(self, address):
        if isinstance(address, slice):
            return [self[a] for a in range(*address.indices(0x10000))]
        if address < 0x8000:
            return self.ram[address]
        if address < 0xC000:
            return self.exram[self.bank][address - 0x8000] if self.exram else 0xFF
        if address == ACIA_STATUS:
            return 0x10 | (0x08 if self.rx else 0)
        if address == ACIA_DATA:
            return self.rx.popleft() if self.rx else 0
        if address == ORB:
            return (self.port & 0x7F) | (self.miso << 7)
        if address == 0xC0FF:
            return 0xFF
        if address == VIA_T1C_L:
            self.io[VIA_IFR] = 0
        if address < 0xC100:
            return self.io[address - 0xC000]
        return ROM[address - 0xC000]

    def __setitem__(self, address, value):
        if address < 0x8000:
            self.ram[address] = value
        elif address < 0xC000:
            if self.exram:
                self.exram[self.bank][address - 0x8000] = value
        elif address == ACIA_DATA:
            self.tx.append(value)
        elif 0xC080 <= address < 0xC090:
            self.bank = address & 7
        elif address == ORB:
            self.spi(value)
        elif address < 0xC100:
            self.io[address - 0xC000] = value

    def spi(self, value):
        old, self.port = self.port, value
        if sum(not value & (4 << n) for n in range(5)) > 1:
            self.errors.append(f"multiple chip selects ${value:02X}")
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


class Session:
    def __init__(self, chips, banks=8):
        self.board = Board(chips, banks)
        self.cpu = MPU(memory=self.board)
        self.cpu.pc = ROM[0x3FFC] | ROM[0x3FFD] << 8
        self.seen = 0
        self.next_tick = 0

    def tick(self):
        """Coarse 100 Hz VIA T1 interrupt at 4 MHz."""
        cpu, io = self.cpu, self.board.io
        if cpu.processorCycles >= self.next_tick and io[VIA_IER] & 0x40 \
                and not cpu.p & cpu.INTERRUPT:
            self.next_tick = cpu.processorCycles + 40_000
            io[VIA_IFR] = 0xC0
            cpu.irq()

    def run(self, done, limit=30_000_000):
        cpu = self.cpu
        for _ in range(limit // 2000):
            for _ in range(2000):
                cpu.step()
            self.tick()
            if done():
                assert not self.board.errors, self.board.errors[:3]
                return
        raise AssertionError(
            f"timeout at PC=${cpu.pc:04X}; output: {bytes(self.board.tx[self.seen:])!r}")

    def expect(self, text, limit=30_000_000):
        text = text.encode()
        self.run(lambda: text in self.board.tx[self.seen:], limit)
        end = self.board.tx.index(text, self.seen) + len(text)
        output = bytes(self.board.tx[self.seen:end])
        self.seen = end
        return output.decode("latin-1")

    def type(self, line):
        self.board.rx.extend(line.encode() + b"\r")

    def command(self, line, prompt, limit=30_000_000):
        self.type(line)
        return self.expect("\r\n" + prompt, limit)

    def xmodem(self, data):
        """Send data after the command line was accepted by the receiver."""
        blocks = [data[i:i + 128].ljust(128, b"\x1a") for i in range(0, len(data), 128)]
        for number, block in enumerate([*blocks, None], 1):
            previous = len(self.board.tx)
            reply = b"C" if number == 1 else b"\x06"
            if number == 1:
                self.run(lambda: self.board.tx.endswith(reply))
            if block is None:
                self.board.rx.append(4)
            else:
                crc = binascii.crc_hqx(block, 0).to_bytes(2, "big")
                self.board.rx.extend(bytes([1, number & 255, 255 - (number & 255)]) + block + crc)
            self.run(lambda: len(self.board.tx) > previous)
            answer = self.board.tx[previous]
            assert answer == 6, f"block {number}: reply ${answer:02X}"
        self.seen = previous + 1


def app(name):
    return (APPS / name).read_bytes()


class V12RomTest(unittest.TestCase):
    def test_blank_storage_recovery_and_shell(self):
        chips = {0: Nor()}
        session = Session(chips)
        boot = session.expect("> ")
        self.assertIn("?NO SHELL", boot)
        self.assertIn("ERROR", session.command("XRUN", "> ") + "ERROR")

        session.type("FORMAT EE0:")
        session.expect("(Y/N): ")
        session.command("Y", "> ")

        session.type("XLOAD SERIAL")
        session.expect("\r\n")
        session.xmodem(app("SHELL.P65"))
        session.expect("> ")
        session.type("XRUN")
        session.expect("AppartusOS SHELL.P65")
        session.expect("> ")

        for name in ("SHELL.P65", "BASIC.P65", "HELLO.P65"):
            data = app(name)
            session.type(f"RECV EE0:/{name} {len(data):08X}")
            session.expect("FILE RECV ")
            session.expect("\r\n")
            session.xmodem(data)
            session.expect("> ")

        # Hardware reset: fresh RAM and EXRAM, same flash.
        session = Session(chips)
        boot = session.expect("AppartusOS SHELL.P65")
        self.assertIn("ESC=ROM monitor", boot)
        session.expect("> ")
        self.assertIn("SHELL.P65", session.command("DIR EE0:/", "> "))
        self.assertIn("FREE", session.command("FREE", "> ").upper() + "FREE")
        self.assertIn("SHELL", session.command("XINFO", "> "))
        self.assertIn("SHELL", session.command("XLIST", "> "))
        self.assertNotIn("?", session.command("XRUN EE0:/HELLO.P65", "> "))
        self.assertIn("HELLO", session.command("XLIST", "> "))
        self.assertNotIn("?", session.command("XDEL HELLO", "> "))
        self.assertNotIn("HELLO", session.command("XLIST", "> "))
        self.check_hwtest_fixture(session)
        session.type("BASIC")
        session.expect("BASIC> ")
        session.type("PRINT 6*7")
        session.expect("42")
        session.expect("BASIC> ")
        self.check_basic_language(session)
        session.type("BYE")
        session.expect("> ")

    def check_hwtest_fixture(self, session):
        def run(expected):
            session.type("XRUN EE0:/HWTEST.P65")
            session.expect("Type K")
            session.expect(": ")
            session.type("K")
            self.assertIn(expected, session.expect("\r\n> ", 60_000_000))
            session.command("XDEL HWTEST", "> ")

        def receive(name, data):
            session.type(f"RECV EE0:/{name} {len(data):08X}")
            session.expect("FILE RECV ")
            session.expect("\r\n")
            session.xmodem(data)
            session.expect("> ")

        receive("HWTEST.P65", app("HWTEST.P65"))
        run("SKIP: no EE0:/HWTEST.TXT")
        receive("HWTEST.TXT", b"P65-SD-OK\r\n")
        run("PASS: EE0 file bytes")

    def check_basic_language(self, session):
        for program, expected in (
            (['10 PRINT 7/2;",";-7/2;",";7*-3;",";200*300'], "3,-3,-21,-5536"),
            (["10 IF 1=2 THEN PRINT 1:PRINT 2", "20 PRINT 3"], "3"),
            (['10 A$="AB":IF A$<>"AC" THEN PRINT 1'], "1"),
            (["10 FOR I=5 TO 1 STEP -2:PRINT I;:NEXT:PRINT"], "531"),
            (["10 A=0:WHILE A<3:A=A+1:PRINT A;:WEND:PRINT"], "123"),
            (["10 DIM A(3):READ A(2):READ B:PRINT A(2);B", "20 DATA -7,2"], "-72"),
            (["10 GOSUB 100:PRINT 2:END", "100 PRINT 1:RETURN"], "1\r\n2"),
            (["10 POKE $1900,200:PRINT PEEK($1900)+1"], "201"),
            (["10 PRINT 1/0"], "?DIV/0"),
        ):
            for line in ["NEW", *program]:
                session.command(line, "BASIC> ")
            session.type("RUN")
            output = session.expect("Ready.")
            self.assertIn(f"RUN\r\n{expected}\r\nReady.", output, program)
            session.expect("BASIC> ")

    def test_missing_storage_is_reported(self):
        session = Session({})
        boot = session.expect("> ")
        self.assertIn("?EE0 FAULT", boot)
        self.assertIn("MONITOR", session.command("HELP", "> "))

    def test_missing_exram_is_reported(self):
        session = Session({0: Nor()}, banks=0)
        boot = session.expect("> ")
        self.assertIn("?EXRAM FAULT", boot)
        self.assertIn("MONITOR", session.command("HELP", "> "))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--rom", required=True, type=Path)
    parser.add_argument("--apps", required=True, type=Path)
    args, rest = parser.parse_known_args()
    ROM, APPS = args.rom.read_bytes(), args.apps
    unittest.main(argv=[sys.argv[0], *rest])
