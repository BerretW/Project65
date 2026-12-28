"""FAT12 provider through actual emulated 82077AA and P65 FDC."""
import argparse
import hashlib
from pathlib import Path
import tempfile

from test_p65 import frame, start
from test_vfs import Machine, BUFFER, VOLUME, BUSY, BADF, INVALID

def floppy(payload, chain=(341, 1300, 4), corrupt=None):
    data = bytearray(2880 * 512)
    data[:3] = b'\xeb\x3c\x90'
    data[3:11] = b'P65 TEST'
    data[11:36] = bytes([0,2,1,1,0,2,224,0,0x40,0x0b,0xf0,9,0,18,0,2,0]+[0]*8)
    data[510:512] = b'\x55\xaa'
    fat = bytearray(9 * 512)
    fat[:3] = b'\xf0\xff\xff'
    def link(cluster, value):
        pos = cluster + cluster // 2
        old = int.from_bytes(fat[pos:pos+2], 'little')
        val = ((old & 0x000f) | (value << 4)) if cluster & 1 else ((old & 0xf000) | value)
        fat[pos:pos+2] = val.to_bytes(2, 'little')
    for i, cluster in enumerate(chain):
        link(cluster, chain[i+1] if i+1 < len(chain) else 0xfff)
        sector = (33 + cluster - 2) * 512
        chunk = payload[i*512:(i+1)*512]
        data[sector:sector+len(chunk)] = chunk
    if 5 not in chain:
        link(5, 0xfff)
    if corrupt is not None:
        link(chain[0], corrupt)
    data[512:512+len(fat)] = fat
    data[10*512:19*512] = fat
    # Skip a complete first root sector of deleted entries.
    for i in range(16):
        data[19*512+i*32] = 0xe5
    def entry(offset, name, first, size, attr=0x20):
        data[offset:offset+11] = name
        data[offset+11] = attr
        data[offset+26:offset+28] = first.to_bytes(2,'little')
        data[offset+28:offset+32] = size.to_bytes(4,'little')
    entry(20*512, b'VFSFIX  BIN', chain[0], len(payload))
    entry(20*512+32, b'EMPTY   BIN', 0, 0)
    entry(20*512+64, b'SUBDIR     ', 5, 0, 0x10)
    return data

def load(m, image, expected=b'EXRAM OK'):
    start(m)
    for i, offset in enumerate(range(0,len(image),128),1):
        assert m.send(frame(i,image[offset:offset+128])) == b'\x06'
    result = m.until_prompt(b'\x04')
    assert result.startswith(b'\x06') and expected in result, result


def test(cli, rom, examples):
    m = Machine(cli, rom, banks=8, sd=False)
    payload = (examples/'VFSFIX.BIN').read_bytes()
    with tempfile.TemporaryDirectory() as d:
        path = Path(d)/'disk.img'
        img = floppy(payload)
        path.write_bytes(img)
        digest = hashlib.sha256(img).digest()
        try:
            assert m.open('FD0:/VFSFIX.BIN') == -VOLUME
            m.command('fdc on')
            m.command(f'fdc insert {path}')
            # Verify declared dependency (without driver, provider must not install).
            image = (examples/'FAT12.P65').read_bytes()
            start(m)
            for i, offset in enumerate(range(0,len(image),128),1):
                assert m.send(frame(i,image[offset:offset+128])) == b'\x06'
            result = m.until_prompt(b'\x04')
            assert b'EXRAM OK' not in result, result
            assert m.open('FD0:/VFSFIX.BIN') == -VOLUME
            load(m,(examples/'FDC.P65').read_bytes())
            load(m,image)
            # FDCTEST must return to its own bank after checksumming FAT12.
            load(m,(examples/'FDCTEST.P65').read_bytes())
            m.shell('XRUN FDCTEST',b'FDCTEST PASSED')
            m.shell('XDEL FDCTEST',b'EXRAM OK')
            m.shell('XDEL FDC',b'?IN USE')
            m.shell('XBANK 7',b'EXRAM OK')
            assert m.call(15)==(INVALID,1)  # shell cannot borrow provider workspace
            assert m.open('FD0:/SUBDIR') == -5
            assert m.open('FD0:/TOO-LONG-NAMES.BIN') == -INVALID
            assert m.open('FD0:/VFSFIX.BIN',6) == -6
            assert m.open('FD0:/EMPTY.BIN') == 5
            assert m.read_file(5,1) == (0,b'')
            assert m.close_fd(5)==0
            fd = m.open('fd0:/vfsfix.bin')
            assert fd==5,fd
            assert m.open('FD0:/EMPTY.BIN')==-BUSY
            m.shell('XDEL FAT12',b'?IN USE')
            sentinel=bytes(range(256))*2
            m.poke(0x3000,sentinel)
            assert m.read_file(fd,1)==(0,payload[:1])
            assert m.fgetc(fd)==payload[1]
            assert m.read_file(fd,700)==(0,payload[2:702])
            assert m.read_file(fd,1000,irq_off=True)==(0,payload[702:])
            assert m.read_file(fd,10)==(0,b'')
            assert m.read(0x3000,512)==sentinel
            assert m.close_fd(fd)==0
            assert m.read_file(fd,1)==(BADF,b'')
            assert m.bank()==7
            load(m,(examples/'FATTEST.P65').read_bytes())
            m.shell('XRUN FATTEST',b'FATTEST PASS')
            assert hashlib.sha256(path.read_bytes()).digest()==digest
            m.command('fdc eject')
            for mode in (0, 1, 2, 3):
                m.command(f'fdc empty-mode {mode}')
                assert m.open('FD0:/VFSFIX.BIN')==-3
                m.shell('DIR FD0:/',b'?VFS 03')
            m.command('fdc empty-mode 0')
            # Verify chain failures: loop, free, premature EOF, bad cluster.
            for link in (341, 0, 0xfff, 0xff7):
                path.write_bytes(floppy(payload,corrupt=link))
                m.command(f'fdc insert {path}')
                fd=m.open('FD0:/VFSFIX.BIN')
                assert fd==5
                assert m.read_file(fd,1000)==(12,payload[:512])
                assert m.read_file(fd,1)==(12,b'')
                assert m.close_fd(fd,12)==0
                m.command('fdc eject')
            bad = floppy(payload)
            bad[13]=2
            path.write_bytes(bad)
            m.command(f'fdc insert {path}')
            assert m.open('FD0:/VFSFIX.BIN')==-12
            m.command('fdc eject')
            path.write_bytes(img)
            m.command(f'fdc insert {path}')
            fd=m.open('FD0:/VFSFIX.BIN')
            assert fd==5
            m.command('fdc fail 372 3') # first data cluster LBA
            assert m.read_file(fd,600)==(9,b'')
            assert m.close_fd(fd)==0
            m.shell('XDEL FDC',b'?IN USE')
            m.shell('XDEL FAT12',b'EXRAM OK')
            assert m.open('FD0:/VFSFIX.BIN')==-VOLUME
            m.shell('XDEL ALL',b'EXRAM OK')
        finally:
            m.close()
    print('FAT12 provider passed')

if __name__ == '__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--rom',type=Path,required=True)
    p.add_argument('--examples',type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
