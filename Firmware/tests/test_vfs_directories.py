"""SD directory mutation, shell CWD, and bounded boot scripts."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from test_external_shell import BootMachine
from test_vfs import PATH
from test_vfs_write import read_back

def directory(m, op, path, flags=0):
    m.poke(PATH,path.encode()+b"\0")
    m.request(path=PATH,flags=flags)
    return m.call(op)

def test(cli,rom,examples):
    with TemporaryDirectory() as d:
        path=Path(d)/"autoexec.bat"
        path.write_bytes(b"# boot\r\nXLOAD SD:/HELLO.P65\r\nXRUN HELLO\r\n")
        m=BootMachine(cli,rom,banks=8,sd=True)
        try:
            for n in ("SHELL","HELLO"):
                m.command(f"sd-import-p65 /{n}.P65 {(examples/(n+'.P65')).resolve()}")
            m.command(f"sd-import /AUTOEXEC.BAT {path}")
            result=m.until_prompt(b"")
            assert b"AUTOEXEC.BAT" in result and b"HELLO FROM P65" in result,result
            m.shell("PWD",b"RAM:/")
            assert directory(m,16,"SD:/DIRECTORY")== (0,0)
            assert directory(m,16,"SD:/DIRECTORY")== (6,1)
            assert directory(m,16,"SD:/",1)==(1,1)
            assert directory(m,16,"RAM:/DIR")== (10,1)
            m.shell("CD SD:/DIRECTORY",b"SD:/DIRECTORY")
            m.shell("MKDIR CHILD",b"Done.")
            m.shell("CD CHILD",b"SD:/DIRECTORY/CHILD")
            m.shell("COPY SD:/HELLO.P65 HELLO.P65",b"?VFS 04") # same SD session is intentionally not concurrent
            m.shell("COPY SD:/HELLO.P65 RAM:/HELLO",b"Copied.")
            m.shell("COPY RAM:/HELLO HELLO.P65",b"Copied.")
            m.shell("DIR",b"HELLO.P65")
            m.shell("STAT ./HELLO.P65",b"HELLO.P65")
            m.shell("XLOAD HELLO.P65",b"EXRAM OK")
            m.shell("XRUN ./HELLO.P65",b"HELLO FROM P65")
            m.shell("CD ..",b"SD:/DIRECTORY")
            assert directory(m,17,"SD:/DIRECTORY/CHILD")[1]
            assert directory(m,17,"SD:/DIRECTORY/CHILD/HELLO.P65")[1]
            read_back(m,"SD:/DIRECTORY/CHILD/HELLO.P65",(examples/"HELLO.P65").read_bytes())
            m.shell("DEL CHILD/HELLO.P65",b"Deleted.")
            m.shell("RMDIR CHILD",b"Done.")
            m.shell("CD /",b"SD:/")
            m.shell("RMDIR DIRECTORY",b"Done.")
            assert directory(m,17,"SD:/")[1]
            m.shell("CD /NOTFOUND",b"?VFS 05")
            m.shell("PWD",b"SD:/")
            print("VFS DIRECTORIES AND AUTOEXEC PASS")
        finally:
            m.close()

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for arg in ("cli","rom","examples"):
        p.add_argument("--"+arg,type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
