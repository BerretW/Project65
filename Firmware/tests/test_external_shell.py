"""External-shell boot, fallback, VFS migration, and nested foreground calls."""
import argparse
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from test_p65 import Studio
from test_vfs import Machine
from test_fat12 import load
from test_fdc_universal import format_request
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"tools"))
from build_identity import image_identity
from p65_format import parse_image, build_image

class BootMachine(Machine):
    def __init__(self, cli, rom, **kwargs):
        # Populate the card before the first CPU instruction executes.
        Studio.__init__(self, cli, rom, **kwargs)

def boot_test(cli, rom, examples):
    m = BootMachine(cli, rom, banks=8, sd=True)
    try:
        for name in ('SHELL', 'HELLO', 'BASIC'):
            m.command(f'sd-import-p65 /{name}.P65 {(examples / (name + ".P65")).resolve()}')
        banner = m.until_prompt(b'')
        assert b'AppartusOS SHELL.P65' in banner, banner
        assert m.read(0xffe6,5) == b'SHLL\x01'
        shell_bank = m.bank()
        m.shell('HELP', b'COPY <src> <dst>')
        m.shell('XLIST', b'APP 01 SHELL')
        module = (examples/'SHELL.P65').read_bytes()
        provenance = image_identity(module)
        ver = m.shell('VER', b'ROM F 4MHz GIT')
        expected_crc = f"CRC32 {parse_image(module).image_crc32:08X}".encode()
        m.shell('XINFO SHELL', expected_crc)
        info = m.shell('XVER SHELL', expected_crc)
        if provenance:
            assert provenance.commit.encode() in ver, ver
            assert b'GIT ' + provenance.commit.encode() + (b' DIRTY' if provenance.dirty else b' CLEAN') in info, info
        else:
            assert b'GIT UNKNOWN' in info, info
        assert m.bank() == shell_bank
        m.shell('XVER MISSING', b'?NO SUCH P65')
        m.shell('COPY SD:/HELLO.P65 RAM:/HELLO', b'Copied.')
        m.shell('DIR RAM:/', b'HELLO')
        m.shell('XLOAD RAM:/HELLO', b'EXRAM OK')
        assert m.bank() == shell_bank
        m.shell('XRUN HELLO', b'HELLO FROM P65')
        assert m.bank() == shell_bank
        m.shell('XDEL HELLO', b'EXRAM OK')
        m.shell('XRUN SD:/HELLO.P65', b'HELLO FROM P65')
        assert m.bank() == shell_bank
        result = m.shell('XRUN SD:/MISSING.P65', b'?VFS 05')
        assert b'HELLO FROM P65' not in result, result
        m.shell('XDEL HELLO', b'EXRAM OK')
        m.shell('XRUN RAM:/HELLO', b'HELLO FROM P65')
        assert m.bank() == shell_bank
        m.shell('XLOAD SD:/SHELL.P65', b'?CONFLICT')
        m.shell('XLOAD SD:/BASIC.P65', b'EXRAM OK')
        result = m.send('BASIC\r', 1000000)
        assert b'BASIC>' in result, result
        assert b'HELLO' in m.send('PRINT "HELLO"\r', 1000000)
        m.until_prompt(b'BYE\r')
        assert m.bank() == shell_bank
        m.shell('IRQ', b'IRQ OK')
        m.shell('XBANK 7', b'?EXIT TO ROM MONITOR')
        assert m.bank() == shell_bank
        m.shell('XDEL SHELL', b'?IN USE')
        m.shell('XDEL ALL', b'EXRAM OK')
        result = m.shell('XLIST', b'SHELL')
        assert b'HELLO' not in result and b'BASIC' not in result
        m.shell('COPY SD:/HELLO.P65 RAM:/AGAIN', b'Copied.')
        result = m.shell('COPY RAM:/AGAIN RAM:/AGAIN', b'?VFS 06')
        assert b'Copied.' not in result
        # Warm reset reuses the already resident shell (no second slot).
        m.shell('RESET', b'AppartusOS SHELL.P65')
        assert m.shell('XLIST').count(b'APP 01 SHELL') == 1
        m.shell('EXIT', b'ROM monitor.')
        m.shell('HELP', b'ROM MONITOR')
        m.shell('XDEL SHELL', b'EXRAM OK')
        m.shell('XLIST', b'NO P65')
    finally:
        m.close()

def version_test(cli, rom, examples):
    m = BootMachine(cli, rom, banks=8, sd=True)
    try:
        for name in ('SHELL','BANKDEMO'):
            m.command(f'sd-import-p65 /{name}.P65 {(examples/(name+".P65")).resolve()}')
        m.until_prompt(b'')
        bank = m.bank()
        m.shell('XLOAD SD:/BANKDEMO.P65', b'EXRAM OK')
        image = (examples/'BANKDEMO.P65').read_bytes()
        identity = image_identity(image)
        out = m.shell('XVER BANKDEMO', f"CRC32 {parse_image(image).image_crc32:08X}".encode())
        assert (identity.commit.encode() if identity else b'GIT UNKNOWN') in out, out
        legacy = build_image([bytes(64)+b'\x60'], 'OLD', 0, 0x8040)
        load(m, legacy)
        m.shell('XVER OLD', b'GIT UNKNOWN')
        m.shell('XRUN OLD', b'EXRAM OK')
        assert m.bank() == bank
    finally:
        m.close()

def xsave_test(cli, rom, examples):
    m = BootMachine(cli, rom, banks=8, sd=True)
    try:
        for name in ('SHELL', 'HELLO', 'BANKDEMO', 'COUNTER'):
            m.command(f'sd-import-p65 /{name}.P65 {(examples/(name+".P65")).resolve()}')
        m.until_prompt(b'')
        shell_bank = m.bank()
        m.shell('HELP', b'XSAVE')
        m.shell('XSAVE MISSING SD:/NO.P65', b'?NO SUCH P65')
        m.shell('XSAVE SHELL SD:/SHELL.P65', b'?VFS 06')
        m.shell('XSAVE SHELL SD:/NEWSHELL.P65', b'P65 saved.')
        m.shell('XLOAD SD:/HELLO.P65', b'EXRAM OK')
        m.shell('XSAVE 2 SD:/NEWHELLO.P65', b'P65 saved.')
        m.shell('XSAVE HELLO RAM:/HBACK', b'P65 saved.')
        m.shell('XSAVE HELLO RAM:/HBACK', b'?VFS 06')
        m.shell('XSAVE HELLO RAM:/HBACK EXTRA', b'?Args.')
        # Compare actual file content (including the P65 header).
        for path in ('SD:/NEWHELLO.P65', 'RAM:/HBACK'):
            fd = m.open(path)
            assert fd > 0
            data = bytearray()
            while True:
                error, chunk = m.read_file(fd, 128)
                assert not error, (path, error)
                if not chunk:
                    break
                data.extend(chunk)
            assert data == (examples/'HELLO.P65').read_bytes(), (path, data)
            assert m.close_fd(fd) == 0
        m.shell('XLOAD SD:/HELLO.P65', b'EXRAM OK')
        m.shell('XSAVE HELLO SD:/AMBIG.P65', b'?AMBIGUOUS NAME')
        m.shell('XDEL 3', b'EXRAM OK')
        # Occupy bank 2, free bank 1, then load a two-bank module in 1 and 3.
        m.shell('XLOAD SD:/COUNTER.P65', b'EXRAM OK')
        m.shell('XDEL HELLO', b'EXRAM OK')
        m.shell('XLOAD SD:/BANKDEMO.P65', b'EXRAM OK')
        m.shell('XSAVE BANKDEMO SD:/NEWBANK.P65', b'P65 saved.')
        m.shell('XDEL BANKDEMO', b'EXRAM OK')
        m.shell('XRUN SD:/NEWBANK.P65', b'HELLO FROM BANK 1')
        m.shell('XDEL BANKDEMO', b'EXRAM OK')
        # Runtime image changes are not silently re-signed as original files.
        m.shell('XRUN COUNTER', b'RUN COUNT')
        m.shell('XSAVE COUNTER SD:/CHANGED.P65', b'?P65 IMAGE CHANGED')
        assert b'CHANGED.P65' not in m.shell('DIR SD:/')
        assert m.bank() == shell_bank
        # The exported shell must boot with the original kernel and ABI.
        m.shell('EXIT', b'ROM monitor.')
        m.shell('XDEL SHELL', b'EXRAM OK')
        m.shell('XLOAD SD:/NEWSHELL.P65', b'EXRAM OK')
        m.shell('XRUN SHELL', b'AppartusOS SHELL.P65')
        m.shell('HELP', b'XSAVE')
    finally:
        m.close()

def fallback_test(cli, rom, examples, sd):
    m = BootMachine(cli, rom, banks=8, sd=sd)
    try:
        banner = m.until_prompt(b'')
        assert b'AppartusOS SHELL.P65' not in banner, banner
        m.shell('HELP', b'ROM MONITOR')
        m.shell('XLIST', b'NO P65')
        load(m, (examples/'SHELL.P65').read_bytes())
        m.shell('XRUN SHELL', b'AppartusOS SHELL.P65')
        m.shell('HELP', b'COPY <src> <dst>')
        if sd:
            # Install exactly as on real hardware: XMODEM -> XRUN -> XSAVE.
            m.shell('XSAVE SHELL SD:/SHELL.P65', b'P65 saved.')
        m.shell('EXIT', b'ROM monitor.')
        m.shell('XDEL SHELL', b'EXRAM OK')
        m.shell('XLIST', b'NO P65')
        if sd:
            m.shell('RESET', b'AppartusOS SHELL.P65')
            m.shell('XLIST', b'APP 01 SHELL')
    finally:
        m.close()

def boot_guard_test(cli, rom, examples):
    # SD may exist on machines without EXRAM: do not attempt to load a shell.
    m = BootMachine(cli, rom, exram=False, sd=True)
    try:
        m.command(f'sd-import-p65 /SHELL.P65 {(examples/"SHELL.P65").resolve()}')
        result = m.until_prompt(b'')
        assert b'AppartusOS SHELL.P65' not in result, result
        m.shell('HELP', b'ROM MONITOR')
    finally:
        m.close()
    # Escape overrides even a valid boot image.
    m = BootMachine(cli, rom, banks=8, sd=True)
    try:
        m.command(f'sd-import-p65 /SHELL.P65 {(examples/"SHELL.P65").resolve()}')
        m.command('serial-send 1b')
        result = m.until_prompt(b'')
        assert b'AppartusOS SHELL.P65' not in result, result
        m.shell('HELP', b'ROM MONITOR')
        m.shell('XLIST', b'NO P65')
        m.shell('RESET', b'AppartusOS SHELL.P65')
        m.shell('EXIT', b'ROM monitor.')
    finally:
        m.close()
    # Valid P65 but wrong module identity is rejected before activation.
    for name in ('HELLO', 'FDC'):
        m = BootMachine(cli, rom, banks=8, sd=True)
        try:
            m.command(f'sd-import-p65 /SHELL.P65 {(examples/(name+".P65")).resolve()}')
            result = m.until_prompt(b'')
            assert b'AppartusOS SHELL.P65' not in result, result
            m.shell('XLIST', b'NO P65')
            m.shell('HELP', b'ROM MONITOR')
        finally:
            m.close()

def floppy_test(cli, rom, examples):
    with TemporaryDirectory() as d:
        disk = Path(d)/'blank.img'
        disk.write_bytes(bytes(360*1024))
        m = BootMachine(cli, rom, banks=8, sd=True)
        try:
            for name in ('SHELL','HELLO'):
                m.command(f'sd-import-p65 /{name}.P65 {(examples/(name+".P65")).resolve()}')
            m.until_prompt(b'')
            m.command('fdc on')
            m.command(f'fdc insert {disk}')
            load(m,(examples/'FDC.P65').read_bytes())
            format_request(m,'360K',b'Y',b'FORMAT FD0 OK')
            load(m,(examples/'FAT12.P65').read_bytes())
            m.shell('FDCINFO', b'FDCINFO DONE')
            m.shell('COPY SD:/HELLO.P65 FD0:/LONGFILENAME.P65',b'Copied.')
            m.shell('DIR FD0:/', b'LONGFILENAME.P65')
            m.shell('XRUN FD0:/LONGFILENAME.P65',b'HELLO FROM P65')
            m.shell('XSAVE HELLO FD0:/XSAVELONGNAM.P65', b'P65 saved.')
            m.shell('XSAVE HELLO FD0:/XSAVELONGNAM.P65', b'?VFS 06')
            m.shell('XDEL HELLO', b'EXRAM OK')
            m.shell('XRUN FD0:/XSAVELONGNAM.P65', b'HELLO FROM P65')
            m.shell('COPY FD0:/LONGFILENAME.P65 RAM:/HELLO',b'Copied.')
            m.shell('DIR RAM:/',b'HELLO')
        finally:
            m.close()

def legacy_test(cli, rom, examples):
    m = Machine(cli, rom, banks=8, sd=False)
    try:
        load(m, (examples/'SHELL.P65').read_bytes())
        m.shell('XRUN SHELL', b'?EXTERNAL SHELL ABI REQUIRED')
        m.shell('XDEL SHELL', b'EXRAM OK')
    finally:
        m.close()

if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--cli', type=Path, required=True)
    p.add_argument('--rom', type=Path, required=True)
    p.add_argument('--legacy-rom', type=Path, required=True)
    p.add_argument('--examples', type=Path, required=True)
    a = p.parse_args()
    boot_test(a.cli, a.rom, a.examples)
    version_test(a.cli, a.rom, a.examples)
    xsave_test(a.cli, a.rom, a.examples)
    fallback_test(a.cli, a.rom, a.examples, False)
    fallback_test(a.cli, a.rom, a.examples, True)
    boot_guard_test(a.cli, a.rom, a.examples)
    floppy_test(a.cli, a.rom, a.examples)
    legacy_test(a.cli, a.legacy_rom, a.examples)
    print('EXTERNAL SHELL PASS')
