"""End-to-end VFAT names and actual floppy sector writes, with image checks."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from test_vfs import Machine, ABORT
from test_vfs_write import write, read_back, CREATE, REPLACE
from test_vfs_dir import listing
from test_fat12 import floppy, load

def put(m, path, payload, flags=CREATE):
    fd = m.open(path, flags)
    assert fd >= 3, (path, fd)
    for i in range(0, len(payload), 127):
        chunk = payload[i:i+127]
        assert write(m, fd, chunk) == (0, len(chunk))
    assert m.close_fd(fd) == 0

def test(cli, rom, examples):
    m = Machine(cli, rom, banks=8, sd=True)
    try:
        with TemporaryDirectory() as d:
            path = Path(d)/'disk.img'
            initial = floppy(bytes([42])*1500)
            # Force an LFN run across root sectors, with a stale tail.
            for i in range(15):
                pos = 19*512+i*32
                initial[pos:pos+11] = f'DUMMY{i:03}BIN'.encode()
                initial[pos+11] = 0x20
            initial[20*512:20*512+64] = bytes([0xe5])+bytes(31)+bytes([0xe5])+bytes(31)
            # Keep valid SUBDIR at slot 18. Existing test-file clusters can
            # remain occupied for this fixture.
            path.write_bytes(initial)
            m.command('fdc on')
            m.command(f'fdc insert {path}')
            for name in ('FDC','FAT12'):
                load(m,(examples/(name+'.P65')).read_bytes())
            payload = bytes(range(256))*5+b'TAIL'
            a = 'ABCDEFGH1234.BIN'
            b = 'ABCDEFGH5678.BIN'
            put(m,'FD0:/'+a,payload)
            put(m,'FD0:/'+b,b'second')
            read_back(m,'FD0:/'+a.lower(),payload)
            read_back(m,'FD0:/'+b,b'second')
            assert m.open('FD0:/'+a,CREATE)==-6
            assert (a,0,len(payload)) in listing(m,'FD0:/')
            m.command(f'fdc save {path}')
            image = path.read_bytes()
            assert image[512:5120]==image[5120:9728]
            root = image[19*512:33*512]
            assert root[15*32]==0x42 and root[16*32]==1
            alias = root[17*32:17*32+11]
            assert root[17*32+11]==0x20
            check=0
            for c in alias:
                check=(((check&1)<<7)+(check>>1)+c)&255
            assert root[15*32+13]==check==root[16*32+13]
            read_back(m,'FD0:/'+alias[:8].decode().rstrip()+'.'+alias[8:].decode(),payload)
            first=int.from_bytes(root[17*32+26:17*32+28],'little')
            def link(img, cluster):
                p=512+cluster+cluster//2
                val=int.from_bytes(img[p:p+2],'little')
                return val>>4 if cluster&1 else val&0xfff
            assert image[(33+first-2)*512:(34+first-2)*512]==payload[:512]
            put(m,'FD0:/'+a,b'replaced',REPLACE)
            read_back(m,'FD0:/'+a,b'replaced')
            put(m,'FD0:/EMPTYNEW.BIN',b'')
            read_back(m,'FD0:/EMPTYNEW.BIN',b'')
            m.command(f'fdc save {path}')
            image=path.read_bytes()
            assert link(image,first)==0
            assert image[512:5120]==image[5120:9728]
            fd=m.open('FD0:/ABORTED.BIN',CREATE)
            assert fd>=3 and write(m,fd,b'x'*600)==(0,600)
            assert m.close_fd(fd,ABORT)==0
            assert m.open('FD0:/ABORTED.BIN')==-5
            m.command(f'fdc save {path}')
            assert path.read_bytes()[:33*512]==image[:33*512]
            # One failed mirror write: rollback restores both old FAT copies.
            fd=m.open('FD0:/FAIL.BIN',CREATE)
            assert fd>=3 and write(m,fd,b'fault')==(0,5)
            m.command('fdc fail-write 10 1')
            assert m.close_fd(fd)==9
            m.close_fd(fd,ABORT)
            assert m.open('FD0:/FAIL.BIN')==-5
            m.command(f'fdc save {path}')
            assert path.read_bytes()[:33*512]==image[:33*512]
            m.command('fdc wp 1')
            assert m.open('FD0:/LOCKED.BIN',CREATE)==-7
            m.command('fdc wp 0')
            # Common VFS operations and module loading.
            hello=(examples/'HELLO.P65').read_bytes()
            put(m,'SD:/LONGFILENAME.P65',hello)
            put(m,'SD:/LONGFILE1234.P65',b'other')
            read_back(m,'SD:/LONGFILENAME.P65',hello)
            read_back(m,'SD:/LONGFILE1234.P65',b'other')
            m.shell('COPY SD:/LONGFILENAME.P65 FD0:/LONGFILENAME.P65',b'Copied.')
            m.shell('XLOAD FD0:/LONGFILENAME.P65',b'EXRAM OK')
            m.shell('XRUN HELLO',b'HELLO FROM P65')
            m.shell('COPY FD0:/LONGFILENAME.P65 RAM:/LONGFILENAME.P65',b'Copied.')
            read_back(m,'RAM:/LONGFILENAME.P65',hello)
            m.command('fdc eject')
            assert m.open('FD0:/MISSING.BIN',CREATE)==-3
    finally:
        m.close()

if __name__=='__main__':
    p=argparse.ArgumentParser()
    for arg in ('cli','rom','examples'):
        p.add_argument('--'+arg,type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
    print('FAT12/VFAT write acceptance PASS')
