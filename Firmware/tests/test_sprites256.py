"""Exercise the 256-sprite BASIC example against a built firmware and Studio CLI."""

import argparse
import random
from pathlib import Path

from test_sprite_game import Studio, poke_address


EXAMPLE = Path(__file__).parent / "fixtures" / "sprites256.bas"


def test_control_flow(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(
            '10 A=0:IF 1 THEN GOSUB 100:A=A+10\r'
            '20 GOSUB 120\r'
            '30 INPUT K:IF K=1 THEN 50\r'
            '40 PRINT "BAD":END\r'
            '50 PRINT A:END\r'
            '100 A=A+1:GOSUB 110:A=A+2:RETURN\r'
            '110 A=A+4:RETURN\r'
            '120 A=A+8:RETURN\r'
            'RUN\r'
        )
        studio.command("run 4000000")
        assert "? " in studio.read_serial()
        studio.send("1\r")
        studio.command("run 1000000")
        output = studio.read_serial()
        assert "\r\n25\r\nReady." in output, output
        studio.send(
            'NEW\r10 INPUT A:INPUT B:INPUT C:PRINT A;",";B;",";C:END\r'
            'RUN\r12X\r$\r0B2\r$10\r0B11\r-5\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert output.count("?SYNTAX") == 3, output
        assert "\r\n16,3,-5\r\nReady." in output, output
    finally:
        studio.close()


def test_multiline_inline_for(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(
            '10 C=0:PRINT "BEGIN";:FOR I=1 TO 3:C=C+1:GOSUB 100\r'
            '20 NEXT I\r'
            '30 PRINT ":";C:END\r'
            '100 IF I=2 THEN C=C+10\r'
            '110 RETURN\r'
            'RUN\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\nBEGIN:13\r\nReady." in output, output
        studio.send(
            'NEW\r'
            '10 C=0:FOR I=1 TO 2:FOR J=1 TO 3:C=C+1\r'
            '20 NEXT J\r'
            '30 NEXT I\r'
            '40 PRINT C:END\r'
            'RUN\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\n6\r\nReady." in output, output
    finally:
        studio.close()


def test_integer_power(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(
            '10 PRINT 2^3^2;",";2*3^2;",";2^4+1;",";(-2)^3;",";5^0\r'
            '20 END\r'
            'RUN\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\n512,18,17,-8,1\r\nReady." in output, output
        studio.send(
            'NEW\r'
            '10 POKE 1024,77:POKE 1024,2^-1\r'
            '20 PRINT "SHOULD NOT RUN"\r'
            'RUN\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\n?RANGE ERROR\r\nReady." in output, output
        assert "SHOULD NOT RUN\r\nReady." not in output, output
        assert studio.command("read 400 1")["bytes"] == [77]
        studio.send('PRINT 2^-1\rPRINT 3\r')
        studio.command("run 2000000")
        output = studio.read_serial()
        assert "?RANGE ERROR" in output and "\r\n3\r\n" in output, output
        studio.send('VPRINT 2^-1\rPRINT 4\r')
        studio.command("run 2000000")
        output = studio.read_serial()
        assert "?RANGE ERROR" in output and "\r\n4\r\n" in output, output
    finally:
        studio.close()


def test_numeric_arrays(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(
            '10 D=9:DIM D(130),AA(1)\r'
            '20 D(0)=1:D(130)=2:AA(1)=130\r'
            '30 D(AA(1))=D(0)+D(130)+D\r'
            '40 PRINT D;",";D(0);",";D(130);",";AA(0):END\r'
            'RUN\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\n9,1,12,0\r\nReady." in output, output
        studio.send("RUN\r")
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\n9,1,12,0\r\nReady." in output, output
        studio.send(
            'NEW\r'
            '10 DIM A(0):POKE 1024,77:POKE 1024,A(1)\r'
            '20 PRINT "SHOULD NOT RUN"\rRUN\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\n?RANGE ERROR\r\nReady." in output, output
        assert studio.command("read 400 1")["bytes"] == [77]
        for program in (
            '10 DIM A(1):DIM A(1):END\r',
            '10 DIM A(1791):END\r',
            '10 PRINT A(0):END\r',
            '10 DIM A(0):PRINT A(-1):END\r',
        ):
            studio.send("NEW\r" + program + "RUN\r")
            studio.command("run 4000000")
            output = studio.read_serial()
            assert "\r\n?RANGE ERROR\r\nReady." in output, output
        studio.send("NEW\rDIM A(0):A(0)=7:PRINT A(0)\rCLEAR\rDIM A(0):PRINT A(0)\r")
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\n7\r\n" in output and "\r\n0\r\n" in output, output
    finally:
        studio.close()


def test_string_input(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(
            '10 INPUT "CONTINUE";Y$:IF Y$="Y" THEN PRINT "YES":END\r'
            '20 PRINT "NO":END\rRUN\rY\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\nYES\r\nReady." in output, output
        studio.send("RUN\rN\r")
        studio.command("run 2000000")
        output = studio.read_serial()
        assert "\r\nNO\r\nReady." in output, output
    finally:
        studio.close()


def test_strings(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(
            '10 DIM D(130):A$="FIRST":B$="SECOND":C$="THIRD"\r'
            '20 A$="LONGER FIRST VALUE":B$=C$:C$=A$:A$=""\r'
            '30 IF B$<>"THIRD" THEN PRINT "BAD":END\r'
            '40 IF C$="LONGER FIRST VALUE" THEN PRINT B$;",";C$\r'
            '50 IF A$="" THEN PRINT "EMPTY"\r'
            '60 D(130)=7:PRINT D(130):END\rRUN\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\nTHIRD,LONGER FIRST VALUE\r\nEMPTY\r\n7\r\nReady." in output, output
        studio.send(
            'NEW\r10 INPUT "VALUE";A$:PRINT A$\r'
            '20 IF A$="HELLO" THEN PRINT "MATCH":END\r'
            '30 PRINT "BAD":END\rRUN\rHELLO\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\nHELLO\r\nMATCH\r\nReady." in output, output
        studio.send(
            'NEW\r10 P$="/PGADEMO.TXT":DIM D(11)\r'
            '20 FOR I=1 TO LEN(P$):D(I-1)=ASC(MID$(P$,I,1)):NEXT I\r'
            '30 PRINT LEN(P$);",";D(0);",";D(11)\r'
            '40 PRINT MID$(P$,2,7);",";MID$(P$,6)\r'
            '50 PRINT ASC(MID$(CHR$(65),ASC(CHR$(1)),1)):END\rRUN\r'
        )
        studio.command("run 6000000")
        output = studio.read_serial()
        assert "\r\n12,47,84\r\nPGADEMO,EMO.TXT\r\n65\r\nReady." in output, output
        studio.send(
            'NEW\r10 INPUT A$:PRINT LEN(A$);",";ASC(MID$(A$,255,1)):END\r'
            'RUN\r' + 'A' * 256 + '\r' + 'A' * 511 + '\r' + 'B' * 255 + '\r'
        )
        studio.command("run 8000000")
        output = studio.read_serial()
        assert output.count("?RANGE ERROR") == 2, output
        assert "\r\n255,66\r\nReady." in output, output
        studio.send(
            'NEW\rDIM D(1788):A$="ABC":B$="XY"\r'
            'PRINT A$\rA$="A":B$="XYZ":PRINT A$;B$\r'
            'PRINT LEN(MID$("ABC",4,2));",";LEN(CHR$(0))\r'
            'PRINT ASC("")\rPRINT MID$("ABC",0,1)\rPRINT 17\r'
        )
        studio.command("run 8000000")
        output = studio.read_serial()
        assert output.count("?RANGE ERROR") == 3, output
        assert "\r\nABC\r\n" in output and "\r\nAXYZ\r\n" in output, output
        assert "\r\n0,1\r\n" in output and "\r\n17\r\n" in output, output
        studio.send(
            'NEW\r10 INPUT A$:B$=A$:A$="":C$="TAIL"\r'
            '20 A$=B$:B$="":PRINT LEN(A$);",";C$;",";ASC(MID$(A$,255))\r'
            '30 A$=MID$(A$,250,6):PRINT A$:END\rRUN\r' + 'Q' * 255 + '\r'
        )
        studio.command("run 8000000")
        output = studio.read_serial()
        assert "\r\n255,TAIL,81\r\nQQQQQQ\r\nReady." in output, output
        studio.send('PRINT ASC(CHR$(1\rPRINT 23\r')
        studio.command("run 2000000")
        output = studio.read_serial()
        assert "?SYNTAX" in output and "\r\n23\r\n" in output, output
    finally:
        studio.close()


def test_string_heap_compaction(cli, rom):
    rng = random.Random(6502)
    names = "ABCDEFGHIJ"
    values = {name: "" for name in names}
    lines = []
    for _ in range(90):
        target = rng.choice(names)
        if rng.randrange(3) == 0:
            source = rng.choice(names)
            value = values[source]
            expression = source + "$"
        else:
            value = "".join(rng.choice("ABCDE") for _ in range(rng.randrange(59)))
            expression = '"' + value + '"'
        values[target] = value
        lines.append(f'{10 * (len(lines) + 1)} {target}$={expression}\r')
    for name in names:
        lines.append(f'{10 * (len(lines) + 1)} PRINT "{name}:";{name}$\r')
    lines.append(f'{10 * (len(lines) + 1)} END\r')
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send("".join(lines) + "RUN\r")
        for _ in range(4):
            studio.command("run 10000000")
        output = studio.read_serial()
        actual = output.split("RUN\r\n", 1)[1].split("\r\nReady.", 1)[0]
        assert actual.split("\r\n") == [name + ":" + values[name] for name in names], actual
    finally:
        studio.close()


def test_statement_dispatch(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(
            '10 A=0\r'
            '20 WHILE A<2\r'
            '30 A=A+1\r'
            '40 WEND\r'
            '50 READ B:READ C:GOSUB 200\r'
            '60 IF A=2 THEN PRINT "OK";B;C\r'
            '70 STOP\r'
            '80 PRINT "RESUMED":END\r'
            '100 DATA 3,4\r'
            '200 RETURN\r'
            'RUN\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\nOK34\r\n" in output and "Break in 70" in output, output
        studio.send("CONT\r")
        studio.command("run 1000000")
        output = studio.read_serial()
        assert "\r\nRESUMED\r\nReady." in output, output
        studio.send(
            'NEW\r'
            '10 LET AA=7:REM PRINT "BAD"\r'
            '20 GOTO 40\r'
            '30 PRINT "BAD"\r'
            '40 CLR:PRINT AA:END\rRUN\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "\r\n0\r\nReady." in output, output
    finally:
        studio.close()


def test_direct_dispatch(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        image = Path(rom).read_bytes()
        # RENUM and AUTO do not fit every EXRAM profile.
        if b"RENUM" in image:
            studio.send("10 PRINT 123\r20 END\rRENUM 100,10\rLIST\r")
            studio.command("run 4000000")
            output = studio.read_serial()
            assert "\r\n100 PRINT 123\r\n110 END\r\n" in output, output
        if b"AUTO" in image:
            studio.send("NEW\rAUTO 100,10\rPRINT 1\r\x1bLIST\r")
            studio.command("run 4000000")
            output = studio.read_serial()
            assert "\r\n100 PRINT 1\r\n" in output, output
        studio.send("BYE\r")
        studio.command("run 1000000")
        assert "> " in studio.read_serial()
        studio.send("BASIC\rPRINT 2\r")
        studio.command("run 2000000")
        output = studio.read_serial()
        assert "\r\n2\r\nBASIC>" in output, output
    finally:
        studio.close()


def test_signed_comparisons(cli, rom):
    values = (-32768, -32767, -1, 0, 1, 32766, 32767)
    lines = []
    expected = []
    for left in values:
        for right in values:
            lines.append(
                f'{10 * (len(lines) + 1)} X={left}:Y={right}:'
                'PRINT X=Y;X<>Y;X<Y;X<=Y;X>Y;X>=Y\r'
            )
            expected.append("".join(str(int(result)) for result in (
                left == right, left != right, left < right, left <= right,
                left > right, left >= right,
            )))
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send("".join(lines) + "RUN\r")
        for _ in range(4):
            studio.command("run 10000000")
        output = studio.read_serial()
        actual = output.split("RUN\r\n", 1)[1].split("\r\nReady.", 1)[0]
        assert actual.split("\r\n") == expected, actual
        studio.send(
            "PRINT (1<2)=(3>2);(1>2)<>(2<3)\r"
            "PRINT ($A55A AND $0FF0) OR $8001;\",\";1 OR 2 AND 4\r"
        )
        studio.command("run 2000000")
        output = studio.read_serial()
        assert "\r\n11\r\n" in output, output
        assert "\r\n-31407,1\r\n" in output, output
    finally:
        studio.close()


def test_sprites(cli, rom, address):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(EXAMPLE.read_text().replace("\n", "\r"))
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "?" not in output, output
        studio.send("RUN\r")
        studio.command(f"break {address:x} on")

        def capture(count):
            values = []
            for _ in range(count):
                result = studio.command("run 10000000")
                assert result["reason"] == "breakpoint", result
                values.append(result["registers"]["a"])
                studio.command("step 1")
            return values

        def prompt(expected):
            result = studio.command("run 1000000")
            assert result["reason"] == "limit", result
            output = studio.read_serial()
            assert expected in output and "? " in output, output
            return output

        def define(sprite):
            x = 17 * (sprite % 18)
            y = 16 * (sprite // 18)
            return [27, 1, sprite, x & 255, x >> 8, y, 1 + sprite % 7] + [126] * 32 + [1]

        def move(sprite, x, y, enabled):
            return [27, 2, sprite, x & 255, x >> 8, y, enabled]

        assert capture(3) == [4, 7, 147]
        assert capture(36 * 40) == sum((define(s) for s in range(36)), [])
        prompt("GRID COUNT36 LAST ID35")
        studio.send("1\r")
        assert capture(40) == define(36)
        prompt("GRID COUNT37 LAST ID36")
        studio.send("1\r")
        assert capture(219 * 40) == sum((define(s) for s in range(37, 256)), [])
        assert capture(256 * 7) == sum(
            (move(s, 17 * (s % 18) + 8, 16 * (s // 18), 1) for s in range(256)), []
        )
        prompt("CHECK GRID.")
        studio.send("1\r")
        assert capture(256 * 7) == sum((move(s, 0, 96, 0) for s in range(256)), [])
        assert capture(16 * 7) == sum((move(s, 3 + 17 * (s % 18), 96, 1) for s in range(16)), [])
        prompt("SPRITES ON SAME ROWS:16")

        for invalid in ("257", "-1", "1.5"):
            studio.send(invalid + "\r")
            output = prompt("NEXT COUNT 1-256" if invalid != "1.5" else "?SYNTAX")
            assert "Ready." not in output, output

        studio.send("256\r")
        assert capture(240 * 7) == sum((move(s, 3 + 17 * (s % 18), 96, 1) for s in range(16, 256)), [])
        prompt("SPRITES ON SAME ROWS:256")
        studio.send("1\r")
        assert capture(255 * 7) == sum((move(s, 0, 96, 0) for s in range(1, 256)), [])
        prompt("SPRITES ON SAME ROWS:1")
        studio.send("0\r")
        studio.command("run 1000000")
        output = studio.read_serial()
        assert "Ready." in output, output
    finally:
        studio.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    parser.add_argument("--listing", type=Path, required=True)
    args = parser.parse_args()
    test_control_flow(args.cli, args.rom)
    test_multiline_inline_for(args.cli, args.rom)
    test_integer_power(args.cli, args.rom)
    test_numeric_arrays(args.cli, args.rom)
    test_string_input(args.cli, args.rom)
    test_strings(args.cli, args.rom)
    test_string_heap_compaction(args.cli, args.rom)
    test_statement_dispatch(args.cli, args.rom)
    test_direct_dispatch(args.cli, args.rom)
    test_signed_comparisons(args.cli, args.rom)
    test_sprites(args.cli, args.rom, poke_address(args.map, args.listing))
