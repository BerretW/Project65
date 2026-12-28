"""Read-only hardware diagnostic against the emulated PC floppy profiles."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from test_vfs import Machine
from test_fat12 import load
from test_floppy_formats import disk, PROFILES


def test(cli, rom, examples):
    app = (examples / 'FDCINFO.P65').read_bytes()
    with TemporaryDirectory() as d:
        path = Path(d) / 'disk.img'
        m = Machine(cli, rom, banks=8, sd=False)
        try:
            m.command('fdc on')
            load(m, app)
            for profile in PROFILES:
                driver, total, spt, *_ = profile
                image = disk(profile, (examples / 'VFSFIX.BIN').read_bytes())
                path.write_bytes(image)
                m.command(f'fdc insert {path}')
                m.command(f'fdc double-step {int(driver == "FDC360HD")}')
                protected = driver == 'FDC360HD'
                m.command(f'fdc wp {int(protected)}')
                result = m.shell('XRUN FDCINFO', b'FDCINFO DONE')
                print(result.decode('ascii', 'replace'))
                assert b'CONTROLLER VERSION 90' in result, result
                assert (b' WP' in result) == protected, result
                assert b'BOOT SIGNATURE 55AA' in result, result
                assert f'TOTAL={total:04X}'.encode() in result, result
                assert f'SPT={spt:04X}'.encode() in result, result
                assert f'BPB/RATE DRIVER CANDIDATE: {driver}.P65'.encode() in result, result
                assert b'SAMPLED SECTOR IDS: ' + b''.join(f'{r:02X} '.encode() for r in range(1, spt+1)) in result, result
                assert (b'DOUBLE STEP LIKELY' if driver == 'FDC360HD' else b'SINGLE STEP LIKELY') in result, result
                m.command(f'fdc save {path}')
                assert path.read_bytes() == image
                assert m.read(0xC0E2, 1) == b'\x04'
            m.command('fdc eject')
            m.command('fdc double-step 0')
            result = m.shell('XRUN FDCINFO', b'FDCINFO DONE')
            assert b'NO READABLE IDS' in result, result
            assert m.read(0xC0E2, 1) == b'\x04'
            load(m, (examples/'FDC.P65').read_bytes())
            m.shell('XRUN FDCINFO', b'FDCINFO DONE')
            m.shell('FDCINFO', b'FDCINFO DONE')
            load(m,(examples/'FDCTEST.P65').read_bytes())
            m.shell('XRUN FDCTEST',b'FDCTEST PASSED')
            m.shell('XDEL FDCTEST',b'EXRAM OK')
            m.shell('XDEL FDC', b'EXRAM OK')
            m.command('fdc off')
            m.shell('XRUN FDCINFO', b'NO COMPATIBLE 82077AA RESPONSE')
        finally:
            m.close()
    print('FDCINFO PASS')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('cli', 'rom', 'examples'):
        parser.add_argument('--'+name, type=Path, required=True)
    args = parser.parse_args()
    test(args.cli, args.rom, args.examples)
