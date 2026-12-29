"""The shell's terminal export is callable across banks without changing ROM."""
import argparse
from pathlib import Path
from test_external_shell import BootMachine

def test(cli, rom, examples):
    m = BootMachine(cli, rom, banks=8, sd=True)
    try:
        for name in ("SHELL", "TERMTEST"):
            m.command(f"sd-import-p65 /{name}.P65 {(examples/(name+'.P65')).resolve()}")
        m.until_prompt(b"")
        bank = m.bank()
        m.shell("XLOAD SD:/TERMTEST.P65", b"EXRAM OK")
        out = m.send("XRUN TERMTEST\r", 1000000)
        expected = (b"\x1b[?1049h\x1b[0m\x1b[?25h", b"\x1b[2J\x1b[H", b"\x1b[?25l",
                    b"\x1b[5;10H", b"\x1b[37;44m", b"\x1b[7m",
                    b"P65 TERMINAL SERVICE", b"\x1b[7;1H\x1b[2K")
        for seq in expected:
            assert seq in out, (seq, out)
        # Each sequence is sent separately (also tests ESC timeout and recovery).
        for seq, key in [(b"a",0x61), (b"\x7f",8), (b"\x1b[A",0x80),
                         (b"\x1bOB",0x81), (b"\x1b[C",0x82),
                         (b"\x1b[D",0x83), (b"\x1b[H",0x84),
                         (b"\x1b[4~",0x85),(b"\x1b[2~",0x86),
                         (b"\x1b[3~",0x87),(b"\x1b[5~",0x88),
                         (b"\x1b[6~",0x89), (b"\x1bOP",0x90),
                         (b"\x1b[15~",0x94), (b"\x1b[24~",0x9b)]:
            out = m.send(seq, 1000000)
            assert f"KEY {key:02X}".encode() in out, (seq, out)
        assert b"UNKNOWN KEY" in m.send(b"\x1b[1;5A", 1000000)
        assert b"KEY 7A" in m.send(b"z", 1000000)
        out = m.until_prompt(b"\x1b")
        assert b"TERMTEST PASS" in out and b"\x1b[0m\x1b[?25h\x1b[?1049l" in out, out
        assert m.bank() == bank
        # The provider is callable from unbanked app RAM too. Error without
        # emitting screen escape or reading the caller's hidden bank.
        def call(op,a,y):
            code = bytes((0xA9,a,0xA0,y,0xA2,op,0x20,0xA8,0xFF,0x21,1,
                          0x8D,0,0x19,0x08,0x68,0x8D,1,0x19,0x60))
            m.go(code)
            v,p = m.read(0x1900,2)
            return v,p&1
        for op,a,y in ((2,80,0),(2,0,24),(3,8,0),(5,2,0),(6,0,0x80),(13,0,0)):
            assert call(op,a,y)==(1,1)
        m.poke(0x1a00,b"BAD\x1bTEXT\0")
        assert call(6,0,0x1a)==(1,1)
        m.poke(0x7dff,b"A")
        assert call(6,0xff,0x7d)==(1,1)
        assert call(8,0,0)==(80,0)
        # The shell's CRC remains stable and its export works after the app.
        m.shell("XSAVE SHELL SD:/BACKUP.P65",b"P65 saved.")
        m.shell("XDEL TERMTEST",b"EXRAM OK")
        print("SHELL TERMINAL API + KEY DECODER PASS")
    finally:
        m.close()

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for arg in ("cli","rom","examples"):
        p.add_argument("--"+arg,type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
