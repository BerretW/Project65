"""AppartusBASIC extension modules: BASICEXT.P65 (AUTO, RENUM), third-party
BASIC_EXT modules, keyword conflicts, errors, removal, reload and resets.

Needs an EXRAM build with its map and appartus_p65 listing, and ca65/ld65 on
PATH. The examples are built into a temporary directory.
"""

import argparse
from pathlib import Path
import sys
import tempfile

from test_modules import xload
from test_resident import FIRMWARE, Apps, Resident
from p65_format import MODULE_TYPES, build_image

sys.path.insert(0, str(FIRMWARE.parent / "examples" / "p65"))
from build_examples import build

RESULTS = 0x3400

# A third-party package. HELLO prints, SUM stores its two expressions, BOOM
# fails, HOOKON installs a line hook with its own prompt, NEST checks that the
# services refuse a caller that is not the running handler.
EXTRA = """
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    .byte BASIC_EXT_ABI
    .byte "HELLO", 0, "SUM", 0, "BOOM", 0, "HOOKON", 0, "NEST", 0, 0
handler:
    cmp #BASIC_EXT_PROMPT
    jeq prompt
    cmp #BASIC_EXT_LINE
    jeq line
    cpx #1
    jeq sum
    cpx #2
    jeq boom
    cpx #3
    jeq hookon
    cpx #4
    jeq nest
    lda #<hi
    ldx #>hi
    jsr ROM_PUTS
    clc
    rts
sum:
    ldx #BX_EXPR
    jsr OS_BASIC_EXT
    bcs refused
    sta RESULTS
    sty RESULTS+1
    ldx #BX_PEEK
    jsr OS_BASIC_EXT
    cmp #','
    bne syntax
    ldx #BX_SKIP
    jsr OS_BASIC_EXT
    ldx #BX_EXPR
    jsr OS_BASIC_EXT
    clc
    adc RESULTS
    sta RESULTS
    tya
    adc RESULTS+1
    sta RESULTS+1
    clc
    rts
syntax:
    lda #BASIC_EXT_ERR_SYNTAX
    sec
    rts
refused:
    lda #BASIC_EXT_ERR_UNDEF
    sec
    rts
boom:
    lda #BASIC_EXT_ERR_RANGE
    sec
    rts
hookon:
    lda #1
    ldx #BX_HOOK
    jsr OS_BASIC_EXT
    clc
    rts
prompt:
    lda #'>'
    jsr ROM_PUTC
    lda #40
    clc
    rts
line:
    stx $80
    sty $81
    ldy #0
:
    lda ($80),y
    beq :+
    iny
    bne :-
:
    clc
    rts
nest:
    lda #0
    ldx #BX_PEEK
    jsr OS_MOD_CALL
    .byte 0, 0
    .addr inner
    clc
    rts
inner:
    ldx #BX_PEEK
    jsr OS_BASIC_EXT
    lda #0
    rol a
    sta RESULTS+2
    rts
hi: .byte "HI", 13, 10, 0
"""


def module(apps, name, source, keywords=None):
    """A BASIC_EXT image; the entry follows the ABI byte and keyword list."""
    if keywords is not None:
        source = f"""
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    .byte {keywords}
    CLC
    RTS
"""
    code = apps.assemble(source)
    entry = 0x8041
    while code[entry - 0x8000 - 1] or code[entry - 0x8000]:
        entry += 1
    return build_image([code], name, 0, entry + 1, module_type=MODULE_TYPES["basic_ext"])


def basic(machine, text, steps=2000000):
    """Type text and return everything until the output stays quiet."""
    data = machine.send(text, steps)
    quiet = 0
    while quiet < 2:
        more = machine.studio.output(2000000)
        quiet = 0 if more else quiet + 1
        data += more
    return data.decode("latin1")


def has(output, *expected):
    for text in expected:
        assert text in output, (text, output)


def listing(machine):
    output = basic(machine, "LIST\r")
    return output.split("LIST\r\n", 1)[1].rsplit("BASIC>", 1)[0]


def enter(machine):
    assert "BASIC>" in basic(machine, "BASIC\r")


def test_without_extension(machine, images):
    enter(machine)
    has(basic(machine, "AUTO\r"), "?SYNTAX ERROR")
    has(basic(machine, "10 PRINT 1\rRENUM\r"), "?SYNTAX ERROR")
    basic(machine, "NEW\rBYE\r")
    xload(machine, images["BASICEXT"])
    lines = machine.command("XLIST", b"").decode().splitlines()
    assert "1 EXT 01 BASICEXT" in lines, lines
    assert b"EXRAM OK" not in machine.command("XRUN BASICEXT", b"")


def test_auto(machine):
    enter(machine)
    output = basic(machine, "AUTO\rPRINT 1\r\x1bLIST\r")
    has(output, "\r\n10 PRINT 1\r\n20 ", "\r\n10 PRINT 1\r\nBASIC>")
    assert "\r\n20 \r\n" not in listing(machine)

    basic(machine, "NEW\r")
    output = basic(machine, "AUTO 100,10\rPRINT 1\r\x1b")
    has(output, "110 ")
    assert listing(machine) == "100 PRINT 1\r\n"

    # An empty line deletes the line with that number and goes on.
    output = basic(machine, "AUTO 100,10\r\r")
    has(output, "110 ")
    basic(machine, "\x1b")
    assert listing(machine) == ""

    # A rejected long line does not move on.
    output = basic(machine, "AUTO $64\rPRINT " + "1" * 80 + "\r")
    has(output, "?LINE TOO LONG")
    assert output.count("100 ") >= 2 and "110 " not in output, output
    basic(machine, "\x1b")

    output = basic(machine, "AUTO 65530,10\rPRINT 2\r")
    has(output, "?RANGE ERROR")
    assert listing(machine) == "65530 PRINT 2\r\n"

    for bad in ("AUTO 0", "AUTO 10,0", "AUTO 10,10,1", "AUTO X", "AUTO 10,"):
        output = basic(machine, bad + "\r")
        has(output, "?SYNTAX ERROR")
        assert output.endswith("BASIC> "), (bad, output)
    has(basic(machine, "NEW\r10 AUTO\rRUN\r"), "?SYNTAX ERROR")
    basic(machine, "NEW\r")


def test_renum(machine):
    program = (
        '10 PRINT "GOTO 10":GOTO 40\r'
        '20 REM GOTO 10\r'
        '30 IF A=1 THEN 10:GOSUB 60\r'
        '35 IF A$="THEN 10" THEN GOTO 10\r'
        '40 IF B THEN PRINT 1:GOTO 20\r'
        '50 DATA 10,GOTO 20\r'
        '60 RETURN:GOTO $14\r'
        '70 GOTO 999\r'
    )
    basic(machine, program)
    has(basic(machine, "RENUM 100,5\r"), "Ready.")
    assert listing(machine) == (
        '100 PRINT "GOTO 10":GOTO 120\r\n'
        '105 REM GOTO 10\r\n'
        '110 IF A=1 THEN 100:GOSUB 130\r\n'
        '115 IF A$="THEN 10" THEN GOTO 100\r\n'
        '120 IF B THEN PRINT 1:GOTO 105\r\n'
        '125 DATA 10,GOTO 20\r\n'
        '130 RETURN:GOTO 105\r\n'
        '135 GOTO 999\r\n')

    basic(machine, "NEW\r10 I=0\r20 I=I+1:IF I<3 THEN 20\r30 GOSUB 100:PRINT I\r40 END\r"
          "100 I=I*10:RETURN\r")
    basic(machine, "RENUM 1000,1000\r")
    assert listing(machine) == ("1000 I=0\r\n2000 I=I+1:IF I<3 THEN 2000\r\n"
                                "3000 GOSUB 5000:PRINT I\r\n4000 END\r\n5000 I=I*10:RETURN\r\n")
    has(basic(machine, "RUN\r"), "\r\n30\r\n")
    has(basic(machine, "RENUM\r"), "Ready.")          # defaults 10,10
    has(listing(machine), "10 I=0\r\n20 I=I+1:IF I<3 THEN 20\r\n30 GOSUB 50:PRINT I\r\n")

    # Lines below `old` and references to them stay.
    basic(machine, "NEW\r10 GOTO 30\r20 GOTO 10\r30 GOTO 20\r40 GOTO 40\r")
    has(basic(machine, "RENUM 500,1,30\r"), "Ready.")
    kept = "10 GOTO 500\r\n20 GOTO 10\r\n500 GOTO 20\r\n501 GOTO 501\r\n"
    assert listing(machine) == kept

    for bad in ("RENUM 20,10,30", "RENUM 65535,10", "RENUM 0", "RENUM 10,,1", "RENUM 1,2,3,4",
                "RENUM 10 20", "RENUM $"):
        has(basic(machine, bad + "\r"), "?RANGE ERROR")
    assert listing(machine) == kept
    has(basic(machine, "10 RENUM\rRUN\r"), "?SYNTAX ERROR")
    basic(machine, "NEW\r")
    has(basic(machine, "RENUM\r"), "Ready.")
    assert listing(machine) == ""


def test_capacity(machine):
    jumps = "2 GOTO 1" + ":GOTO 1" * 9
    basic(machine, "1 REM\r" + jumps + "\r")
    number = 3
    for filler in ("REM " + "A" * 66, "REM"):
        output = ""
        while "?PROG FULL" not in output:
            batch = "".join(f"{n} {filler}\r" for n in range(number, number + 20))
            output = basic(machine, batch, 8000000)
            number += 20
        number -= 20
        refused = output.split("\r\n?PROG FULL", 1)[0].rsplit("> ", 1)[1]
        number = int(refused.split()[0])
    # A full program refuses AUTO lines without moving on.
    output = basic(machine, "AUTO 30000\rREM " + "B" * 40 + "\r")
    has(output, "?PROG FULL")
    assert output.count("30000 ") == 2, output
    basic(machine, "\x1b")

    has(basic(machine, "RENUM 10000,1\r", 8000000), "?PROG FULL")
    output = basic(machine, "LIST\r", 8000000)
    has(output, "\r\n1 REM\r\n" + jumps + "\r\n3 REM")
    has(basic(machine, "RENUM 1,1\r", 8000000), "Ready.")
    basic(machine, "NEW\r")


# A hardware-free video provider records each call in fixed RAM. This verifies
# argument parsing, nested interface calls, no partial VPUT on parse failure,
# driver removal and the otherwise independent AUTO/RENUM package.
VIDEO_MOCK = """
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    jmp done
    jmp done
    jmp done
    .byte 1, 1, 0
    .byte IFACE_PICOVGA, 1, 0
    .addr video
video:
    sta RESULTS,x
    tya
    sta RESULTS+8,x
    inc RESULTS+16,x
done:
    clc
    rts
"""


def test_video(machine, apps):
    has(basic(machine, "VCLS\r"), "?SYNTAX ERROR")
    has(basic(machine, "VPRINT 1\r"), "?SYNTAX ERROR")
    has(basic(machine, "PRINT 7\r"), "\r\n7\r\n")
    basic(machine, "BYE\r")
    xload(machine, apps.image("VGAMOCK", VIDEO_MOCK,
                              module_type=MODULE_TYPES["driver"],
                              init_address=0x8043, shutdown_address=0x8046,
                              extension_address=0x8049))
    machine.poke(RESULTS, *([0] * 24))
    machine.command("XBANK 7")
    enter(machine)
    output = basic(machine, "VCLS:VCOLOR 2,3:VCOLOR 5:VLOCATE 4+1,6:VPUT 7,8,65\r")
    assert "?" not in output, output
    assert machine.peek(RESULTS+1, 4) == [0x32, 5, 7, 65]
    assert machine.peek(RESULTS+11) == [8]
    assert machine.peek(RESULTS+16, 5) == [1, 1, 1, 2, 1]
    for statement, error in (("VCLS 1", "?SYNTAX ERROR"),
                             ("VPUT 1,2,256", "?RANGE ERROR"),
                             ("VPUT 1,2", "?SYNTAX ERROR"),
                             ("VLOCATE 40,0", "?RANGE ERROR"),
                             ("VCOLOR -1", "?RANGE ERROR"),
                             ("VPUT 1,2,1/0", "?DIV/0")):
        before = machine.peek(RESULTS+16, 5)
        has(basic(machine, statement + "\r"), error)
        assert machine.peek(RESULTS+16, 5) == before
    has(basic(machine, "10 VPUT 1,2,66\r20 PRINT 9\rRUN\r"), "\r\n9\r\n")
    assert machine.peek(RESULTS+4) == [66]
    # The host PRINT parser handles strings and expressions; serial routing
    # must be restored both on success and on a non-returning expression error.
    output = basic(machine, 'VPRINT "HELLO";2+3:PRINT 17\r')
    has(output, "\r\n17\r\n")
    assert "?" not in output and machine.peek(RESULTS+21) == [1], output
    has(basic(machine, "VPRINT 1/0\r"), "?DIV/0")
    has(basic(machine, "PRINT 18\r"), "\r\n18\r\n")
    assert machine.studio.command("status")["exram_bank"] == 7
    basic(machine, "BYE\r")
    machine.command("XDEL VGAMOCK")
    enter(machine)
    has(basic(machine, "VCLS\r"), "?SYNTAX ERROR")
    has(basic(machine, "RENUM\r"), "Ready.")


def test_third_party(machine, apps, images):
    basic(machine, "BYE\r")
    before = machine.table(), machine.states()
    for name, keywords in (("P", '1, "PRINT", 0, 0'), ("A", '1, "AUTO", 0, 0'),
                           ("F", '1, "PEEK", 0, 0'), ("T", '1, "OK", 0, "THEN", 0, 0')):
        image = module(apps, name, None, keywords)
        xload(machine, image, b"?EXRAM" if name == "T" else b"?CONFLICT")
    for name, keywords in (("V", '2, "FOO", 0, 0'), ("S", '1, "AB", 0, 0'),
                           ("L", '1, "foo", 0, 0'), ("E", '1, 0, 0')):
        xload(machine, module(apps, name, None, keywords), b"?EXRAM")
    assert (machine.table(), machine.states()) == before

    xload(machine, images["EXTRA"])
    xload(machine, module(apps, "DUP", None, '1, "HELLO", 0, 0'), b"?CONFLICT")
    lines = machine.command("XLIST", b"").decode().splitlines()
    assert "2 EXT 01 EXTRA" in lines, lines

    machine.command("XBANK 7")
    enter(machine)
    output = basic(machine, "10 FOR I=1 TO 3:HELLO:NEXT I\r20 SUM 100+I, 1000\rRUN\r")
    assert output.count("HI\r\n") == 3 and "?" not in output, output
    assert machine.peek(RESULTS, 2) == [1104 & 255, 1104 >> 8]
    has(basic(machine, "HELLO:PRINT 5\r"), "HI\r\n5\r\n")
    has(basic(machine, "HELLOX=1\r"), "?SYNTAX ERROR")
    for command, error in (("BOOM", "?RANGE ERROR"), ("SUM 1", "?SYNTAX ERROR"),
                           ("SUM 1/0,1", "?DIV/0"), ("SUM )", "?SYNTAX ERROR")):
        has(basic(machine, command + "\r"), error)
        has(basic(machine, "HELLO\r"), "HI\r\n")
    basic(machine, "NEST\r")
    assert machine.peek(RESULTS + 2) == [1]
    assert machine.studio.command("status")["exram_bank"] == 7
    for _ in range(3):
        basic(machine, "RUN\r")

    # The hook replaces the prompt until ESC, NEW or a new BASIC session.
    output = basic(machine, "HOOKON\rPRINT 7\r")
    has(output, ">PRINT 7\r\n7\r\n>")
    assert output.endswith(">") and not output.endswith("BASIC> "), output
    assert basic(machine, "\x1b").endswith("BASIC> ")
    assert basic(machine, "HOOKON\rNEW\r").endswith("BASIC> ")
    basic(machine, "HOOKON\rBYE\r")
    machine.command("XDEL EXTRA")          # no stale busy state after errors
    enter(machine)
    has(basic(machine, "HELLO\r"), "?SYNTAX ERROR")

    # BASICEXT and another package side by side; removal and reload.
    basic(machine, "BYE\r")
    xload(machine, images["EXTRA"])
    enter(machine)
    has(basic(machine, "10 HELLO\r20 GOTO 10\rRENUM 100\r"), "Ready.")
    assert listing(machine) == "100 HELLO\r\n110 GOTO 100\r\n"
    basic(machine, "BYE\r")
    machine.command("XDEL BASICEXT")
    enter(machine)
    has(basic(machine, "AUTO\r"), "?SYNTAX ERROR")
    has(basic(machine, "HELLO\r"), "HI\r\n")
    basic(machine, "BYE\r")
    xload(machine, images["BASICEXT"])


def test_resets(machine):
    machine.finish(machine.send("RESET\r", 1000000))        # keeps modules
    enter(machine)
    has(basic(machine, "10 HELLO\rRENUM 20\r"), "Ready.")
    assert listing(machine) == "20 HELLO\r\n"
    basic(machine, "BYE\r")
    machine.studio.command("reset")
    machine.finish()
    lines = machine.command("XLIST", b"NO P65")
    assert machine.states() == [0] * 8, lines
    enter(machine)
    has(basic(machine, "AUTO\r"), "?SYNTAX ERROR")
    basic(machine, "BYE\r")


def test_no_exram(cli, rom, map_path, listing_path):
    machine = Resident(cli, rom, map_path, listing_path, exram=False)
    try:
        enter(machine)
        has(basic(machine, "AUTO\r"), "?SYNTAX ERROR")
        has(basic(machine, "10 PRINT 2\rRUN\r"), "\r\n2\r\n")
    finally:
        machine.studio.close()


def run(cli, rom, map_path, listing_path):
    with tempfile.TemporaryDirectory() as work:
        build(Path(work) / "examples")
        images = {path.stem: path.read_bytes()
                  for path in (Path(work) / "examples").glob("*.P65")}
        apps = Apps(work)
        images["EXTRA"] = module(apps, "EXTRA", ".macpack longbranch\n" + EXTRA)
        for banks in (32, 8):
            machine = Resident(cli, rom, map_path, listing_path, banks=banks)
            try:
                test_without_extension(machine, images)
                for test in (test_auto, test_renum, test_capacity):
                    test(machine)
                    print(f"  {test.__name__} ({banks} banks)", flush=True)
                test_video(machine, apps)
                test_third_party(machine, apps, images)
                test_resets(machine)
            finally:
                machine.studio.close()
        test_no_exram(cli, rom, map_path, listing_path)
    print("BASIC extensions OK (32, 8, 0 banks)")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True)
    parser.add_argument("--rom", required=True)
    parser.add_argument("--map", required=True, type=Path)
    parser.add_argument("--listing", required=True, type=Path)
    args = parser.parse_args()
    run(args.cli, args.rom, args.map, args.listing)
