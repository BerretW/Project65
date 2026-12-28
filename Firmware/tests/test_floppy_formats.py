"""Standard 360/720/1200/1440 KiB FAT12 profiles and 360 KiB double-step."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from test_vfs import Machine
from test_fat12 import load
from test_vfs_write import read_back, CREATE, REPLACE
from test_vfs_fatwrite import put
from test_vfs_dir import listing

PROFILES = (
    ("FDC360",720,9,2,112,2,0xfd),
    ("FDC720",1440,9,2,112,3,0xf9),
    ("FDC1200",2400,15,1,224,7,0xf9),
    ("FDC",2880,18,1,224,9,0xf0),
    ("FDC360HD",720,9,2,112,2,0xfd),
)

def link(fat, cluster, value=None):
    pos=cluster+cluster//2
    word=int.from_bytes(fat[pos:pos+2],"little")
    if value is None:
        return word>>4 if cluster&1 else word&0xfff
    word=(word&15)|(value<<4) if cluster&1 else (word&0xf000)|value
    fat[pos:pos+2]=word.to_bytes(2,"little")

def disk(profile, payload):
    _, total, spt, spc, root, fats, media=profile
    root_lba=1+2*fats
    data_lba=root_lba+root//16
    last=(total-data_lba)//spc+1
    image=bytearray(total*512)
    image[:11]=b'\xeb\x3c\x90P65 TEST'
    image[11:36]=bytes([0,2,spc,1,0,2,root,0,total&255,total>>8,media,fats,0,spt,0,2,0]+[0]*8)
    image[510:512]=b'\x55\xaa'
    fat=bytearray(fats*512)
    fat[:3]=bytes([media,255,255])
    # Fragmented file includes the last legal cluster (last cylinder).
    chain=[last, 4, 7][:((len(payload)+spc*512-1)//(spc*512))]
    for i,c in enumerate(chain):
        link(fat,c,chain[i+1] if i+1<len(chain) else 0xfff)
        start=(data_lba+(c-2)*spc)*512
        chunk=payload[i*spc*512:(i+1)*spc*512]
        image[start:start+len(chunk)]=chunk
    image[512:(1+fats)*512]=fat
    image[(1+fats)*512:root_lba*512]=fat
    pos=root_lba*512
    image[pos:pos+11]=b'VFSFIX  BIN'
    image[pos+11]=0x20
    image[pos+26:pos+28]=chain[0].to_bytes(2,'little')
    image[pos+28:pos+32]=len(payload).to_bytes(4,'little')
    return image

def test(cli, rom, examples):
    payload=(examples/'VFSFIX.BIN').read_bytes()
    for profile in PROFILES:
        driver,total,spt,spc,root,fats,media=profile
        with TemporaryDirectory() as d:
            path=Path(d)/'disk.img'
            initial=disk(profile,payload)
            path.write_bytes(initial)
            m=Machine(cli,rom,banks=8,sd=False)
            try:
                m.command('fdc on')
                m.command(f'fdc insert {path}')
                if driver=='FDC360HD':
                    m.command('fdc double-step 1')
                for module in (driver,'FAT12','FDCTEST'):
                    load(m,(examples/(module+'.P65')).read_bytes())
                m.shell('XRUN FDCTEST',b'FDCTEST PASSED')
                m.shell('XDEL FDCTEST',b'EXRAM OK')
                read_back(m,'FD0:/VFSFIX.BIN',payload)
                assert ('VFSFIX.BIN',0,len(payload)) in listing(m,'FD0:/')
                if driver=='FDC360HD':
                    assert m.open('FD0:/NEW.BIN',CREATE)==-7
                    m.command(f'fdc save {path}')
                    assert path.read_bytes()==initial
                    print(driver,"PASS (read-only)")
                    continue
                new=bytes((i*17+3)&255 for i in range(1500))
                name='LONGFILENAME.BIN'
                put(m,'FD0:/'+name,new)
                read_back(m,'FD0:/'+name,new)
                m.command(f'fdc save {path}')
                img=path.read_bytes()
                fat=img[512:(1+fats)*512]
                assert fat==img[(1+fats)*512:(1+2*fats)*512]
                root_lba=1+2*fats
                root_data=img[root_lba*512:(root_lba+root//16)*512]
                first=int.from_bytes(root_data[3*32+26:3*32+28],'little')
                assert first>=2
                cluster=first
                rebuilt=bytearray()
                while cluster<0xff8:
                    assert 2<=cluster<total
                    sector=root_lba+root//16+(cluster-2)*spc
                    rebuilt.extend(img[sector*512:(sector+spc)*512])
                    cluster=link(fat,cluster)
                assert rebuilt[:len(new)]==new
                put(m,'FD0:/'+name,b'new contents',REPLACE)
                read_back(m,'FD0:/'+name,b'new contents')
                m.command(f'fdc save {path}')
                img=path.read_bytes()
                fat=img[512:(1+fats)*512]
                assert link(fat,first)==0
                assert fat==img[(1+fats)*512:(1+2*fats)*512]
                # Reinsert from the independently inspected disk image.
                m.command('fdc eject')
                m.command(f'fdc insert {path}')
                read_back(m,'FD0:/'+name,b'new contents')
                if driver=='FDC1200':
                    # Same data rate but wrong declared geometry => no write.
                    m.shell('XDEL ALL',b'EXRAM OK')
                    load(m,(examples/'FDC1440.P65').read_bytes())
                    load(m,(examples/'FAT12.P65').read_bytes())
                    assert m.open('FD0:/WRONG.BIN',CREATE)==-12
            finally:
                m.close()
        print(driver,'PASS')

if __name__=='__main__':
    p=argparse.ArgumentParser()
    for arg in ('cli','rom','examples'):
        p.add_argument('--'+arg,type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
