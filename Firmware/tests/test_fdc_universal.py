"""One resident FDC for all native PC profiles, plus destructive format tests."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from test_vfs import Machine
from test_fat12 import load
from test_floppy_formats import disk, PROFILES
from test_vfs_write import read_back, CREATE
from test_vfs_fatwrite import put
from test_vfs_dir import listing


def format_request(m, label, answer, expected):
    result = m.send(f'FORMAT FD0: {label}\r', 1000000)
    for _ in range(120):
        if b'CONFIRM FORMAT FD0 (Y/N)? ' in result or result.endswith(b'> '):
            break
        result += m.output(2000000)
    assert b'CONFIRM FORMAT FD0 (Y/N)? ' in result, result
    result += m.send(answer, 1000000)
    for _ in range(500):
        if result.endswith(b'> '):
            break
        result += m.output(2000000)
    assert expected in result and result.endswith(b'> '), result
    assert m.read(0xC0E2, 1) == b'\x04'
    return result


def test(cli, rom, examples):
    payload = (examples/'VFSFIX.BIN').read_bytes()
    with TemporaryDirectory() as d:
        path = Path(d)/'disk.img'
        m = Machine(cli, rom, banks=8, sd=False)
        try:
            m.command('fdc on')
            load(m,(examples/'FDC.P65').read_bytes())
            assert m.read(0xC0E2, 1) == b'\x04', 'FDC must initialize with IRQ masked'
            load(m,(examples/'FAT12.P65').read_bytes())
            for profile in PROFILES:
                name,total,spt,spc,root,fats,media = profile
                image = disk(profile,payload)
                path.write_bytes(image)
                m.command(f'fdc insert {path}')
                m.command(f'fdc double-step {int(name=="FDC360HD")}')
                read_back(m,'FD0:/VFSFIX.BIN',payload)
                assert ('VFSFIX.BIN',0,len(payload)) in listing(m,'FD0:/')
                if name == 'FDC360HD':
                    assert m.open('FD0:/NEW.BIN',CREATE) == -7
                else:
                    put(m,'FD0:/NEW.BIN',payload)
                    read_back(m,'FD0:/NEW.BIN',payload)
                print(name,'AUTO PASS',flush=True)
            # A changed disk must not be silently selected for an old file handle.
            fd=m.open('FD0:/VFSFIX.BIN')
            assert fd > 0
            replacement=disk(PROFILES[1],payload)
            path.write_bytes(replacement)
            m.command('fdc double-step 0')
            m.command(f'fdc insert {path}')
            error,data=m.read_file(fd,512)
            assert error == 3 and not data, (error,data)
            m.close_fd(fd)
            read_back(m,'FD0:/VFSFIX.BIN',payload)
            # Restore the double-step disk for the format refusal and diagnostic.
            path.write_bytes(disk(PROFILES[-1],payload))
            m.command(f'fdc insert {path}')
            m.command('fdc double-step 1')
            m.shell('FORMAT FD0: 360K', b'XDEL FAT12 FIRST')
            m.shell('FDCINFO', b'DOUBLE STEP LIKELY')
            m.shell('XDEL FAT12', b'EXRAM OK')
            m.shell('FORMAT FD0: 360K', b'DETECTED MEDIA DIFFERS')
            m.command('fdc double-step 0')
            # All native profiles, deliberately without a readable BPB.
            for profile in PROFILES[:4]:
                name,total,spt,spc,root,fats,media = profile
                image = bytes([0xA7])*(total*512)
                path.write_bytes(image)
                m.command(f'fdc insert {path}')
                label=f'{total//2}K'
                if name == 'FDC360':
                    format_request(m,label,b'N',b'FORMAT CANCELLED')
                    m.command(f'fdc save {path}')
                    assert path.read_bytes()==image
                    m.command('fdc wp 1')
                    result = format_request(m,label,b'Y',b'ERROR 07')
                    assert b'FORMAT DIAG PHASE=02' in result, result
                    assert b' MSR=' in result and b'LAST ST0/1/2=' in result, result
                    m.command(f'fdc save {path}')
                    assert path.read_bytes()==image
                    m.command('fdc wp 0')
                    m.command('fdc fail-write 0 1')
                    result = format_request(m,label,b'Y',b'FORMAT FAILED')
                    assert b'FORMAT DIAG PHASE=04' in result, result
                    m.command(f'fdc save {path}')
                    assert path.read_bytes()==image
                format_request(m,label,b'Y',b'FORMAT FD0 OK')
                m.command(f'fdc save {path}')
                img=path.read_bytes()
                assert len(img)==len(image)
                assert img[510:512]==b'\x55\xaa'
                assert img[11:36]==disk(profile,payload)[11:36]
                fat=img[512:(1+fats)*512]
                assert fat[:3]==bytes([media,255,255])
                assert fat[3:]==bytes(len(fat)-3)
                assert fat==img[(1+fats)*512:(1+2*fats)*512]
                data_lba=1+2*fats+root//16
                assert img[(1+2*fats)*512:data_lba*512]==bytes(root*32)
                assert img[data_lba*512:]==bytes([0xE5])*(len(img)-data_lba*512)
                load(m,(examples/'FAT12.P65').read_bytes())
                assert listing(m,'FD0:/')==[]
                put(m,'FD0:/NEW.BIN',payload)
                read_back(m,'FD0:/NEW.BIN',payload)
                m.shell('XDEL FAT12',b'EXRAM OK')
                print(name,'FORMAT PASS',flush=True)
            m.shell('FORMAT FD0: BAD',b'?')
            assert m.read(0xC0E2,1)==b'\x04'
        finally:
            m.close()
    print('UNIVERSAL FDC PASS')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('cli','rom','examples'):
        parser.add_argument('--'+name, type=Path, required=True)
    args=parser.parse_args()
    test(args.cli,args.rom,args.examples)
