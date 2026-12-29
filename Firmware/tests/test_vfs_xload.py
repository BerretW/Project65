"""Qualified XLOAD via native RAM/SD and resident FAT12, including rollback."""
import argparse
import hashlib
import subprocess
from pathlib import Path
import tempfile
from test_fat12 import floppy, load
from test_vfs import Machine, build_image
from p65_format import MODULE_TYPES
from build_identity import FOOTER_SIZE, image_identity

def disk(payload):
    # Three fragmented clusters, including a FAT entry split across sectors.
    image = floppy(payload)
    image[20*512:20*512+11] = b'HELLO   P65'
    return image

def rejected(m, command, expected=b'?'):
    before = m.shell('XMAP')
    modules = m.shell('XLIST')
    bank = m.bank()
    result = m.shell(command, expected)
    assert b'EXRAM OK' not in result, result
    assert m.shell('XMAP') == before
    assert m.shell('XLIST') == modules
    assert m.bank() == bank

def mock_image(work, examples, *defines):
    root = Path(__file__).resolve().parents[2]
    obj = work/'mock.o'
    raw = work/'mock.bin'
    flags = [x for define in defines for x in ('-D',define)]
    # The mock provider has two 128-byte files and byte-sized offsets.
    # Keep its deliberately tiny test fixture independent of optional metadata.
    fixture = (examples/'HELLO.P65').read_bytes()
    if image_identity(fixture):
        fixture = build_image([fixture[:-FOOTER_SIZE]], 'HELLO', 0, 0x8040)
    (work/'HELLO.P65').write_bytes(fixture)
    subprocess.run(['ca65','-I',str(root/'Firmware/src'),'--bin-include-dir',
                    str(work.resolve()),'-D','MOCK_XLOAD=1',*flags,
                    str(root/'examples/p65/mockfs.asm'),'-o',str(obj)],check=True)
    subprocess.run(['ld65','-C',str(root/'Firmware/config/p65_bank0.cfg'),
                    str(obj),'-o',str(raw)],check=True)
    return build_image([raw.read_bytes()],'MOCKLOAD',0,0x8040,
                       module_type=MODULE_TYPES['driver'],init_address=0x8043,
                       shutdown_address=0x8046,extension_address=0x8049)


def test_mock(cli,rom,examples,work):
    m=Machine(cli,rom,banks=32,sd=False)
    try:
        # Short transfers (17 B) must be coalesced even for the first header.
        load(m,mock_image(work,examples))
        m.shell('XLOAD TEST0:/DEMO',b'EXRAM OK')
        m.shell('XRUN HELLO',b'HELLO FROM P65')
        m.shell('XDEL HELLO',b'EXRAM OK')
        m.shell('XDEL MOCKLOAD',b'EXRAM OK')
        # CLOSE refusal followed by successful ABORT must roll back.
        load(m,mock_image(work,examples,'MOCK_REFUSE_CLOSE=1'))
        rejected(m,'XLOAD TEST0:/DEMO',b'?VFS 04')
        assert m.open('TEST0:/DEMO')==5
        assert m.close_fd(5,12)==0
        m.shell('XDEL MOCKLOAD',b'EXRAM OK')
        # When both cleanup operations fail, retain exactly the live pin
        # and expose its public descriptor instead of claiming success.
        load(m,mock_image(work,examples,'MOCK_REFUSE_CLOSE=1','MOCK_REFUSE_ABORT=1'))
        rejected(m,'XLOAD TEST0:/DEMO',b'?VFS 04 OPEN FD 05')
        m.shell('XDEL MOCKLOAD',b'?IN USE')
        assert m.open('TEST0:/DEMO')==-4
    finally:
        m.close()


def test(cli, rom, examples):
    hello = (examples/'HELLO.P65').read_bytes()
    # Valid image spanning several sectors and multiple loader chunks.
    payload = build_image([hello.ljust(1500,b'\xa5')], 'HELLO', 0, 0x8040)
    with tempfile.TemporaryDirectory() as d:
        path = Path(d)/'disk.img'
        img = disk(payload)
        path.write_bytes(img)
        m = Machine(cli, rom, banks=8, sd=True)
        try:
            rejected(m,'XLOAD FD0:/HELLO.P65',b'?VFS 02')
            m.command('fdc on')
            m.command(f'fdc insert {path}')
            load(m,(examples/'FDC.P65').read_bytes())
            load(m,(examples/'FAT12.P65').read_bytes())
            m.shell('XBANK 7',b'EXRAM OK')
            rejected(m,'XLOAD FD0:/MISSING.P65',b'?VFS 05')
            rejected(m,'XLOAD FD0:HELLO.P65',b'?VFS 01')
            fd=m.open('FD0:/HELLO.P65')
            assert fd==5
            rejected(m,'XLOAD FD0:/HELLO.P65',b'?VFS 04')
            assert m.read_file(fd,5)==(0,payload[:5])
            assert m.close_fd(fd)==0
            before = m.shell('XMAP')
            for _ in range(2):
                m.shell('XLOAD FD0:/HELLO.P65',b'EXRAM OK')
                assert m.bank()==7
                m.shell('XRUN HELLO',b'HELLO FROM P65')
                # XRUN restores entry bank; reselect known shell bank.
                m.shell('XBANK 7',b'EXRAM OK')
                m.shell('XDEL HELLO',b'EXRAM OK')
                assert m.shell('XMAP')==before
            assert hashlib.sha256(path.read_bytes()).digest()==hashlib.sha256(img).digest()
            m.command('fdc eject')
            rejected(m,'XLOAD FD0:/HELLO.P65',b'?VFS 03')
            for bad in (payload[:-1], payload+b'\x00',
                        payload[:700]+bytes([payload[700]^1])+payload[701:]):
                path.write_bytes(disk(bad))
                m.command(f'fdc insert {path}')
                rejected(m,'XLOAD FD0:/HELLO.P65',b'?EXRAM/P65 ERROR')
                fd=m.open('FD0:/HELLO.P65')
                assert fd==5 and m.close_fd(fd)==0
                m.command('fdc eject')
            path.write_bytes(img)
            m.command(f'fdc insert {path}')
            m.command('fdc fail 1331 3') # middle data sector; fails after allocation
            rejected(m,'XLOAD FD0:/HELLO.P65',b'?VFS 09')
            m.command('fdc fail 0 0')
            m.shell('XLOAD FD0:/HELLO.P65',b'EXRAM OK')
            m.shell('XDEL HELLO',b'EXRAM OK')
            m.shell('XDEL FAT12',b'EXRAM OK')
            m.shell('XDEL FDC',b'EXRAM OK')
            # Native RAM: multi-bank file checks destination pointer and bank crossing.
            bankdemo = (examples/'BANKDEMO.P65').read_bytes()
            # RAMDisk collects high banks; source is fixed RAM, not bank window.
            m.poke(0x2000,bankdemo)
            m.shell(f'SAVE BANKDEMO 2000 {len(bankdemo):04X} DATA',b'Saved.')
            m.shell('XLOAD RAM:/BANKDEMO',b'EXRAM OK')
            m.shell('XRUN BANKDEMO',b'RETURNED TO BANK 0')
            m.shell('XDEL BANKDEMO',b'EXRAM OK')
            m.shell('DEL BANKDEMO',b'Deleted.')
            # Explicit native SD via VFS; legacy path and serial retain old sources.
            m.command(f"sd-import-p65 /HELLO.P65 {(examples/'HELLO.P65').resolve()}")
            for command in ('XLOAD SD:/HELLO.P65','XLOAD HELLO.P65','XLOAD /HELLO.P65'):
                m.shell(command,b'EXRAM OK')
                m.shell('XRUN HELLO',b'HELLO FROM P65')
                m.shell('XDEL HELLO',b'EXRAM OK')
            m.command(f"sd-import-p65 /BANKDEMO.P65 {(examples/'BANKDEMO.P65').resolve()}")
            m.shell('XLOAD SD:/BANKDEMO.P65',b'EXRAM OK')
            m.shell('XRUN BANKDEMO',b'RETURNED TO BANK 0')
            m.shell('XDEL BANKDEMO',b'EXRAM OK')
            load(m,hello)
            m.shell('XRUN HELLO',b'HELLO FROM P65')
            m.shell('XDEL HELLO',b'EXRAM OK')
        finally:
            m.close()
        test_mock(cli,rom,examples,Path(d))
        # Native SD still works with the experimental ROM on a board without
        # EXRAM; module loading fails without leaving the SD session open.
        m=Machine(cli,rom,exram=False,sd=True)
        try:
            m.command(f"sd-import-p65 /HELLO.P65 {(examples/'HELLO.P65').resolve()}")
            m.shell('XLOAD SD:/HELLO.P65',b'?EXRAM/P65 ERROR')
            fd=m.open('SD:/HELLO.P65')
            assert fd==5 and m.read_file(fd,len(hello))==(0,hello)
            assert m.close_fd(fd)==0
        finally:
            m.close()
    print('VFS XLOAD PASS')

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--rom',type=Path,required=True)
    p.add_argument('--examples',type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
