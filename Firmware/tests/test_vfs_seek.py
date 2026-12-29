"""Profile F: absolute read-only seeks through RAM, SD and fragmented FAT12."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from test_vfs import REQUEST, INVALID, BADF
from test_fat12 import floppy, load
from test_vfs_fatwrite import put
from test_external_shell import BootMachine
from test_basic_vfs import floppy_command

def seek(m, fd, pos, *, irq_off=False, flags=0):
    m.request(fd=fd, flags=flags)
    m.poke(REQUEST+10,pos.to_bytes(4,"little"))
    result=m.call(4,irq_off=irq_off)
    assert m.done()==0, result
    return result

def exercise(m, path, payload):
    fd=m.open(path)
    assert fd>=3,(path,fd)
    assert m.read_file(fd,3)==(0,payload[:3])
    for pos in (129, 511, 512, 1025, len(payload)-1, len(payload), 0):
        assert seek(m,fd,pos,irq_off=True)==(0,0),(path,pos)
        assert m.read_file(fd,17)==(0,payload[pos:pos+17]),(path,pos)
    assert seek(m,fd,0,flags=1)==(INVALID,1)
    assert seek(m,fd,len(payload)+1)==(INVALID,1)
    assert seek(m,fd,0xffffffff)==(INVALID,1)
    assert m.read_file(fd,4)==(0,payload[17:21]),path
    assert m.close_fd(fd)==0
    assert seek(m,fd,0)==(BADF,1)

def test(cli,rom,examples):
    m=BootMachine(cli,rom,banks=8,sd=True)
    with TemporaryDirectory() as d:
        work=Path(d)
        payload=bytes(((i*13+5)^(i>>8))&255 for i in range(1500))
        big=payload*60
        try:
            for name in ("SHELL","BASIC"):
                m.command(f"sd-import-p65 /{name}.P65 {(examples/(name+'.P65')).resolve()}")
            m.until_prompt(b"")
            put(m,"RAM:/DATA.BIN",payload)
            path=work/"data.bin"
            path.write_bytes(payload)
            m.command(f"sd-import /DATA.BIN {path}")
            exercise(m,"RAM:/DATA.BIN",payload)
            exercise(m,"SD:/DATA.BIN",payload)
            for write_path in ("RAM:/WRITE.BIN","SD:/WRITE.BIN"):
                fd=m.open(write_path,6)
                assert fd>=3 and seek(m,fd,0)==(BADF,1)
                assert m.close_fd(fd)==0
            path.write_bytes(big)
            m.command(f"sd-import /BIG.BIN {path}")
            disk=work/"disk.img"
            disk.write_bytes(floppy(payload))
            m.command("fdc on")
            m.command(f"fdc insert {disk}")
            for name in ("FDC","FAT12"):
                load(m,(examples/(name+".P65")).read_bytes())
            exercise(m,"FD0:/VFSFIX.BIN",payload)
            fd=m.open("FD0:/WRITE.BIN",6)
            assert fd>=3 and seek(m,fd,0)==(BADF,1)
            assert m.close_fd(fd)==0
            fd=m.open("FD0:/EMPTY.BIN")
            assert seek(m,fd,0)==(0,0)
            assert seek(m,fd,1)==(INVALID,1)
            assert m.close_fd(fd)==0
            # A corrupt traversed link latches error; no data from the bad chain.
            broken=work/"broken.img"
            broken.write_bytes(floppy(payload,corrupt=341))
            m.command("fdc eject")
            m.command(f"fdc insert {broken}")
            fd=m.open("FD0:/VFSFIX.BIN")
            assert fd>=3 and seek(m,fd,512)==(12,1)
            assert m.close_fd(fd)==0
            m.command("fdc eject")
            m.command(f"fdc insert {disk}")
            m.shell("XLOAD SD:/BASIC.P65",b"BASIC")
            m.shell("BASIC",b"BASIC>")
            def cmd(line,expected=b"BASIC> "):
                return floppy_command(m,line,expected)
            cmd('OPEN 1,"RAM:/DATA.BIN"')
            cmd('OPEN 2,"SD:/BIG.BIN"')
            cmd('OPEN 3,"FD0:/VFSFIX.BIN"')
            cmd('OPEN 1,"RAM:/DATA.BIN"',b'?VFS 04')
            cmd("SEEK 1,511")
            cmd("PRINT GET(1)",f"\r\n{payload[511]}\r\n".encode())
            cmd("SEEK 2,70000")
            cmd("PRINT GET(2)",f"\r\n{big[70000]}\r\n".encode())
            cmd("SEEK 2,(4464),(1)")
            cmd("PRINT GET(2)",f"\r\n{big[70000]}\r\n".encode())
            cmd("SEEK 2,4294967296",b"?RANGE ERROR")
            cmd("SEEK 2,4294967295",b"?VFS 01")
            cmd("PRINT GET(2)",f"\r\n{big[70001]}\r\n".encode())
            cmd("SEEK 3,1024")
            cmd("PRINT GET(3)",f"\r\n{payload[1024]}\r\n".encode())
            cmd("SEEK 3,1500")
            cmd("PRINT GET(3)",b"\r\n-1\r\n")
            cmd("CLOSE 1")
            cmd("PRINT GET(1)",b"?VFS 0B")
            cmd("10 SEEK 3,0: A=GET(3): PRINT A")
            cmd("20 CLOSE 3")
            cmd("RUN",f"\r\n{payload[0]}\r\n".encode())
            m.shell("BYE",b"EXRAM OK")
            # BYE closed remaining SD channel; native session is free.
            fd=m.open("SD:/BIG.BIN")
            assert fd>=3 and m.close_fd(fd)==0
            print("VFS SEEK + BASIC PASS")
        finally:
            m.close()

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for arg in ("cli","rom","examples"):
        p.add_argument("--"+arg,type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
