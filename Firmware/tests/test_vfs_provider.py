"""Named filesystem providers: multi-mount, owner binding, I/O, lifetime.
Uses a volatile MOCKFS driver without PicoVGA or a physical storage device.
"""
import argparse
import subprocess
import tempfile
from pathlib import Path

from test_p65 import frame, start, send_image
from test_vfs import Machine, BUFFER, REQUEST, INVALID, VOLUME, BUSY, BADF
from test_vfs_write import write, CREATE, REPLACE, EXISTS
from p65_format import build_image, MODULE_TYPES

ROOT = Path(__file__).resolve().parents[2]


def alternate(directory, name, *defines):
    obj = directory / 'mock.o'
    raw = directory / 'mock.bin'
    flags = [arg for define in defines for arg in ('-D', define)]
    subprocess.run(['ca65', '-I', str(ROOT/'Firmware/src'), *flags,
                    str(ROOT/'examples/p65/mockfs.asm'), '-o', str(obj)], check=True)
    subprocess.run(['ld65', '-C', str(ROOT/'Firmware/config/p65_bank0.cfg'),
                    str(obj), '-o', str(raw)], check=True)
    return build_image([raw.read_bytes()], name, 0, 0x8040,
                       module_type=MODULE_TYPES['driver'], init_address=0x8043,
                       shutdown_address=0x8046, extension_address=0x8049)


def load_fail(machine, data):
    start(machine)
    for i, offset in enumerate(range(0, len(data), 128), 1):
        assert machine.send(frame(i & 255, data[offset:offset+128])) == b'\x06'
    result = machine.send(b'\x04', 4000000)
    assert b'?INIT FAILED' in result, result


def test(cli, rom, examples, banks):
    m = Machine(cli, rom, banks=banks, sd=False)
    image = (examples/'MOCKFS.P65').read_bytes()
    try:
        assert m.read(0xFFC8,5) == b"VFSP\x01"
        m.shell('XBANK 7', b'EXRAM OK')
        bank = m.bank()
        assert m.open('TEST0:/DEMO') == -VOLUME
        # Shell cannot register; both registration ops require a running DRIVER/SERVICE.
        for op in (13, 14):
            assert m.call(op, request=0x8040) == (INVALID, 1)
        with tempfile.TemporaryDirectory() as d:
            path = Path(d)
            # First registration succeeds, then init refuses: name must not leak.
            fail = alternate(path, 'MOCKFAIL', 'MOCK_FAIL_INIT=1')
            load_fail(m, fail)
            assert m.open('TEST0:/DEMO') == -VOLUME
            native = alternate(path, 'MOCKNAT', 'MOCK_NATIVE=1')
            load_fail(m,native)
            assert m.open('TEST0:/DEMO') == -VOLUME
            send_image(m, image)
            # Different interface ID, same mount names: fails at registration,
            # not at the module system's interface-ID clash check.
            duplicate = alternate(path, 'MOCKDUP', 'MOCK_IFACE=$61')
            load_fail(m, duplicate)
        assert m.bank() == bank
        assert m.open('TEST0:DEMO') == -INVALID
        assert m.open('TEST0:/MISSING') == -5
        assert m.open('TEST0:/DEMO', CREATE) == -EXISTS
        fd0 = m.open('test0:/DEMO')
        fd1 = m.open('TEST1:/DEMO')
        assert (fd0, fd1) == (5,4), (fd0, fd1)
        assert m.open('TEST0:/DEMO') == -BUSY
        assert m.open('TEST1:/DEMO') == -BUSY
        assert m.read_file(fd0, 0) == (0,b'')
        assert m.read_file(fd0, 2, buffer=0x7fff) == (INVALID,b'')
        assert write(m, fd0, b'x') == (BADF,0)
        assert m.read_file(fd0, 2, irq_off=True) == (0,b'VO')
        assert m.fgetc(fd0) == ord('L')
        assert m.read_file(fd0, 20) == (0,b'UME 0')
        assert m.read_file(fd0, 20) == (0,b'')
        assert m.read_file(fd1, 20) == (0,b'VOLUME 1')
        m.shell('XDEL MOCKFS', b'?IN USE')
        assert m.close_fd(fd0) == 0
        m.shell('XDEL ALL', b'?REFUSED')
        m.shell('XBANK 7', b'EXRAM OK')
        # Legacy close goes through the same provider.
        m.go(bytes((0xA2,fd1,0x20,0x57,0xff,0x60)))
        assert m.read_file(fd1,1) == (BADF,b'')
        fd = m.open('TEST0:/DEMO', REPLACE)
        assert fd == 5
        assert m.read_file(fd,1) == (BADF,b'')
        assert write(m,fd,b'') == (0,0)
        assert write(m,fd,b'',buffer=0x7fff,count=2) == (INVALID,0)
        assert write(m,fd,b'hello') == (0,5)
        assert write(m,fd,bytes(range(40))) == (8,27)  # partial prefix, full
        assert m.close_fd(fd) == 0
        fd = m.open('TEST0:/DEMO')
        assert m.read_file(fd,40) == (0,b'hello'+bytes(range(27)))
        assert m.close_fd(fd) == 0
        fd = m.open('TEST1:/DEMO')
        assert m.read_file(fd,20) == (0,b'VOLUME 1')
        assert m.close_fd(fd,12) == 0
        assert m.bank() == bank
        # FIO_INIT aborts and releases external descriptors, preserving mounts.
        assert m.open('TEST0:/DEMO') == 5
        m.go(bytes((0x20,0x51,0xff,0x60)))
        assert m.read_file(5,1) == (BADF,b'')
        fd = m.open('TEST0:/DEMO')
        assert fd == 5 and m.close_fd(fd) == 0
        m.shell('XDEL MOCKFS', b'EXRAM OK')
        assert m.open('TEST0:/DEMO') == -VOLUME
        assert m.open('TEST1:/DEMO') == -VOLUME
        # Reused module slot must not inherit registrations or handles.
        send_image(m,image)
        fd = m.open('TEST0:/DEMO')
        assert m.read_file(fd,20) == (0,b'VOLUME 0')
        assert m.close_fd(fd)==0
        m.shell('XDEL ALL', b'EXRAM OK')
        assert m.open('TEST0:/DEMO') == -VOLUME
        with tempfile.TemporaryDirectory() as d:
            path = Path(d)
            send_image(m,alternate(path,'MOCKBAD','MOCK_BAD_COUNT=1'))
            fd = m.open('TEST0:/DEMO')
            assert m.read_file(fd,8) == (9,b'')   # impossible done rejected
            assert m.close_fd(fd) == 0
            m.shell('XDEL MOCKBAD',b'EXRAM OK')
            send_image(m,alternate(path,'MOCKABRT','MOCK_REFUSE_ABORT=1'))
            fd = m.open('TEST0:/DEMO')
            assert m.close_fd(fd,12) == BUSY
            m.go(bytes((0x20,0x51,0xff,0x60)))
            m.shell('XDEL MOCKABRT',b'?IN USE')
            assert m.read_file(fd,8)==(0,b'VOLUME 0')
            assert m.close_fd(fd)==0
            m.shell('XDEL MOCKABRT',b'EXRAM OK')
        send_image(m,image)
        send_image(m,(examples/'VFSPTEST.P65').read_bytes())
        for _ in range(3):
            m.shell('XRUN VFSPTEST',b'VFSPTEST PASS')
        m.shell('XDEL MOCKFS',b'EXRAM OK')
        m.shell('XRUN VFSPTEST',b'VFSPTEST FAIL: $F3')
        m.shell('XDEL ALL',b'EXRAM OK')
    finally:
        m.close()


def test_shared_descriptors(cli,rom,examples):
    m = Machine(cli,rom,sd=True)
    try:
        m.command(f"sd-import-p65 /MOCKFS.P65 {examples/'MOCKFS.P65'}")
        m.shell('XLOAD SD:/MOCKFS.P65',b'EXRAM OK')
        m.poke(0x3000,b'RAM DATA')
        m.shell('SAVE DATA 3000 0008 DATA',b'Saved.')
        a = m.open('TEST0:/DEMO')
        b = m.open('TEST1:/DEMO')
        r = m.open('RAM:/DATA')
        assert (a,b,r)==(5,4,3)
        assert m.open('SD:/SHARED.BIN',CREATE)==-BUSY
        assert m.read_file(r,8)==(0,b'RAM DATA')
        assert m.close_fd(r)==0
        sd = m.open('SD:/SHARED.BIN',CREATE)
        assert sd==3
        assert write(m,sd,b'SD DATA')==(0,7)
        assert m.read_file(a,8)==(0,b'VOLUME 0')
        assert m.read_file(b,8)==(0,b'VOLUME 1')
        assert m.close_fd(sd)==0
        sd = m.open('SD:/SHARED.BIN')
        assert m.read_file(sd,8)==(0,b'SD DATA')
        for fd in (a,b,sd):
            assert m.close_fd(fd)==0
        m.shell('XDEL MOCKFS',b'EXRAM OK')
    finally:
        m.close()


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--rom',type=Path,required=True)
    p.add_argument('--examples',type=Path,required=True)
    a = p.parse_args()
    for banks in (8,32):
        test(a.cli,a.rom,a.examples,banks)
        print(f'VFS providers acceptance passed ({banks} EXRAM banks).')
    test_shared_descriptors(a.cli,a.rom,a.examples)
    print('Shared RAM / SD / external provider descriptor acceptance passed.')
