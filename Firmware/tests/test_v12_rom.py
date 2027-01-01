"""Boots the complete Project65 V12 ROM in Studio (p65studio-cli).

    python Firmware/tests/test_v12_rom.py --cli output/studio/build/bin/p65studio-cli.exe
        --rom output/firmware/APPARTUS_OS.bin --apps output/examples/p65

Studio emulates the board with EXRAM, the VIA tick and an SPI NOR flash image.
It is not a replacement for a test on real hardware.
"""

import argparse
import binascii
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

CLI = ROM = APPS = None


class Session:
    """One power-on of the board; the flash image file keeps its contents."""

    def __init__(self, flash=None, exram=True):
        options = ["--board", "v11"]
        if exram:
            options += ["--exram-banks", "8"]
        if flash:
            options += ["--ee0", str(flash)]
        self.process = subprocess.Popen(
            [str(CLI), *options, "--interactive", str(ROM)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.tx = bytearray()
        self.seen = 0

    def studio(self, command):
        self.process.stdin.write(command + "\n")
        self.process.stdin.flush()
        result = json.loads(self.process.stdout.readline())
        if not result["ok"]:
            raise RuntimeError(result["error"])
        return result

    def close(self):
        self.studio("quit")
        self.process.stdin.close()
        self.process.stdout.close()
        self.process.wait()

    def send(self, data):
        self.studio("serial-send " + data.hex())

    def run(self, done, limit=30_000_000):
        for _ in range(limit // 100_000):
            self.studio("run 100000")
            self.tx += bytes.fromhex(self.studio("serial-read 65536")["hex"])
            if done():
                return
        raise AssertionError(f"timeout; output: {bytes(self.tx[self.seen:])!r}")

    def expect(self, text, limit=30_000_000):
        text = text.encode()
        self.run(lambda: text in self.tx[self.seen:], limit)
        end = self.tx.index(text, self.seen) + len(text)
        output = bytes(self.tx[self.seen:end])
        self.seen = end
        return output.decode("latin-1")

    def type(self, line):
        self.send(line.encode() + b"\r")

    def command(self, line, prompt="> ", limit=30_000_000):
        self.type(line)
        return self.expect("\r\n" + prompt, limit)

    def xmodem(self, data):
        """Send data after the command line was accepted by the receiver."""
        blocks = [data[i:i + 128].ljust(128, b"\x1a") for i in range(0, len(data), 128)]
        self.run(lambda: self.tx.endswith(b"C"))
        for number, block in enumerate([*blocks, None], 1):
            previous = len(self.tx)
            if block is None:
                self.send(b"\x04")
            else:
                crc = binascii.crc_hqx(block, 0).to_bytes(2, "big")
                self.send(bytes([1, number & 255, 255 - (number & 255)]) + block + crc)
            self.run(lambda: len(self.tx) > previous)
            assert self.tx[previous] == 6, f"block {number}: reply ${self.tx[previous]:02X}"
        self.seen = previous + 1

    def receive(self, name, data):
        self.type(f"RECV EE0:/{name} {len(data):08X}")
        self.expect("FILE RECV ")
        self.expect("\r\n")
        self.xmodem(data)
        self.expect("> ")


def app(name):
    return (APPS / name).read_bytes()


class V12RomTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.flash = Path(temporary.name) / "ee0.bin"

    def boot(self, **options):
        session = Session(**options)
        self.addCleanup(session.close)
        return session

    def test_blank_storage_recovery_and_shell(self):
        session = self.boot(flash=self.flash)
        self.assertIn("?NO SHELL", session.expect("> "))

        session.type("FORMAT EE0:")
        session.expect("(Y/N): ")
        session.command("Y")

        session.type("XLOAD SERIAL")
        session.expect("\r\n")
        session.xmodem(app("SHELL.P65"))
        session.expect("> ")
        session.type("XRUN")
        session.expect("AppartusOS SHELL.P65")
        session.expect("> ")
        for name in ("SHELL.P65", "BASIC.P65", "HELLO.P65", "HWTEST.P65"):
            session.receive(name, app(name))

        # Power cycle: fresh RAM and EXRAM, same flash.
        session = self.boot(flash=self.flash)
        boot = session.expect("AppartusOS SHELL.P65")
        self.assertIn("ESC=ROM monitor", boot)
        session.expect("> ")
        self.assertIn("SHELL.P65", session.command("DIR EE0:/"))
        self.assertIn("SHELL", session.command("XINFO"))
        self.assertNotIn("?", session.command("XRUN EE0:/HELLO.P65"))
        self.assertIn("HELLO", session.command("XLIST"))
        self.assertNotIn("?", session.command("XDEL HELLO"))
        self.assertNotIn("HELLO", session.command("XLIST"))
        self.check_hwtest(session, "SKIP: no EE0:/HWTEST.TXT")
        session.receive("HWTEST.TXT", b"P65-SD-OK\r\n")
        self.check_hwtest(session, "PASS: EE0 file bytes")
        session.type("BASIC")
        session.expect("BASIC> ")
        self.check_basic_language(session)
        for line in ["NEW", '10 OPEN 1,"EE0:/HWTEST.TXT":SEEK 1,1', "20 PRINT GET(1):CLOSE 1"]:
            session.command(line, "BASIC> ")
        session.type("RUN")
        self.assertIn("RUN\r\n54\r\n", session.expect("Ready."))  # "6" of P65-SD-OK
        session.expect("BASIC> ")
        session.type("BYE")
        session.expect("> ")

    def check_hwtest(self, session, expected):
        session.type("XRUN EE0:/HWTEST.P65")
        session.expect("Type K")
        session.expect(": ")
        session.type("K")
        output = session.expect("\r\n> ", 60_000_000)
        self.assertIn(expected, output)
        self.assertIn("ALL REQUIRED P65 TESTS PASSED", output)
        session.command("XDEL HWTEST")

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
        session = self.boot()
        self.assertIn("?EE0 FAULT", session.expect("> "))
        self.assertIn("MONITOR", session.command("HELP"))

    def test_missing_exram_is_reported(self):
        session = self.boot(flash=self.flash, exram=False)
        self.assertIn("?EXRAM FAULT", session.expect("> "))
        self.assertIn("MONITOR", session.command("HELP"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", required=True, type=Path)
    parser.add_argument("--rom", required=True, type=Path)
    parser.add_argument("--apps", required=True, type=Path)
    args, rest = parser.parse_known_args()
    CLI, ROM, APPS = args.cli.resolve(), args.rom.resolve(), args.apps
    unittest.main(argv=[sys.argv[0], *rest])
