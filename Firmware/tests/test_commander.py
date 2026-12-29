"""P65CMD exercises the public shell terminal and VFS across real CPU/banks."""
import argparse
import re
from pathlib import Path
from tempfile import TemporaryDirectory
from test_external_shell import BootMachine
from test_vfs_write import read_back
from test_fat12 import floppy, load

class Screen:
    """Small test-only renderer for the emitted 80x24 ANSI subset."""
    def __init__(self):
        self.rows = [[" "] * 80 for _ in range(24)]
        self.x = self.y = 0
        self.pending = b""
        self.active = False
        self.wrap = False

    def feed(self, data):
        data = self.pending + data
        self.pending = b""
        while data:
            if data[0] == 27:
                m = re.match(rb"\x1b\[([0-9;?]*)([@-~])", data)
                if not m:
                    self.pending = data
                    return
                args, action = m[1], m[2]
                data = data[m.end():]
                if args == b"?1049":
                    self.active = action == b"h"
                elif action == b"H":
                    a = [int(x or b"1") for x in args.split(b";")]
                    self.y = a[0] - 1
                    self.x = a[1] - 1 if len(a) > 1 else 0
                    self.wrap = False
                elif action == b"J":
                    self.rows = [[" "] * 80 for _ in range(24)]
                elif action == b"K":
                    self.rows[self.y] = [" "] * 80
                continue
            c, data = data[0], data[1:]
            if not self.active:
                continue
            if c == 13:
                self.x = 0
                self.wrap = False
            elif c == 10:
                self.y = min(23, self.y + 1)
                self.wrap = False
            elif 32 <= c < 127:
                if self.wrap:
                    self.x = 0
                    self.y = min(23, self.y + 1)
                    self.wrap = False
                self.rows[self.y][self.x] = chr(c)
                if self.x == 79:
                    self.wrap = True
                else:
                    self.x += 1

    def row(self, y):
        return "".join(self.rows[y])

    def panel(self, p):
        start = p * 40
        return [self.row(y)[start:start+39] for y in range(3,19)]

    def selection(self, p):
        return next(i for i, v in enumerate(self.panel(p)) if v.startswith(">"))

    def entry(self, p, name):
        return next(i for i, v in enumerate(self.panel(p)) if v[4:29].strip() == name)

F2 = b"\x1bOQ"
F3 = b"\x1bOR"
F4 = b"\x1bOS"
F11 = b"\x1b[23~"
F12 = b"\x1b[24~"
F5 = b"\x1b[15~"
F6 = b"\x1b[17~"
F7 = b"\x1b[18~"
F8 = b"\x1b[19~"
F9 = b"\x1b[20~"
F10 = b"\x1b[21~"
DOWN = b"\x1b[B"
UP = b"\x1b[A"

def test(cli, rom, examples):
    with TemporaryDirectory() as temp:
        data = bytes((n * 17 + 3) & 255 for n in range(1500))
        file = Path(temp)/"DATA.BIN"
        file.write_bytes(data)
        big = Path(temp)/"BIG.BIN"
        big_data = bytes((n * 7 + 11) & 255 for n in range(33001))
        big.write_bytes(big_data)
        text_file = Path(temp)/"EDIT.TXT"
        text_file.write_bytes(b"abc\r\ndef\n")
        m = BootMachine(cli, rom, banks=8, sd=True)
        s = Screen()
        try:
            for name in ("SHELL", "P65CMD", "HELLO"):
                m.command(f"sd-import-p65 /{name}.P65 {(examples/(name+'.P65')).resolve()}")
            m.command(f"sd-import /DATA.BIN {file}")
            m.command(f"sd-import /BIG.BIN {big}")
            m.command(f"sd-import /EDIT.TXT {text_file}")
            m.until_prompt(b"")
            m.shell("XLOAD SD:/P65CMD.P65", b"EXRAM OK")
            bank = m.bank()

            def send(key, steps=5000000):
                out = m.send(key, steps)
                s.feed(out)
                return out

            def wait_text(text, row=21):
                for _ in range(12):
                    if text in s.row(row):
                        return
                    s.feed(m.output(3000000))
                raise AssertionError((text, [s.row(y) for y in range(24)]))

            def choose(pane,name):
                to = s.entry(pane,name)
                current = s.selection(pane)
                for _ in range(abs(to-current)):
                    out = send(DOWN if to>current else UP, 1200000)
                    assert b"\x1b[2J" not in out, "selection should not redraw full screen"
                assert s.selection(pane)==to

            send("XRUN P65CMD\r")
            wait_text("Ready")
            assert "P65 COMMANDER" in s.row(0)
            assert "SD:/" in s.row(1) and "RAM:/" in s.row(1)
            vga = bytes.fromhex(m.command("video")["characters_hex"])
            assert b"P65 COMMANDER" in vga[:40],vga[:80]
            assert b"SD:/" in vga[40:80],vga[40:80]
            send(b"\t")
            vga = bytes.fromhex(m.command("video")["characters_hex"])
            assert b"RAM:/" in vga[40:80],vga[40:80]
            send(b"\t")
            send(F12)  # disable mirror while exercising serial-only input/render
            choose(0,"EDIT.TXT")
            send(F3)
            wait_text("abc",2)
            send(b"h")
            wait_text("61 62 63",2)
            send(b"\x1b")
            wait_text("Done.")
            choose(0,"EDIT.TXT")
            send(F4)
            wait_text("abc",2)
            send(b"Z")
            wait_text("Zabc",2)
            send(b"\x1b[C")
            send(b"\x7f")
            wait_text("Zbc",2)
            send(F2)
            wait_text("Save changes")
            send(b"y")
            wait_text("Done.")
            choose(0,"DATA.BIN")
            send(F5)
            wait_text("Copy selected")
            send(b"y",10000000)
            wait_text("Done.")
            assert s.entry(1,"DATA.BIN") >= 0
            choose(0,"DATA.BIN")
            send(F5)
            send(b"y")
            wait_text("already exists")
            send(b"n")
            wait_text("Cancelled")
            choose(0,"DATA.BIN")
            send(F5)
            send(b"y")
            wait_text("already exists")
            send(b"y")
            wait_text("Done.")
            send(b"\t")
            choose(1,"DATA.BIN")
            send(F6)
            wait_text("New basename")
            send(b"NEW.BIN")
            send(b"\r")
            wait_text("Done.")
            assert s.entry(1,"NEW.BIN") >= 0
            choose(1,"NEW.BIN")
            send(F8)
            send(b"n")
            wait_text("Cancelled")
            assert s.entry(1,"NEW.BIN") >= 0
            send(F2)
            assert "FD0:/" in s.row(1) and "VFS 02" in s.row(19)
            send(F2)
            assert "SD:/" in s.row(1)
            send(F7)
            wait_text("New directory")
            send(b"BOX")
            send(b"\r")
            wait_text("Done.")
            choose(1,"BOX")
            send(b"\r")
            assert "SD:/BOX" in s.row(1)
            send(b"\t")
            choose(0,"DATA.BIN")
            send(F5)
            send(b"y",10000000)
            wait_text("Done.")
            assert s.entry(1,"DATA.BIN") >= 0
            choose(0,"BIG.BIN")
            send(F5)
            send(b"y",10000000)
            wait_text("Done.")
            assert s.entry(1,"BIG.BIN") >= 0
            send(b"\t")
            send(b"\x08")
            assert "SD:/" in s.row(1) and "SD:/BOX" not in s.row(1)
            choose(1,"BOX")
            send(F8)
            send(b"y")
            wait_text("VFS error")  # nonempty directory cannot be removed
            assert s.entry(1,"BOX") >= 0
            # New target folder, then recursively copy BOX into it.
            send(F7)
            wait_text("New directory")
            send(b"DEST")
            send(b"\r")
            wait_text("Done.")
            choose(1,"DEST")
            send(b"\r")
            send(b"\t")
            choose(0,"BOX")
            send(F5)
            wait_text("Copy directory")
            send(b"y",10000000)
            wait_text("Done.")
            assert s.entry(1,"BOX") >= 0
            # Batch copy selected files into DEST, with per-file confirmation.
            choose(0,"EDIT.TXT")
            send(b" ")
            choose(0,"HELLO.P65")
            send(b" ")
            send(F5)
            wait_text("Copy selected")
            send(b"y",10000000)
            wait_text("Copy selected")
            send(b"y",10000000)
            wait_text("Done.")
            assert s.entry(1,"EDIT.TXT") >= 0 and s.entry(1,"HELLO.P65") >= 0
            m.until_prompt(b"\x1b")
            assert m.bank()==bank
            read_back(m,"SD:/EDIT.TXT",b"Zbc\r\ndef\n")
            read_back(m,"SD:/DEST/BOX/DATA.BIN",data)
            read_back(m,"SD:/DEST/EDIT.TXT",b"Zbc\r\ndef\n")
            read_back(m,"SD:/DEST/HELLO.P65",(examples/"HELLO.P65").read_bytes())
            read_back(m,"RAM:/NEW.BIN",data)
            read_back(m,"SD:/BOX/DATA.BIN",data)
            fd = m.open("SD:/BOX/BIG.BIN")
            assert fd >= 3
            for i in range(0,len(big_data),512):
                assert m.read_file(fd,512)==(0,big_data[i:i+512])
            assert m.read_file(fd,1)==(0,b"")
            assert m.close_fd(fd)==0
            m.shell("XSAVE P65CMD SD:/BACKUP.P65",b"P65 saved.")
            # With an actual FAT12 provider, copy onto and off the floppy.
            disk = Path(temp)/"disk.img"
            disk.write_bytes(floppy(data))
            m.command("fdc on")
            m.command(f"fdc insert {disk}")
            for name in ("FDC", "FAT12"):
                load(m,(examples/(name+".P65")).read_bytes())
            s = Screen()
            send("XRUN P65CMD\r")
            wait_text("Ready")
            send(F12)
            send(b"\t")
            choose(1,"NEW.BIN")
            send(F8)
            send(b"y")
            wait_text("Done.")
            assert not any("NEW.BIN" in line for line in s.panel(1))
            send(F2,10000000)
            assert "FD0:/" in s.row(1)
            choose(1,"VFSFIX.BIN")
            send(F5)
            send(b"y",10000000)
            wait_text("Done.")
            assert s.entry(0,"VFSFIX.BIN") >= 0
            send(b"\t")
            choose(0,"DATA.BIN")
            send(F5)
            send(b"y",10000000)
            wait_text("Done.")
            assert s.entry(1,"DATA.BIN") >= 0
            m.until_prompt(F10)
            read_back(m,"FD0:/DATA.BIN",data)
            read_back(m,"SD:/VFSFIX.BIN",data)
            assert m.open("RAM:/NEW.BIN") == -5
            # Move between different providers, then verify both sides.
            s = Screen()
            send("XRUN P65CMD\r")
            wait_text("Ready")
            send(F12)
            choose(0,"EDIT.TXT")
            send(F11)
            wait_text("Move selected")
            send(b"y",10000000)
            wait_text("Done.")
            m.until_prompt(F10)
            read_back(m,"RAM:/EDIT.TXT",b"Zbc\r\ndef\n")
            assert m.open("SD:/EDIT.TXT") == -5

            # More than a page: navigate into the next page, then back.
            for i in range(18):
                m.command(f"sd-import /P{i:02}.BIN {file}")
            s = Screen()
            send("XRUN P65CMD\r")
            wait_text("Ready")
            send(b"\x1b[6~")
            assert "0010" in s.row(19)
            send(b"\x1b[5~")
            assert "0000" in s.row(19)
            choose(0,"HELLO.P65")
            out = m.until_prompt(b"\r")
            assert b"HELLO FROM P65" in out, out
            assert m.bank()==bank
            print("P65 COMMANDER VFS + ANSI PASS")
        finally:
            m.close()

def test_text80(cli, rom, examples):
    m = BootMachine(cli, rom, banks=8, sd=True)
    s = Screen()
    try:
        m.command("text80")
        for name in ("SHELL", "P65CMD"):
            m.command(f"sd-import-p65 /{name}.P65 {(examples/(name+'.P65')).resolve()}")
        m.until_prompt(b"")
        m.shell("XLOAD SD:/P65CMD.P65", b"EXRAM OK")
        s.feed(m.send("XRUN P65CMD\r", 5000000))
        for _ in range(12):
            if "Ready" in s.row(21):
                break
            s.feed(m.output(3000000))
        assert "Ready" in s.row(21)
        def video():
            v = m.command("video")
            return v["width"], bytes.fromhex(v["characters_hex"])
        width, v = video()
        assert width == 80 and len(v) == 2000, (width, len(v))
        assert b"SD:/" in v[80:120] and b"RAM:/" in v[120:160], v[80:160]
        m.send(F12, 3000000)
        assert video()[0] == 40
        m.send(F12, 5000000)
        width, v = video()
        assert width == 80 and b"RAM:/" in v[120:160]
        m.until_prompt(F10)
        assert video()[0] == 40
        print("P65 COMMANDER NATIVE TEXT80 + MODE RESTORE PASS")
    finally:
        m.close()

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for arg in ("cli","rom","examples"):
        p.add_argument("--"+arg,type=Path,required=True)
    a=p.parse_args()
    test_text80(a.cli,a.rom,a.examples)
    test(a.cli,a.rom,a.examples)
