"""Shell COPY through independent VFS providers, including failure cleanup."""
import argparse
import hashlib
from pathlib import Path
import tempfile
from test_vfs import Machine, save, NOT_FOUND
from test_vfs_write import write, read_back, CREATE
from test_fat12 import load
from test_vfs_xload import disk, mock_image
from test_vfs_provider import alternate
from p65_format import build_image

def read_all(m, name):
    fd=m.open(name)
    assert fd>=3,fd
    result=bytearray()
    while True:
        err,data=m.read_file(fd,1024)
        assert err==0,err
        if not data:
            break
        result.extend(data)
    assert m.close_fd(fd)==0
    return bytes(result)

def unchanged(m, cmd, error):
    before=m.shell('FREE')
    bank=m.bank()
    m.shell(cmd,error)
    assert m.shell('FREE')==before
    assert m.bank()==bank

def test(cli, rom, examples):
    hello=(examples/'HELLO.P65').read_bytes()
    payload=build_image([hello.ljust(1500,b'\xa5')],'HELLO',0,0x8040)
    with tempfile.TemporaryDirectory() as d:
        path=Path(d)/'disk.img'
        img=disk(payload)
        path.write_bytes(img)
        m=Machine(cli,rom,banks=8,sd=True)
        try:
            assert b'COPY <src> <dst>' in m.shell('HELP')
            unchanged(m,'COPY FD0:/HELLO.P65 RAM:/HELLO',b'?VFS 02')
            m.command('fdc on')
            m.command(f'fdc insert {path}')
            load(m,(examples/'FDC.P65').read_bytes())
            load(m,(examples/'FAT12.P65').read_bytes())
            m.shell('XBANK 7',b'EXRAM OK')
            for invalid in ('COPY','COPY RAM:/A','COPY RAM:/A RAM:/B EXTRA',
                            'COPY "FD0:/HELLO.P65 RAM:/A','COPY "" RAM:/A',
                            'COPY "RAM:/A"X RAM:/B','COPY RAM:/A RAM:/"B"'):
                unchanged(m,invalid,b'?Args.')
            m.shell('COPY "FD0:/HELLO.P65" "RAM:/HELLO"',b'Copied.')
            assert read_all(m,'RAM:/HELLO')==payload
            m.shell('XLOAD RAM:/HELLO',b'EXRAM OK')
            m.shell('XRUN HELLO',b'HELLO FROM P65')
            m.shell('XDEL HELLO',b'EXRAM OK')
            m.shell('XBANK 7',b'EXRAM OK')
            unchanged(m,'COPY FD0:/HELLO.P65 RAM:/HELLO',b'?VFS 06')
            unchanged(m,'COPY RAM:/HELLO RAM:/HELLO',b'?VFS 06')
            unchanged(m,'COPY FD0:/MISSING.P65 RAM:/MISS',b'?VFS 05')
            m.command('fdc wp 1')
            unchanged(m,'COPY RAM:/HELLO FD0:/OUT.P65',b'?VFS 07')
            m.command('fdc wp 0')
            assert m.open('RAM:/MISS')==-NOT_FOUND
            assert read_all(m,'RAM:/HELLO')==payload
            m.shell('COPY FD0:/EMPTY.BIN RAM:/EMPTY',b'Copied.')
            read_back(m,'RAM:/EMPTY',b'')
            m.shell('COPY RAM:/HELLO RAM:/DUP',b'Copied.')
            assert read_all(m,'RAM:/DUP')==payload
            # Failure after reading some of a fragmented file must not
            # publish the RAM target or consume its reserved banks.
            m.command('fdc fail 1331 3')
            unchanged(m,'COPY FD0:/HELLO.P65 RAM:/BAD',b'?VFS 09')
            assert m.open('RAM:/BAD')==-NOT_FOUND
            m.command('fdc fail 0 0')
            m.command('fdc eject')
            unchanged(m,'COPY FD0:/HELLO.P65 RAM:/NODISK',b'?VFS 03')
            m.command(f'fdc insert {path}')
            assert hashlib.sha256(path.read_bytes()).digest()==hashlib.sha256(img).digest()
            m.shell('COPY FD0:/HELLO.P65 SD:/HELLO.P65',b'Copied.')
            assert read_all(m,'SD:/HELLO.P65')==payload
            m.shell('COPY SD:/HELLO.P65 RAM:/FROMSD',b'Copied.')
            assert read_all(m,'RAM:/FROMSD')==payload
            m.shell('COPY RAM:/DUP SD:/DUP.P65',b'Copied.')
            assert read_all(m,'SD:/DUP.P65')==payload
            # One SD session: refuse same-volume copying, never destroy src.
            unchanged(m,'COPY SD:/DUP.P65 SD:/SAME.P65',b'?VFS 04')
            assert m.open('SD:/SAME.P65')==-NOT_FOUND
            assert read_all(m,'SD:/DUP.P65')==payload
            m.command('sd-fault short 38')
            unchanged(m,'COPY RAM:/DUP SD:/PART.BIN',b'?VFS 09')
            assert read_all(m,'RAM:/DUP')==payload
            assert read_all(m,'SD:/PART.BIN')==payload[:127]
            m.shell('XDEL FAT12',b'EXRAM OK')
            m.shell('XDEL FDC',b'EXRAM OK')
            # A large copy must stream through fixed RAM, not be limited
            # by a bank or a single buffer. Keep two unrelated live readers
            # across a refused third-descriptor destination open.
            big=bytes((i*23+(i>>8))&255 for i in range(20000))
            fd=m.open('SD:/BIG.BIN',CREATE)
            assert fd>=3
            for at in range(0,len(big),1024):
                part=big[at:at+1024]
                assert write(m,fd,part)==(0,len(part))
            assert m.close_fd(fd)==0
            m.shell('COPY SD:/BIG.BIN RAM:/BIG',b'Copied.')
            assert read_all(m,'RAM:/BIG')==big
            a=m.open('RAM:/HELLO')
            b=m.open('RAM:/DUP')
            assert a>=3 and b>=3 and a!=b
            unchanged(m,'COPY RAM:/BIG RAM:/BUSY',b'?VFS 04')
            assert m.read_file(a,5)==(0,payload[:5])
            assert m.read_file(b,5)==(0,payload[:5])
            assert m.close_fd(a)==0 and m.close_fd(b)==0
            assert m.open('RAM:/BUSY')==-NOT_FOUND
            # Generic external source: deliberately short successful reads.
            load(m,mock_image(Path(d),examples))
            m.shell('COPY TEST0:/DEMO RAM:/MOCK',b'Copied.')
            # mock_image serves its own fixture, without the build identity footer.
            assert read_all(m,'RAM:/MOCK')==(Path(d)/'HELLO.P65').read_bytes()
            m.shell('XDEL MOCKLOAD',b'EXRAM OK')
            # Generic external destination: no direct SD or RAM dispatch.
            load(m,alternate(Path(d),'MOCKNEW','MOCK_COPY_NEW=1'))
            m.shell('COPY TEST0:/DEMO TEST1:/DEMO',b'Copied.')
            read_back(m,'TEST1:/DEMO',b'VOLUME 0')
            m.shell('XDEL MOCKNEW',b'EXRAM OK')
            load(m,alternate(Path(d),'MOCKNEW','MOCK_COPY_NEW=1'))
            unchanged(m,'COPY RAM:/HELLO TEST1:/DEMO',b'?VFS 08')
            # This diagnostic provider, like SD, retains the partial bytes
            # after ABORT. COPY still reports failure and releases the pin.
            read_back(m,'TEST1:/DEMO',payload[:32])
            assert read_all(m,'RAM:/HELLO')==payload
            m.shell('XDEL MOCKNEW',b'EXRAM OK')
            # Source CLOSE refusal rolls back RAM target. When ABORT also
            # refuses, retain the provider's pin and report its descriptor.
            load(m,mock_image(Path(d),examples,'MOCK_REFUSE_CLOSE=1'))
            unchanged(m,'COPY TEST0:/DEMO RAM:/REFUSE',b'?VFS 04')
            assert m.open('RAM:/REFUSE')==-NOT_FOUND
            m.shell('XDEL MOCKLOAD',b'EXRAM OK')
            load(m,mock_image(Path(d),examples,'MOCK_REFUSE_CLOSE=1','MOCK_REFUSE_ABORT=1'))
            unchanged(m,'COPY TEST0:/DEMO RAM:/REFUSE',b'?VFS 04 OPEN FD 05')
            assert m.open('RAM:/REFUSE')==-NOT_FOUND
            m.shell('XDEL MOCKLOAD',b'?IN USE')
        finally:
            m.close()
    # Full internal RAMDisk: rolls back destination; copy still works
    # without any EXRAM card using the BASIC-free kernel.
    m=Machine(cli,rom,exram=False,sd=True)
    try:
        save(m,'ORIG',b'abc')
        m.shell('COPY ORIG DUP',b'Copied.')
        read_back(m,'RAM:/DUP',b'abc')
        fd=m.open('SD:/BIG.BIN',CREATE)
        assert fd>=3
        for _ in range(10):
            assert write(m,fd,b'X'*1024)==(0,1024)
        assert m.close_fd(fd)==0
        unchanged(m,'COPY SD:/BIG.BIN RAM:/FULL',b'?VFS 08')
        assert m.open('RAM:/FULL')==-NOT_FOUND
        read_back(m,'RAM:/ORIG',b'abc')
    finally:
        m.close()
    print('VFS COPY PASS')

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--rom',type=Path,required=True)
    p.add_argument('--examples',type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
