"""Common directory records, shell clients and descriptor lifetimes."""
import argparse
from pathlib import Path
import tempfile
from test_vfs import Machine, BUFFER, PATH, BADF, INVALID, BUSY, save, ABORT
from test_vfs_write import CREATE, write
from test_fat12 import floppy, load

OPENDIR, READDIR, RECORD = 5,6,102

def opendir(m,path,flags=0):
    m.poke(PATH,path.encode()+b'\0')
    m.request(fd=0xee,flags=flags,path=PATH)
    a,c=m.call(OPENDIR)
    if c:
        assert m.read(0x1a00,1)==b'\xee'
        return -a
    return m.read(0x1a00,1)[0]

def readdir(m,fd,count=RECORD,buffer=BUFFER):
    m.request(fd=fd,buffer=buffer,count=count)
    a,c=m.call(READDIR)
    assert bool(a)==bool(c)
    n=m.done()
    if a or not n:
        assert n==0,(a,n)
        return a,None
    assert n==RECORD,n
    data=m.read(buffer,n)
    length=data[1]
    assert 0<length<=95
    assert data[6+length]==0
    return 0,(data[6:6+length].decode('ascii'),data[0],int.from_bytes(data[2:6],'little'))

def listing(m,path):
    fd=opendir(m,path)
    assert fd>=3,(path,fd)
    result=[]
    while True:
        a,entry=readdir(m,fd)
        assert a==0,(a,result)
        if entry is None:
            break
        result.append(entry)
    assert readdir(m,fd)==(0,None)
    assert m.close_fd(fd)==0
    return result

def test(cli,rom,examples):
    m=Machine(cli,rom,banks=8,sd=True)
    with tempfile.TemporaryDirectory() as d:
        path=Path(d)/'disk.img'
        img=floppy(b'Z'*1000)
        # Standard root entries: a regular file, empty file, subdirectory,
        # volume label and LFN slot (not directory entries returned to user).
        at=20*512+96
        img[at:at+11]=b'VOLUME     '
        img[at+11]=8
        img[at+32:at+43]=b'LFN        '
        img[at+43]=15
        img[at+64:at+75]=b'RO      BIN'
        img[at+75]=0x21
        path.write_bytes(img)
        try:
            assert listing(m,'RAM:/')==[]
            save(m,'FIRST',b'abc')
            fd=m.open('RAM:/EMPTY',CREATE)
            assert m.close_fd(fd)==0
            assert listing(m,'ram:/')==[('FIRST',0,3),('EMPTY',0,0)]
            m.shell('DIR RAM:/',b'F FIRST $00000003')
            m.shell('DIR',b'[DAT]')
            assert opendir(m,'RAM:/FIRST')==-INVALID
            assert opendir(m,'RAM:/',1)==-INVALID
            assert m.open('RAM:/')==-INVALID
            a=opendir(m,'RAM:/')
            b=opendir(m,'RAM:/')
            assert a!=b
            assert readdir(m,a,101)==(INVALID,None)
            assert readdir(m,a,102,0x7fff)==(INVALID,None)
            assert m.read_file(a,1)==(BADF,b'')
            assert write(m,a,b'x')==(BADF,0)
            assert readdir(m,a)[1][0]=='FIRST'
            assert readdir(m,b)[1][0]=='FIRST'
            fd=m.open('RAM:/FIRST')
            assert readdir(m,fd)==(BADF,None)
            assert opendir(m,'RAM:/')==-BUSY
            assert m.close_fd(fd)==0
            assert m.close_fd(a,ABORT)==0
            assert m.close_fd(b)==0
            m.command('fdc on')
            m.command(f'fdc insert {path}')
            load(m,(examples/'FDC.P65').read_bytes())
            load(m,(examples/'FAT12.P65').read_bytes())
            m.shell('XBANK 7',b'EXRAM OK')
            assert listing(m,'FD0:/')==[('VFSFIX.BIN',0,1000),('EMPTY.BIN',0,0),('SUBDIR',1,0),('RO.BIN',2,0)]
            m.shell('DIR FD0:/',b'D SUBDIR $00000000')
            fd=opendir(m,'FD0:/')
            assert fd>=3
            assert m.open('FD0:/VFSFIX.BIN')==-BUSY
            m.shell('XDEL FAT12',b'?IN USE')
            assert m.close_fd(fd,ABORT)==0
            m.command('fdc eject')
            assert opendir(m,'FD0:/')==-3
            m.command(f'fdc insert {path}')
            fd=opendir(m,'FD0:/')
            assert fd>=3
            m.command('fdc fail 19 3')
            assert readdir(m,fd)==(9,None)
            assert m.close_fd(fd,ABORT)==0
            m.command('fdc fail 0 0')
            m.shell('XDEL FAT12',b'EXRAM OK')
            m.shell('XDEL FDC',b'EXRAM OK')
            assert m.bank()==7
            # SD directory service: real metadata, shared exclusive mount.
            m.command(f'sd-import-p65 /HELLO.P65 {examples/"HELLO.P65"}')
            assert ('HELLO.P65',0,(examples/'HELLO.P65').stat().st_size) in listing(m,'SD:/')
            m.shell('DIR SD:/',b'F HELLO.P65')
            fd=opendir(m,'SD:/')
            assert fd>=3
            assert m.open('SD:/HELLO.P65')==-BUSY
            assert m.close_fd(fd,ABORT)==0
            fd=m.open('SD:/HELLO.P65')
            assert fd>=3
            assert m.close_fd(fd)==0
            assert m.bank()==7
            m.shell('SDDIR',b'F HELLO.P65')
        finally:
            m.close()
    m=Machine(cli,rom,exram=False,sd=False)
    try:
        assert listing(m,'RAM:/')==[]
        save(m,'INTERNAL',b'data')
        assert listing(m,'RAM:/')==[('INTERNAL',0,4)]
        assert opendir(m,'SD:/')==-2
    finally:
        m.close()
    print('VFS DIR PASS')

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--rom',type=Path,required=True)
    p.add_argument('--examples',type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
