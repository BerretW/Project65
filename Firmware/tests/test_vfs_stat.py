"""STAT is a handle-free VFS metadata operation using the READDIR record."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from test_external_shell import BootMachine
from test_vfs import PATH, BUFFER, REQUEST
from test_vfs_fatwrite import put
from test_fat12 import floppy, load

STAT = 7
RECORD = 102

def stat(m, path, count=RECORD, buffer=BUFFER, flags=0):
    m.poke(PATH, path.encode("ascii") + b"\0")
    m.request(fd=0xee, flags=flags, path=PATH, buffer=buffer, count=count)
    a, c = m.call(STAT)
    assert bool(a) == bool(c), (a,c)
    assert m.read(REQUEST,1)==b'\xee', "STAT allocated an FD"
    if c:
        assert m.done() == 0, (path,a,m.done())
        return a,None
    assert m.done() == RECORD, (path,m.done())
    data=m.read(buffer,RECORD)
    n=data[1]
    assert n<=95 and data[6+n]==0
    return 0,(data[6:6+n].decode('ascii'),data[0],int.from_bytes(data[2:6],'little'))

def test(cli, rom, examples):
    m=BootMachine(cli,rom,banks=8,sd=True)
    try:
        for name in ('SHELL','HELLO'):
            m.command(f'sd-import-p65 /{name}.P65 {(examples/(name+".P65")).resolve()}')
        m.until_prompt(b'')
        bank=m.bank()
        size=(examples/'HELLO.P65').stat().st_size
        assert stat(m,'SD:/HELLO.P65')==(0,('HELLO.P65',0,size))
        assert stat(m,'SD:/')==(0,('',1,0))
        assert stat(m,'SD:/MISSING.P65')==(5,None)
        assert stat(m,'SD:/HELLO.P65',count=101)==(1,None)
        assert stat(m,'SD:/HELLO.P65',buffer=0x7fff)==(1,None)
        assert stat(m,'SD:/HELLO.P65',buffer=0x7f9a)==(0,('HELLO.P65',0,size))
        assert stat(m,'SD:/HELLO.P65',flags=1)==(1,None)
        fd=m.open('SD:/HELLO.P65')
        assert stat(m,'SD:/HELLO.P65')==(4,None)
        assert m.close_fd(fd)==0
        m.shell('STAT SD:/HELLO.P65',f'F - HELLO.P65 ${size:08X}'.encode())
        m.shell('COPY SD:/HELLO.P65 RAM:/HELLO',b'Copied.')
        assert stat(m,'RAM:/HELLO')==(0,('HELLO',0,size))
        assert stat(m,'RAM:/')==(0,('',1,0))
        assert stat(m,'RAM:/MISSING')==(5,None)
        put(m,'RAM:/EMPTY',b'')
        assert stat(m,'RAM:/EMPTY')==(0,('EMPTY',0,0))
        assert stat(m,'IDE0:/UNKNOWN')==(2,None)
        with TemporaryDirectory() as d:
            path=Path(d)/'disk.img'
            image=floppy(b'Z'*1000)
            image[20*512+11] |= 1  # VFSFIX.BIN read-only attribute
            path.write_bytes(image)
            m.command('fdc on')
            m.command(f'fdc insert {path}')
            for name in ('FDC','FAT12'):
                load(m,(examples/(name+'.P65')).read_bytes())
            assert stat(m,'FD0:/VFSFIX.BIN')==(0,('VFSFIX.BIN',2,1000))
            assert stat(m,'FD0:/')==(0,('',1,0))
            assert stat(m,'FD0:/SUBDIR')==(0,('SUBDIR',1,0))
            assert stat(m,'FD0:/MISSING.P65')==(5,None)
            put(m,'FD0:/LONGFILENAME.BIN',b'12345')
            assert stat(m,'FD0:/LONGFILENAME.BIN')==(0,('LONGFILENAME.BIN',0,5))
            m.command(f'fdc save {path}')
            raw=path.read_bytes()[19*512:33*512]
            aliases=[raw[i:i+11] for i in range(0,len(raw),32) if raw[i:i+4]==b'P65~' and raw[i+11]!=15]
            assert len(aliases)==1, aliases
            alias=aliases[0]
            short='FD0:/'+alias[:8].decode().rstrip()+'.'+alias[8:].decode().rstrip()
            assert stat(m,short)==(0,('LONGFILENAME.BIN',0,5))
            fd=m.open('FD0:/LONGFILENAME.BIN')
            assert stat(m,'FD0:/LONGFILENAME.BIN')==(4,None)
            assert m.close_fd(fd)==0
            m.shell('STAT FD0:/LONGFILENAME.BIN',b'F - LONGFILENAME.BIN $00000005')
            m.command('fdc eject')
            assert stat(m,'FD0:/')==(3,None)
        assert m.bank()==bank
        print('VFS STAT SD/RAM/FAT12 PASS')
    finally:
        m.close()

if __name__ == '__main__':
    parser=argparse.ArgumentParser()
    for arg in ('cli','rom','examples'):
        parser.add_argument('--'+arg,type=Path,required=True)
    a=parser.parse_args()
    test(a.cli,a.rom,a.examples)
