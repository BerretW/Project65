"""Transactional native RAMDisk VFS, internal and banked storage."""
import argparse
from pathlib import Path
from test_vfs import Machine, save, ABORT, BADF, BUSY, INVALID, NOT_FOUND
from test_vfs_write import write, read_back, CREATE, REPLACE, EXISTS
from test_fat12 import load

FULL = 8

def free(m):
    return int(m.shell('FREE').split(b'Free: $')[1].split()[0],16)

def test(cli, rom, examples, exram):
    m = Machine(cli, rom, exram=exram, banks=8, sd=False)
    try:
        if exram:
            load(m,(examples/'RDPACK.P65').read_bytes())
            load(m,(examples/'VFSRAM.P65').read_bytes())
            m.shell('XRUN VFSRAM',b'VFSRAM PASS: 600 BYTES VERIFIED')
            m.shell('XRUN VFSRAM',b'VFSRAM FAIL: $06')
            m.shell('DEL VFSRAM',b'Deleted.')
            m.shell('XDEL VFSRAM',b'EXRAM OK')
            m.shell('XBANK 7',b'EXRAM OK')
        bank=m.bank()
        save(m,'OLD',b'original')
        initial=free(m)
        fd=m.open('RAM:/NEW',CREATE)
        assert fd==5,fd
        assert m.open('RAM:/NEW')==-NOT_FOUND
        assert m.open('RAM:/OTHER',CREATE)==-BUSY
        assert m.read_file(fd,1)==(BADF,b'')
        assert write(m,fd,b'',buffer=0x7fff,count=2)==(INVALID,0)
        assert write(m,fd,b'')==(0,0)
        read_back(m,'RAM:/OLD',b'original')
        m.shell('SAVE BLOCK 2000 0001 DATA',b'?CLOSE FILES FIRST')
        m.shell('DEL OLD',b'?CLOSE FILES FIRST')
        if exram:
            m.shell('XRUN RDPACK',b'?CLOSE FILES FIRST')
        payload=bytes((i*17+2)&255 for i in range(20000 if exram else 3000))
        at=0
        for n in (1,127,129,256,257):
            assert write(m,fd,payload[at:at+n])==(0,n)
            at+=n
        while at<len(payload):
            data=payload[at:at+1024]
            assert write(m,fd,data)==(0,len(data))
            at+=len(data)
        assert m.bank()==bank
        assert m.open('RAM:/NEW')==-NOT_FOUND
        assert m.close_fd(fd)==0
        fd=m.open('RAM:/NEW')
        output=bytearray()
        while True:
            err,data=m.read_file(fd,1024)
            assert err==0
            if not data:
                break
            output.extend(data)
        assert output==payload
        assert m.close_fd(fd)==0
        assert m.open('RAM:/NEW',CREATE)==-EXISTS
        # ABORT restores old bytes and all space, including new banks.
        before=free(m)
        fd=m.open('RAM:/OLD',REPLACE)
        assert fd>=3
        assert write(m,fd,b'new')==(0,3)
        read_back(m,'RAM:/OLD',b'original')
        assert m.close_fd(fd,ABORT)==0
        assert free(m)==before
        read_back(m,'RAM:/OLD',b'original')
        old=m.open('RAM:/OLD')
        assert m.open('RAM:/OLD',REPLACE)==-BUSY
        assert m.close_fd(old)==0
        fd=m.open('RAM:/OLD',REPLACE)
        assert write(m,fd,b'new')==(0,3)
        old=m.open('RAM:/OLD')
        assert m.close_fd(fd)==BUSY
        assert m.close_fd(old)==0
        assert m.close_fd(fd)==0
        read_back(m,'RAM:/OLD',b'new')
        # Empty files are real directory records and survive packing.
        fd=m.open('RAM:/EMPTY',CREATE)
        assert m.close_fd(fd)==0
        read_back(m,'RAM:/EMPTY',b'')
        if exram:
            m.shell('XRUN RDPACK',b'RAMDisk packed.')
            read_back(m,'RAM:/EMPTY',b'')
            read_back(m,'RAM:/OLD',b'new')
        # Exhaust capacity or the 16-bit per-file bound; rejected call
        # transfers no prefix and an abort rolls back the entire writer.
        before=free(m)
        fd=m.open('RAM:/FULL',CREATE)
        assert fd>=3
        for _ in range(70):
            err,done=write(m,fd,b'X'*1024)
            if err:
                assert (err,done)==(FULL,0),(err,done)
                break
            assert done==1024
        else:
            raise AssertionError('no capacity limit')
        assert m.close_fd(fd,ABORT)==0
        assert free(m)==before
        assert m.open('RAM:/FULL')==-NOT_FOUND
        # OS_FIO_INIT (legacy descriptor reset) rolls back reservations.
        fd=m.open('RAM:/PENDING',CREATE)
        assert fd>=3
        assert write(m,fd,b'pending')==(0,7)
        m.go(bytes([0x20,0x51,0xff,0x60])) # OS_FIO_INIT
        assert m.open('RAM:/PENDING')==-NOT_FOUND
        assert free(m)==before
        assert m.bank()==bank
        assert initial>0
    finally:
        m.close()

def test_cross_volume(cli, rom):
    """Prove COPY can stream between RAM and SD without a private API."""
    m = Machine(cli, rom, banks=8, sd=True)
    try:
        payload = bytes((i*19+5)&255 for i in range(1500))
        fd = m.open('SD:/SOURCE.BIN', CREATE)
        assert write(m,fd,payload)==(0,len(payload))
        assert m.close_fd(fd)==0
        for source,target in [('SD:/SOURCE.BIN','RAM:/TARGET'),
                              ('RAM:/TARGET','SD:/TARGET.BIN')]:
            src=m.open(source)
            dst=m.open(target,CREATE)
            assert src>=3 and dst>=3 and src!=dst
            while True:
                err,data=m.read_file(src,129)
                assert err==0
                if not data:
                    break
                assert write(m,dst,data)==(0,len(data))
            assert m.close_fd(src)==0
            assert m.close_fd(dst)==0
            read_back(m,target,payload)
    finally:
        m.close()
    print('VFS RAM/SD streaming PASS')


if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--rom',type=Path,required=True)
    p.add_argument('--examples',type=Path,required=True)
    a=p.parse_args()
    for exram in (True,False):
        test(a.cli,a.rom,a.examples,exram)
        print(f'VFS RAM write PASS (EXRAM={exram})')
    test_cross_volume(a.cli,a.rom)
