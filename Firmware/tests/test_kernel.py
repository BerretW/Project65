"""Console, optional device, memory copy and BASIC checks for both OS profiles."""

import argparse
from pathlib import Path
import random
import subprocess

from test_os_extensions import memory, shell
from test_sprite_game import Studio


class SerialOnly(Studio):
    """The machine with nothing but the R6551 terminal; --pico-slot is omitted."""

    def __init__(self, cli, rom):
        self.process = subprocess.Popen(
            [str(cli), "--board", "v11", "--interactive", str(rom)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


def talk(studio, text, steps=1500000):
    if text:
        studio.send(text)
    while steps:                            # the CLI limits a single run
        chunk = min(steps, 10000000)
        studio.command(f"run {chunk}")
        steps -= chunk
    return studio.read_serial()


def test_console(cli, rom):
    studio = Studio(cli, rom)
    try:
        assert "> " in talk(studio, "", 500000)
        assert "AppartusOS" in talk(studio, "VEX\x08R\r")
        assert "AppartusOS" in talk(studio, "vex\x7fr\r\n")
        assert "?Cmd" not in talk(studio, "GARBAGE\x1b")
        assert "AppartusOS" in talk(studio, "\x18\x18VER\r")
        # 63 characters fit. One more must not run the command that was typed.
        assert "?LINE" not in talk(studio, "VER" + " " * 60 + "\r")
        studio.command("write 3000 a5")
        output = talk(studio, "SAVE LONG 3000 0001" + " " * 45 + "\r")
        assert "?LINE TOO LONG" in output and "Saved." not in output, output
        assert "LONG" not in talk(studio, "DIR\r")

        assert "BASIC>" in talk(studio, "BASIC\r")
        assert "?LINE" not in talk(studio, "10 REM " + "A" * 73 + "\r")
        output = talk(studio, "20 REM " + "B" * 74 + "\r")
        assert "?LINE TOO LONG" in output, output
        listing = talk(studio, "LIST\r")
        assert "A" * 73 in listing and "20 REM" not in listing, listing
        assert "?LINE TOO LONG" in talk(studio, "PRINT 1" + " " * 80 + "\r")
        assert "0 PRINT" not in talk(studio, "0 PRINT 1\rLIST\r").split("LIST")[1]
        output = talk(studio, "NEW\r10 INPUT A:PRINT A*2\rRUN\r1x\r2\x083\r")
        assert output.count("?SYNTAX") == 1 and "\r\n6\r\nReady." in output, output
        assert talk(studio, "BYE\r").endswith("> ")
        assert "AppartusOS" in talk(studio, "VER\r")
    finally:
        studio.close()


def test_serial_only(cli, rom):
    studio = SerialOnly(cli, rom)
    try:
        assert "> " in talk(studio, "", 500000)
        for command in ("SDDIR", "SDRUN /A.BAS", "SDLOAD /A.BAS"):
            shell(studio, command, "?SD ERROR ?NO DEVICE")
        assert "BASIC>" in talk(studio, "BASIC\r")
        for statement in ("VCLS", "VCOLOR 1", "VCOLOR 1,2", "VLOCATE 1,1",
                          "VPUT 1,1,65", 'VPRINT "X"'):
            assert "?NO DEVICE" in talk(studio, statement + "\r"), statement
        for command in ("SDLOAD /A.BAS", "SDSAVE /A.BAS"):
            assert "?SD ERROR ?NO DEVICE" in talk(studio, command + "\r"), command
        output = talk(studio, '10 PRINT "HI":VCLS\r20 PRINT "NO"\rRUN\r')
        assert "\r\nHI\r\n?NO DEVICE\r\nReady." in output, output
        output = talk(studio, "NEW\r10 FOR I=1 TO 3:PRINT I;:NEXT\rRUN\r")
        assert "\r\n123\r\nReady." in output or "\r\n123Ready." in output, output
        assert "Saved." in talk(studio, "SAVE X\r")
        talk(studio, "BYE\r")
        shell(studio, "DIR", "X ")
        shell(studio, "SDSAVE /A.BAS", "?SD ERROR ?NO DEVICE")
    finally:
        studio.close()


def test_sd_driver(cli, rom):
    """BASIC source survives blocks of 128 bytes, replacement and bad paths."""
    studio = Studio.__new__(Studio)
    studio.process = subprocess.Popen(
        [str(cli), "--board", "v11", "--pico-slot", "15", "--pga-sd-volatile",
         "--interactive", str(rom)],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    try:
        talk(studio, "", 500000)
        talk(studio, "BASIC\r")
        source = [f"{i} REM {'X' * (i % 50)} {i}" for i in range(10, 400, 10)]
        talk(studio, "\r".join(source) + "\r", 9000000)
        assert "Saved to SD." in talk(studio, "SDSAVE /A.BAS\r", 9000000)
        output = talk(studio, "NEW\rSDLOAD /A.BAS\rLIST\r", 20000000)
        assert output.split("LIST\r\n")[1].split("\r\n")[:len(source)] == source, output
        assert "Cancelled." in talk(studio, "NEW\r5 END\rSDSAVE /A.BAS\rN\r", 9000000)
        assert "Saved to SD." in talk(studio, "SDSAVE /A.BAS\rY\r", 9000000)
        output = talk(studio, "NEW\rSDLOAD /A.BAS\rLIST\r", 9000000)
        assert "\r\n5 END\r\nBASIC>" in output, output
        output = talk(studio, "SDLOAD /NONE.BAS\r", 9000000)
        assert "?SD ERROR\r\n" in output and "5 END" in talk(studio, "LIST\r"), output
        assert "?SD PATH" in talk(studio, "SDLOAD NONE\r")
        # The shell gets control back after BYE from a program started by SDRUN.
        talk(studio, "BYE\r")
        for command in ("SDRUN /A.BAS", "SDLOAD /A.BAS"):
            assert "BASIC>" in talk(studio, command + "\r", 9000000), command
            output = talk(studio, "BYE\r")
            assert output.endswith("> ") and "AppartusOS" not in output, output
        shell(studio, "SDDIR", "F A.BAS")
    finally:
        studio.close()


def test_copy(cli, rom):
    """OS_RD_CPY moves blocks correctly in both overlapping directions."""
    studio = Studio(cli, rom)
    try:
        talk(studio, "", 500000)
        data = bytes(random.Random(65).randrange(256) for _ in range(1024))
        for size in (0, 1, 255, 256, 257, 512, 600):
            for source, target in ((0x3000, 0x3100), (0x3000, 0x3001), (0x3101, 0x3100),
                                   (0x3180, 0x3000), (0x30F0, 0x3205)):
                studio.command("write 3000 " + data.hex())
                expected = bytearray(data)
                moved = data[source - 0x3000:source - 0x3000 + size]
                if target - 0x3000 + size > len(data):
                    continue
                expected[target - 0x3000:target - 0x3000 + size] = moved
                program = b"".join(bytes((0xA9, value, 0x85, address)) for address, value in (
                    (0x49, source & 255), (0x4A, source >> 8), (0x4B, target & 255),
                    (0x4C, target >> 8), (0x4D, size & 255), (0x4E, size >> 8)))
                studio.command("write 1800 " + (program + b"\x20\x4e\xff\x60").hex())
                assert "Done." in talk(studio, "GO 1800\r", 300000)
                assert memory(studio, 0x3000, 1024) == bytes(expected), (size, source, target)
    finally:
        studio.close()


def test_random(cli, rom):
    """RND(n) stays in 0..n-1 and is close to uniform, also in successive pairs."""
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        for limit, count in ((1, 20), (2, 2000), (10, 3000), (305, 3000), (32767, 300)):
            output = talk(studio, f"NEW\r10 FOR I=1 TO {count}\r20 PRINT RND({limit})\r"
                                  f"30 NEXT I\rRUN\r", 40000000)
            values = [int(v) for v in output.split("RUN\r\n")[1].split("\r\nReady")[0].split()]
            assert len(values) == count and all(0 <= v < limit for v in values), limit
            if limit in (2, 10):
                mean = count / limit
                chi = sum((values.count(v) - mean) ** 2 / mean for v in range(limit))
                assert chi < 4 * limit + 10, (limit, chi)
                pairs = [a * limit + b for a, b in zip(values[::2], values[1::2])]
                mean = len(pairs) / limit ** 2
                chi = sum((pairs.count(v) - mean) ** 2 / mean for v in range(limit ** 2))
                assert chi < 1.6 * limit ** 2 + 12, (limit, "pairs", chi)
            if limit == 32767:
                assert max(values) > 30000 and min(values) < 2500, values
        for argument in ("0", "-1"):
            assert "?RANGE ERROR" in talk(studio, f"PRINT RND({argument})\r")
    finally:
        studio.close()


def test_basic_language(cli, rom):
    """Behaviour that the rewritten interpreter must keep or now guarantees."""
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        for program, expected in (
            ('10 PRINT 7/2;",";-7/2;",";7*-3;",";-32768/-1;",";200*300', "3,-3,-21,-32768,-5536"),
            ("10 IF 1=2 THEN 30:PRINT 1\r20 PRINT 2:END\r30 PRINT 3", "1\r\n2"),
            ("10 IF 1=2 THEN PRINT 1:PRINT 2\r20 PRINT 3", "3"),
            ('10 A$="AB":IF A$<>"AC" THEN PRINT 1\r20 IF A$="A" THEN PRINT 2', "1"),
            ('10 IF MID$("XAB",2)="AB" THEN PRINT 1', "1"),
            ("10 FOR I=5 TO 1 STEP -2:PRINT I;:NEXT:PRINT", "531"),
            ("10 FOR AB=1 TO 2:FOR J=1 TO 2:PRINT AB;J;:NEXT:NEXT:PRINT", "11122122"),
            ("10 A=0:WHILE A<3:A=A+1:PRINT A;:WEND:PRINT", "123"),
            ("10 A=5\r20 WHILE A<3\r30 WHILE 1\r40 WEND\r50 WEND\r60 PRINT A", "5"),
            ("10 DIM A(3):READ A(2),B\r20 DATA 1", None),
            ("10 DIM A(3):READ A(2):READ B:PRINT A(2);B\r20 DATA -7\r30 REM\r40 DATA $1F,2", "-731"),
            ("10 GOSUB 100:PRINT 2:END\r100 PRINT 1:RETURN", "1\r\n2"),
            ("10 PRINT 1,2;3", "1  23"),
            ("10 POKE $1900,200:PRINT PEEK($1900)+1", "201"),
            ("10 PRINT INT(9/2);LEN(\"ABC\");ASC(\"A\")", "4365"),
        ):
            output = talk(studio, f"NEW\r{program}\rRUN\r", 3000000)
            assert "ERROR" not in output or expected is None, (program, output)
            if expected is not None:
                assert f"RUN\r\n{expected}\r\nReady." in output, (program, output)
        for program, error in (
            ("10 PRINT 1/0", "?DIV/0"), ("10 GOTO 99", "?UNDEFINED LINE"),
            ("10 NEXT", "?NEXT WO FOR"), ("10 WEND", "?WEND WO WHILE"),
            ("10 RETURN", "?RET WO GOSUB"), ("10 READ A", "?OUT OF DATA"),
            ("10 GOSUB 10", "?NESTING"), ("10 PRINT (1+2", "?SYNTAX ERROR"),
            ("10 A=", "?SYNTAX ERROR"), ("10 POKE 1", "?SYNTAX ERROR"),
        ):
            output = talk(studio, f"NEW\r{program}\r20 PRINT 999\rRUN\r", 3000000)
            assert f"\r\n{error}\r\nReady." in output and "\r\n999" not in output, output
        output = talk(studio, "NEW\r10 PRINT 1:STOP:PRINT 2\rRUN\rCONT\rCONT\r", 3000000)
        assert "Break in 10" in output and "\r\n2\r\nReady." in output, output
        assert "?CAN'T CONTINUE" in output, output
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
                print("FAIL", name, str(error)[:700])
    raise SystemExit(f"{failed} kernel tests failed" if failed else 0)
