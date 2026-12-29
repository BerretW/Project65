"""Explicit VFS deletion/replacement, including a cross-sector VFAT LFN."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from test_external_shell import BootMachine
from test_vfs import PATH
from test_vfs_write import read_back
from test_vfs_fatwrite import put
from test_fat12 import floppy,load
from test_serial_file import receive,download
from test_vfs_dir import listing

DELETE = 8

def delete(m,path,flags=0):
    m.poke(PATH,path.encode('ascii')+b'\0')
    m.request(path=PATH,flags=flags)
    return m.call(DELETE)

def link(image,cluster):
    pos=512+cluster+cluster//2
    word=int.from_bytes(image[pos:pos+2],'little')
    return word>>4 if cluster&1 else word&0xfff

def test(cli,rom,examples):
    m=BootMachine(cli,rom,banks=8,sd=True)
    try:
        for name in ('SHELL','HELLO'):
            m.command(f'sd-import-p65 /{name}.P65 {(examples/(name+".P65")).resolve()}')
        m.until_prompt(b'')
        bank=m.bank()
        hello=(examples/'HELLO.P65').read_bytes()
        m.shell('COPY SD:/HELLO.P65 RAM:/FOO',b'Copied.')
        put(m,'RAM:/NEW',b'new data')
        m.shell('COPY RAM:/NEW RAM:/FOO',b'?VFS 06')
        read_back(m,'RAM:/FOO',hello)
        m.shell('COPY RAM:/NEW RAM:/FOO /Y',b'Copied.')
        read_back(m,'RAM:/FOO',b'new data')
        m.shell('COPY RAM:/FOO RAM:/FOO /Y',b'?VFS 04')
        fd=m.open('RAM:/FOO')
        assert delete(m,'RAM:/FOO')==(4,1)
        assert m.close_fd(fd)==0
        assert delete(m,'RAM:/FOO',1)==(1,1)
        m.shell('DEL RAM:/FOO',b'Deleted.')
        assert delete(m,'RAM:/FOO')==(5,1)
        # SD replacement explicitly requested, followed by delete and reuse.
        receive(m,'SD:/UPDATE.BIN',b'original')
        m.shell('RECV SD:/UPDATE.BIN 00000001',b'?VFS 06')
        receive(m,'SD:/UPDATE.BIN',b'new\0\x1a',replace=True)
        download(m,'SD:/UPDATE.BIN',b'new\0\x1a')
        m.shell('XSAVE SHELL SD:/SHELL.P65',b'?VFS 06')
        m.shell('XSAVE SHELL SD:/SHELL.P65 /Y',b'P65 saved.')
        download(m,'SD:/SHELL.P65',(examples/'SHELL.P65').read_bytes())
        fd=m.open('SD:/UPDATE.BIN')
        assert delete(m,'SD:/UPDATE.BIN')==(4,1)
        assert m.close_fd(fd)==0
        m.shell('DEL SD:/UPDATE.BIN',b'Deleted.')
        assert delete(m,'SD:/UPDATE.BIN')==(5,1)
        assert delete(m,'SD:/')[1]
        assert m.bank()==bank
        with TemporaryDirectory() as d:
            path=Path(d)/'disk.img'
            initial=floppy(bytes([42])*1500)
            for i in range(15):
                pos=19*512+i*32
                initial[pos:pos+11]=f'DUMMY{i:03}BIN'.encode()
                initial[pos+11]=0x20
            initial[20*512:20*512+64]=bytes([0xe5])+bytes(31)+bytes([0xe5])+bytes(31)
            path.write_bytes(initial)
            m.command('fdc on')
            m.command(f'fdc insert {path}')
            for name in ('FDC','FAT12'):
                load(m,(examples/(name+'.P65')).read_bytes())
            target='FD0:/ABCDEFGH1234.BIN'
            put(m,target,b'A'*1500)
            put(m,'FD0:/NEIGHBOR.BIN',b'neighbor')
            m.command(f'fdc save {path}')
            image=path.read_bytes()
            root=image[19*512:33*512]
            assert root[15*32]==0x42 and root[16*32]==1
            alias=root[17*32:17*32+11]
            short='FD0:/'+alias[:8].decode().rstrip()+'.'+alias[8:].decode()
            clusters=[]
            n=int.from_bytes(root[17*32+26:17*32+28],'little')
            while n < 0xff8:
                clusters.append(n)
                n=link(image,n)
            assert len(clusters)==3
            fd=m.open(target)
            assert delete(m,target)==(4,1)
            assert m.close_fd(fd)==0
            m.command('fdc wp 1')
            assert delete(m,target)==(7,1)
            m.command('fdc wp 0')
            # Delete by SFN alias: associated LFN entries must also disappear.
            m.shell('DEL '+short,b'Deleted.')
            assert m.open(target)==-5 and m.open(short)==-5
            m.command(f'fdc save {path}')
            image=path.read_bytes()
            root=image[19*512:33*512]
            assert all(root[i*32]==0xe5 for i in (15,16,17)),root[15*32:18*32].hex()
            assert all(link(image,n)==0 for n in clusters)
            assert image[512:5120]==image[5120:9728]
            read_back(m,'FD0:/NEIGHBOR.BIN',b'neighbor')
            assert delete(m,'FD0:/SUBDIR')[1]
            # Slots and chain are reusable, including explicit replacement.
            m.shell('COPY RAM:/NEW '+target,b'Copied.')
            m.shell('COPY RAM:/NEW '+target,b'?VFS 06')
            m.shell('COPY SD:/HELLO.P65 '+target+' /Y',b'Copied.')
            read_back(m,target,hello)
            m.shell('DEL '+target,b'Deleted.')
            assert m.open(target)==-5
            assert ('NEIGHBOR.BIN',0,8) in listing(m,'FD0:/')
        assert m.bank()==bank
        print('VFS DELETE and explicit overwrite SD/RAM/FAT12 PASS')
    finally:
        m.close()

if __name__=='__main__':
    p=argparse.ArgumentParser()
    for arg in ('cli','rom','examples'):
        p.add_argument('--'+arg,type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
