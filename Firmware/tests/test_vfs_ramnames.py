"""AP3 12.3 names: legacy clients, transactional writes and format fences."""
import argparse
from pathlib import Path
import tempfile

from test_vfs import Machine, save, NOT_FOUND, INVALID, ABORT, build_image
from test_vfs_dir import listing, opendir
from test_vfs_write import CREATE, REPLACE, EXISTS, write, read_back
from test_vfs_ramwrite import free
from test_fat12 import load
from test_vfs_xload import disk
from test_basic_p65 import command

A = 'ABCDEFGH1234.BIN'
B = 'ABCDEFGH1235.BIN'
C = 'ABCDEFGH'

def test(cli, rom, examples, exram):
    m = Machine(cli, rom, exram=exram, banks=8, sd=False)
    try:
        assert m.read(0x7ef0,4)==(b'AP3X' if exram else b'AP3S')
        if not exram:
            assert free(m)==7792
        if exram:
            load(m,(examples/'RDPACK.P65').read_bytes())
            m.shell('XBANK 7',b'EXRAM OK')
        bank=m.bank()
        save(m,A,b'first')
        save(m,B,b'second')
        save(m,C,b'short')
        read_back(m,'RAM:/'+A.lower(),b'first')
        read_back(m,B,b'second')
        read_back(m,C,b'short')
        assert m.open('RAM:/ABCDEFGH1234')==-NOT_FOUND
        assert m.open('RAM:/'+A.lower(),CREATE)==-EXISTS
        assert listing(m,'RAM:/')==[(A,0,5),(B,0,6),(C,0,5)]
        m.shell('DIR',A.encode())
        m.shell('DIR RAM:/',B.encode())
        initial=free(m)
        for bad in ('A'*13,'A.BCDE','A.','.'+'B','A..B','A/B','A B','A*B','ABCDEFGH1234.BINX'):
            for path in ('RAM:/'+bad,bad):
                assert m.open(path)==-INVALID,path
                assert m.open(path,CREATE)==-INVALID,path
            if ' ' not in bad:
                m.shell('SAVE '+bad+' 2000 0001 DATA',b'?Args.')
                m.shell('DEL '+bad,b'?Args.')
                m.shell('RUN '+bad,b'?Args.')
        assert free(m)==initial
        # A long write name is remembered independently of later path calls.
        fd=m.open('RAM:/NEWFILE12345.P65',CREATE)
        assert fd>=3
        assert write(m,fd,b'new')==(0,3)
        read_back(m,A,b'first')
        assert m.close_fd(fd)==0
        read_back(m,'NEWFILE12345.P65',b'new')
        fd=m.open(A,REPLACE)
        assert write(m,fd,b'replace')==(0,7)
        assert m.close_fd(fd,ABORT)==0
        read_back(m,A,b'first')
        fd=m.open(A,REPLACE)
        assert write(m,fd,b'replace')==(0,7)
        assert m.close_fd(fd)==0
        read_back(m,A,b'replace')
        m.shell('DEL '+B,b'Deleted.')
        assert m.open(B)==-NOT_FOUND
        read_back(m,C,b'short')
        # Reuse a deleted long slot with a short name; no stale suffix.
        save(m,'T',b't')
        read_back(m,'T',b't')
        assert m.open('T'+B[1:])==-NOT_FOUND
        save(m,'LONGFI~1.P65',b'alias')
        read_back(m,'longfi~1.p65',b'alias')
        if exram:
            m.shell('XRUN RDPACK',b'RAMDisk packed.')
            m.shell('XBANK 7',b'EXRAM OK')
            read_back(m,A,b'replace')
            read_back(m,'NEWFILE12345.P65',b'new')
            with tempfile.TemporaryDirectory() as work:
                path=Path(work)/'disk.img'
                hello=(examples/'HELLO.P65').read_bytes()
                # FAT12 uses a short source alias; long RAM destination is exact.
                payload=build_image([hello.ljust(1500,b'\0')],'HELLO',0,0x8040)
                path.write_bytes(disk(payload))
                m.command('fdc on')
                m.command(f'fdc insert {path}')
                load(m,(examples/'FDC.P65').read_bytes())
                load(m,(examples/'FAT12.P65').read_bytes())
                m.shell('COPY FD0:/HELLO.P65 RAM:/HELLO.P65',b'Copied.')
                m.shell('COPY RAM:/HELLO.P65 RAM:/LONGFILENAME.P65',b'Copied.')
                m.shell('XLOAD RAM:/LONGFILENAME.P65',b'EXRAM OK')
                m.shell('XRUN HELLO',b'HELLO FROM P65')
                m.shell('XDEL HELLO',b'EXRAM OK')
            load(m,(examples/'BASIC.P65').read_bytes())
            m.shell('BASIC',b'BASIC>')
            command(m,'10 PRINT "LONG BAS"')
            command(m,'SAVE "RAM:/MYPROGRAM123.BAS"',b'Saved.')
            command(m,'NEW',b'OK')
            command(m,'LOAD MYPROGRAM123.BAS',b'Loaded.')
            command(m,'RUN',b'LONG BAS')
            command(m,'SAVE MYPROGRAM1234.BAS',b'?FILE ERROR')
            command(m,'BYE',b'EXRAM OK')
            m.shell('XBANK 7',b'EXRAM OK')
        # Fill all remaining slots including slot 15, with full names.
        current=len(listing(m,'RAM:/'))
        for i in range(16-current):
            save(m,f'FILENAME{i:04d}.DAT',bytes([i]))
        assert len(listing(m,'RAM:/'))==16
        assert m.open('RAM:/EXTRA',CREATE)==-8
        m.shell('RESET',b'AppartusOS')
        assert len(listing(m,'RAM:/'))==16
        read_back(m,A,b'replace')
        if exram:
            m.shell('XBANK 7',b'EXRAM OK')
        assert m.bank()==bank
        # Recognized AP2 signature on a preserved disk: never erase data or
        # metadata on shell reset or by calling any file operation.
        m.poke(0x7ef2,b'2')
        metadata=m.read(0x7e70,400)
        m.shell('RESET',b'BACKUP THEN FORMAT')
        assert m.read(0x7e70,400)==metadata
        assert m.open(A)==-12
        assert m.open(A,CREATE)==-12
        assert opendir(m,'RAM:/')==-12
        m.shell('DIR',b'?INVALID RAMDISK')
        m.shell('SAVE X 2000 0001 DATA',b'?INVALID RAMDISK')
        m.shell('DEL '+A,b'?INVALID RAMDISK')
        m.shell('RUN '+A,b'?INVALID RAMDISK')
        assert m.read(0x7e70,400)==metadata
        m.poke(0x7ef2,b'3')
        read_back(m,A,b'replace')
        m.poke(0x7ef2,b'2')
        m.send('FORMAT\r',500000)
        m.until_prompt(b'Y')
        assert listing(m,'RAM:/')==[]
        assert m.read(0x7e70,128)==bytes(128)
        if exram:
            # The maximum RUN address is one byte below the suffix table.
            m.poke(0x7e6f,b'\x60')
            m.shell('SAVE RUNPROGRAM01.BIN 7E6F 0001',b'Saved.')
            m.shell('RUN RUNPROGRAM01.BIN',b'Done.')
            m.poke(0x7f08,b'\x70\x7e')
            suffix=m.read(0x7e70,128)
            m.shell('RUN RUNPROGRAM01.BIN',b'?Run error.')
            assert m.read(0x7e70,128)==suffix
        else:
            # The internal allocator must stop just before the suffix table.
            m.poke(0x2000,b'Z'*7792)
            m.shell('SAVE FULLFILE0123.BIN 2000 1E70 DATA',b'Saved.')
            assert free(m)==0
            m.shell('SAVE LAST 2000 0001 DATA',b'?RAMDisk full')
            assert listing(m,'RAM:/')==[('FULLFILE0123.BIN',0,7792)]
            # Invalid extent must not become an open descriptor.
            m.poke(0x7f0d,b'\x70\x7e')
            assert m.open('FULLFILE0123.BIN')==-12
            m.poke(0x7f0d,b'\x00\x60')
            # Recognized APOS at the old, standard layout address.
            m.poke(0x7ef0,bytes(4))
            m.poke(0x6000,b'APOS')
            previous=m.read(0x6000,272)
            m.shell('RESET',b'BACKUP THEN FORMAT')
            assert m.read(0x6000,272)==previous
            assert m.read(0x7ef0,4)==bytes(4)
    finally:
        m.close()
    print(f'VFS RAM names PASS (EXRAM={exram})')

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--rom',type=Path,required=True)
    p.add_argument('--examples',type=Path,required=True)
    a=p.parse_args()
    for exram in (True,False):
        test(a.cli,a.rom,a.examples,exram)
