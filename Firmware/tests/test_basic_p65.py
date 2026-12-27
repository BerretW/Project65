"""Foreground interpreter, public storage calls and bank lifecycle.

The experimental external BASIC firmware is tested separately from the legacy
ROM profiles. The same application must also run on an existing profile C ROM.
"""
import argparse
from pathlib import Path

from test_p65 import Studio, send_image
from test_vfs import Machine, save


def command(machine, line, expected=b"", steps=1800000):
    data = machine.send(line + "\r", steps)
    assert expected in data, (line, data)
    return data


def serial_test(cli, rom, examples, external):
    m = Studio(cli, rom)
    try:
        assert b"AppartusOS" in m.output(500000)
        if external:
            command(m, "BASIC", b"?NO SUCH P65")
        send_image(m, (examples / "HELLO.P65").read_bytes())
        send_image(m, (examples / "BASIC.P65").read_bytes())
        hello_before = m.command("read-bank 0 8000 64")["hex"]
        command(m, "XBANK 7", b"EXRAM OK")
        start = "BASIC" if external else "XRUN BASIC"
        command(m, start, b"P65 BASIC v1.5 (P65)")
        assert m.command("status")["exram_bank"] == 1
        command(m, "PRINT 2+3*4", b"\r\n14\r\n")
        command(m, "PRINT 1/0", b"?DIV/0")
        command(m, "POKE $C080,0", b"?RANGE ERROR")
        command(m, "POKE $8040,0", b"?RANGE ERROR")
        command(m, "PRINT 7", b"\r\n7\r\n")
        command(m, "AUTO 10,10", b"10 ")
        command(m, 'PRINT "AUTO"', b"20 ")
        command(m, "GOTO 40", b"30 ")
        command(m, "REM SKIP", b"40 ")
        command(m, "END", b"50 ")
        assert b"BASIC>" in m.send("\x1b", 1000000)
        command(m, "RENUM 100,20", b"Ready.")
        command(m, "LIST", b'100 PRINT "AUTO"\r\n120 GOTO 160\r\n140 REM SKIP\r\n160 END')
        command(m, 'SAVE "RAM:/TEST"', b"Saved.")
        command(m, "NEW", b"OK")
        command(m, "LOAD TEST", b"Loaded.")
        command(m, "RUN", b"\r\nAUTO\r\nReady.")
        command(m, "LOAD MISSING", b"?FILE ERROR")
        command(m, "LIST", b"120 GOTO 160")
        command(m, 'SAVE "FD0:/BAD"', b"?VFS 02" if external else b"?VFS OPERATION NOT SUPPORTED")
        command(m, 'LOAD "SD:/MISSING.BAS"', b"?SD ERROR")
        if not external:
            command(m, 'SDSAVE "/A.BAS"', b"?VFS OPERATION NOT SUPPORTED")
        command(m, "BYE", b"EXRAM OK")
        assert m.command("status")["exram_bank"] == 7
        assert m.command("read-bank 0 8000 64")["hex"] == hello_before
        command(m, "XRUN HELLO", b"HELLO FROM P65")
        command(m, start, b"BASIC>")
        assert b"100 PRINT" not in command(m, "LIST", b"BASIC>")
        command(m, "LOAD TEST", b"Loaded.")
        command(m, "BYE", b"EXRAM OK")
        command(m, "XDEL BASIC", b"EXRAM OK")
        assert b"BASIC" not in command(m, "XLIST", b"HELLO").split(b"XLIST\r\n")[1]
        command(m, "XDEL ALL", b"EXRAM OK")
        command(m, "XLIST", b"NO P65")
        # RAMDisk content survives removing the application.
        command(m, "DIR", b"TEST")
    finally:
        m.close()


def sd_test(cli, rom, examples, external):
    m = Machine(cli, rom, sd=True)
    try:
        m.command(f"sd-import-p65 /BASIC.P65 {examples / 'BASIC.P65'}")
        if external:
            # The old extension ABI is intentionally rejected until the
            # external interpreter has a bank-safe callback bridge.
            m.command(f"sd-import-p65 /BASICEXT.P65 {examples / 'BASICEXT.P65'}")
            before = m.shell("XMAP")
            m.shell("XLOAD SD:/BASICEXT.P65", b"?EXRAM/P65 ERROR")
            assert m.shell("XMAP") == before
            m.shell("XLIST", b"NO P65")
        m.shell("XLOAD SD:/BASIC.P65", b"APP")
        m.shell("XRUN BASIC", b"BASIC>")
        # Larger than a PicoVGA 128-byte packet, includes exact line text.
        lines = [f'{i} REM {"X" * 50} {i}' for i in range(10, 410, 10)]
        lines += ['500 PRINT "SD PASSED"', "510 END"]
        for line in lines:
            command(m, line, b"BASIC>")
        if external:
            command(m, 'SAVE "SD:/TEST.BAS"', b"Saved to SD.")
            command(m, 'SDSAVE "/TEST.BAS"', b"File exists.")
            command(m, "N", b"Cancelled.")
            command(m, 'SDSAVE "/TEST.BAS"', b"File exists.")
            command(m, "Y", b"Saved to SD.")
            command(m, "NEW", b"OK")
            command(m, 'LOAD "SD:/TEST.BAS"', b"Loaded from SD.")
            expected = "\r\n".join(lines).encode()
            assert expected in command(m, "LIST", b"BASIC>", 5000000)
            command(m, "RUN", b"SD PASSED")
            command(m, 'SDLOAD "/ABSENT.BAS"', b"?SD ERROR")
            assert expected in command(m, "LIST", b"BASIC>", 5000000)
            command(m, "BYE", b"EXRAM OK")
            fd = m.open("SD:/TEST.BAS")
            assert fd >= 3, fd
            error, data = m.read_file(fd, 4096)
            assert error == 0 and data == expected + b"\r\n", (error, len(data))
            assert m.close_fd(fd) == 0
            # A corrupt file must not replace the valid program.
            save(m, "BAD", b"\x00\x00\x01")
            m.shell("BASIC", b"BASIC>")
            command(m, 'SDLOAD "/TEST.BAS"', b"Loaded from SD.")
            command(m, "LOAD BAD", b"?BAD FILE")
            assert expected in command(m, "LIST", b"BASIC>", 5000000)
            command(m, "BYE", b"EXRAM OK")
        else:
            command(m, 'SDSAVE "/TEST.BAS"', b"?VFS OPERATION NOT SUPPORTED")
            command(m, "BYE", b"EXRAM OK")
        m.shell("XDEL BASIC", b"EXRAM OK")
    finally:
        m.close()


def no_card(cli, rom):
    m = Studio(cli, rom, exram=False)
    try:
        assert b"AppartusOS" in m.output(500000)
        command(m, "BASIC", b"?NO SUCH P65")
        command(m, "VER", b"AppartusOS")
        command(m, "XMAP", b"EXRAM")
    finally:
        m.close()


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--cli", type=Path, required=True)
    p.add_argument("--rom", type=Path, required=True)
    p.add_argument("--examples", type=Path, required=True)
    p.add_argument("--external", action="store_true")
    args = p.parse_args()
    serial_test(args.cli, args.rom, args.examples, args.external)
    sd_test(args.cli, args.rom, args.examples, args.external)
    if args.external:
        no_card(args.cli, args.rom)
    print("BASIC.P65 acceptance passed.")
