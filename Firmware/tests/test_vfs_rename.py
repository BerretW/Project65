"""Handle-free, same-volume metadata rename; never overwrite or copy data."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from test_external_shell import BootMachine
from test_vfs import PATH, BUFFER, REQUEST
from test_vfs_fatwrite import put
from test_vfs_write import read_back
from test_vfs_stat import stat
from test_fat12 import floppy, load

RENAME = 9

def rename(m, source, target, flags=0, count=None, buffer=BUFFER):
    a=source.encode('ascii')+b'\0'
    b=target.encode('ascii')+b'\0'
    m.poke(PATH,a)
    if buffer==BUFFER:
        m.poke(buffer,b)
    m.request(fd=0xee,flags=flags,path=PATH,buffer=buffer,count=len(b) if count is None else count)
    result=m.call(RENAME)
    assert m.read(REQUEST,1)==b'\xee', 'RENAME allocated a descriptor'
    return result

def test(cli,rom,examples):
    m=BootMachine(cli,rom,banks=8,sd=True)
    try:
        for name in ('SHELL','HELLO'):
            m.command(f'sd-import-p65 /{name}.P65 {(examples/(name+".P65")).resolve()}')
        m.until_prompt(b'')
        bank=m.bank()
        hello=(examples/'HELLO.P65').read_bytes()
        m.shell('XMAP', b'EXRAM:')
        m.shell('DUMP 3000 3000',b'3000:')
        m.shell('DUMP C000 C001',b'?DUMP RANGE')
        m.poke(0x3000,b'\x60')
        m.shell('SAVE RAW 3000 0001',b'Saved.')
        m.shell('RUN RAW',b'Done.')
        m.shell('DEL RAW',b'Deleted.')
        assert rename(m,'SD:/HELLO.P65','SD:/SHELL.P65')==(6,1)
        assert rename(m,'SD:/HELLO.P65','RAM:/HELLO')==(1,1)
        assert rename(m,'SD:/HELLO.P65','SD:/NEW.P65',count=1)==(1,1)
        assert rename(m,'SD:/HELLO.P65','SD:/NEW.P65',buffer=0x7fff)==(1,1)
        assert rename(m,'SD:/HELLO.P65','SD:/NEW.P65',flags=1)==(1,1)
        fd=m.open('SD:/HELLO.P65')
        assert rename(m,'SD:/HELLO.P65','SD:/NEW.P65')==(4,1)
        assert m.close_fd(fd)==0
        m.shell('REN SD:/HELLO.P65 SD:/NEWLONGNAME.P65',b'Renamed.')
        assert m.open('SD:/HELLO.P65')==-5
        read_back(m,'SD:/NEWLONGNAME.P65',hello)
        m.shell('COPY SD:/NEWLONGNAME.P65 RAM:/HELLO',b'Copied.')
        put(m,'RAM:/OTHER',b'other')
        assert rename(m,'RAM:/HELLO','RAM:/OTHER')==(6,1)
        fd=m.open('RAM:/HELLO')
        assert rename(m,'RAM:/HELLO','RAM:/RENAME')==(4,1)
        assert m.close_fd(fd)==0
        m.shell('RENAME RAM:/HELLO RAM:/LONGFILENAME.P65',b'Renamed.')
        assert m.open('HELLO')==-5
        read_back(m,'RAM:/LONGFILENAME.P65',hello)
        assert rename(m,'RAM:/LONGFILENAME.P65','BARE')==(0,0)
        read_back(m,'BARE',hello)
        with TemporaryDirectory() as d:
            disk=Path(d)/'disk.img'
            data=b'Z'*1500
            initial=floppy(data)
            # VFSFIX regular file, protected empty file, subdirectory.
            initial[20*512+32+11]|=1
            disk.write_bytes(initial)
            m.command('fdc on')
            m.command(f'fdc insert {disk}')
            for name in ('FDC','FAT12'):
                load(m,(examples/(name+'.P65')).read_bytes())
            assert rename(m,'FD0:/VFSFIX.BIN','FD1:/OTHER.BIN')==(1,1)
            assert rename(m,'FD0:/VFSFIX.BIN','SD:/OTHER.BIN')==(1,1)
            assert rename(m,'FD0:/EMPTY.BIN','FD0:/OTHER.BIN')==(7,1)
            assert rename(m,'FD0:/SUBDIR','FD0:/OTHER.BIN')[1]
            assert rename(m,'FD0:/VFSFIX.BIN','FD0:/EMPTY.BIN')==(6,1)
            fd=m.open('FD0:/VFSFIX.BIN')
            assert rename(m,'FD0:/VFSFIX.BIN','FD0:/OTHER.BIN')==(4,1)
            assert m.close_fd(fd)==0
            m.shell('REN FD0:/VFSFIX.BIN FD0:/OTHER.BIN',b'Renamed.')
            read_back(m,'FD0:/OTHER.BIN',data)
            assert m.open('FD0:/VFSFIX.BIN')==-5
            m.shell('RENAME FD0:/OTHER.BIN FD0:/LONGFILENAME.BIN',b'Renamed.')
            read_back(m,'FD0:/LONGFILENAME.BIN',data)
            assert stat(m,'FD0:/LONGFILENAME.BIN')==(0,('LONGFILENAME.BIN',0,1500))
            m.command(f'fdc save {disk}')
            raw=disk.read_bytes()
            assert raw[512:19*512]==initial[512:19*512], 'rename modified FAT'
            root=raw[19*512:33*512]
            aliases=[root[i:i+11] for i in range(0,len(root),32) if root[i:i+4]==b'P65~' and root[i+11]!=15]
            assert len(aliases)==1,aliases
            alias=aliases[0]
            short='FD0:/'+alias[:8].decode().rstrip()+'.'+alias[8:].decode().rstrip()
            assert rename(m,short,'FD0:/ANOTHERLONG.BIN')==(0,0)
            assert m.open('FD0:/LONGFILENAME.BIN')==-5
            read_back(m,'FD0:/ANOTHERLONG.BIN',data)
            assert rename(m,'FD0:/ANOTHERLONG.BIN','FD0:/FINAL.BIN')==(0,0)
            read_back(m,'FD0:/FINAL.BIN',data)
            m.command(f'fdc save {disk}')
            assert disk.read_bytes()[512:19*512]==initial[512:19*512]
        assert m.bank()==bank
        print('VFS RENAME SD/RAM/FAT12 PASS')
    finally:
        m.close()

if __name__=='__main__':
    p=argparse.ArgumentParser()
    for arg in ('cli','rom','examples'):
        p.add_argument('--'+arg,type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
