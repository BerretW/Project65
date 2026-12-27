"""External BASIC text files via actual external VFS providers and native SD."""
import argparse
from pathlib import Path
import tempfile
from test_basic_p65 import command
from test_fat12 import floppy, load
from test_vfs import Machine

def test(cli, rom, examples):
    m = Machine(cli, rom, banks=8, sd=True)
    with tempfile.TemporaryDirectory() as d:
        work=Path(d)
        # Multiple floppy clusters and final line without a newline.
        lines=[f'{i} REM {"A"*45}' for i in range(10,210,10)]
        lines+=['300 PRINT "FLOPPY BASIC"','310 END']
        payload='\n'.join(lines).encode()
        disk=floppy(payload)
        disk[20*512:20*512+11]=b'PROGRAM BAS'
        path=work/'floppy.img'
        path.write_bytes(disk)
        try:
            m.command('fdc on')
            m.command(f'fdc insert {path}')
            for name in ('FDC','FAT12','MOCKFS','BASIC'):
                load(m,(examples/(name+'.P65')).read_bytes())
            m.shell('XBANK 7',b'EXRAM OK')
            m.shell('BASIC',b'BASIC>')
            command(m,'LOAD "FD0:/PROGRAM.BAS"',b'Loaded.',10000000)
            command(m,'RUN',b'FLOPPY BASIC')
            command(m,'SAVE "FD0:/PROGRAM.BAS"',b'File exists.',10000000)
            command(m,'N',b'BASIC>')
            command(m,'SAVE "FD0:/LONGPROGRAM1.BAS"',b'Saved.',10000000)
            command(m,'NEW',b'OK')
            command(m,'LOAD "FD0:/LONGPROGRAM1.BAS"',b'Loaded.',10000000)
            command(m,'RUN',b'FLOPPY BASIC')
            command(m,'LOAD "FD0:/MISSING.BAS"',b'?VFS 05',10000000)
            assert b'\r\n'.join(line.encode() for line in lines) in command(m,'LIST',b'BASIC>',5000000)
            m.command('fdc eject')
            command(m,'LOAD "FD0:/PROGRAM.BAS"',b'?VFS 03',10000000)
            command(m,'RUN',b'FLOPPY BASIC')
            m.command(f'fdc insert {path}')
            command(m,'LOAD "FD0:/PROGRAM.BAS"',b'Loaded.',10000000)
            command(m,'NEW',b'OK')
            command(m,'10 PRINT 123',b'BASIC>')
            # A writable external provider, not an SD-specific code path.
            command(m,'SAVE "TEST0:/DEMO"',b'File exists.')
            command(m,'Y',b'Saved.')
            command(m,'NEW',b'OK')
            command(m,'LOAD "TEST0:/DEMO"',b'Loaded.')
            command(m,'RUN',b'\r\n123\r\n')
            command(m,'LOAD "TEST1:/DEMO"',b'?VFS 0C')
            command(m,'RUN',b'\r\n123\r\n')
            # SAVE from inside a program: preserve FOR stack, variable and
            # statement position. Existing file must NOT prompt during RUN.
            command(m,'NEW',b'OK')
            for line in ['10 FOR I=1 TO 3','20 IF I=1 THEN SAVE "SD:/RUN.BAS": PRINT I',
                         '30 NEXT I','40 PRINT I','50 END']:
                command(m,line,b'BASIC>')
            result=command(m,'RUN',b'Ready.',10000000)
            assert b'Saved to SD.' in result and b'\r\n4\r\n' in result,result
            command(m,'RUN',b'?VFS 06',10000000)
            # Direct replacement explicitly confirms, and cancel leaves file unchanged.
            command(m,'SAVE "SD:/RUN.BAS"',b'File exists.')
            command(m,'N',b'Cancelled.')
            command(m,'BYE',b'EXRAM OK')
            assert m.bank()==7
            fd=m.open('SD:/RUN.BAS')
            assert fd>=3
            err,data=m.read_file(fd,4096)
            assert err==0 and b'20 IF I=1 THEN SAVE "SD:/RUN.BAS": PRINT I' in data,data
            assert m.close_fd(fd)==0
            # Text larger than the binary staging area: streaming parser
            # can still load it, while malformed/overflow input is atomic.
            big_lines=[f'{10000+i} REM '+('X'*56) for i in range(96)]
            big='\r\n'.join(big_lines).encode()+b'\r\n'
            assert len(big)>6144
            bigpath=work/'large.bas'
            bigpath.write_bytes(big)
            m.command(f'sd-import /LARGE.BAS {bigpath}')
            invalids=[b'10 PRINT 2\n10 END\n', b'65536 PRINT 2\n',
                      b'10 PRINT 1\n20 '+b'X'*100+b'\n',
                      b'10 PRINT 1\n\x00', b'10\n',
                      b'\n'.join(f'{10000+i} REM '.encode()+b'X'*70 for i in range(100))]
            for i,data in enumerate(invalids):
                bad=work/f'bad{i}.bas';bad.write_bytes(data)
                m.command(f'sd-import /BAD{i}.BAS {bad}')
            m.shell('BASIC',b'BASIC>')
            command(m,'LOAD "SD:/LARGE.BAS"',b'Loaded from SD.',10000000)
            listed=command(m,'LIST',b'BASIC>',10000000)
            assert b'\r\n'.join(s.encode() for s in big_lines) in listed
            for i in range(len(invalids)):
                command(m,f'LOAD "SD:/BAD{i}.BAS"',b'?VFS 0C',10000000)
                assert big_lines[0].encode() in command(m,'LIST',b'BASIC>',10000000)
            command(m,'BYE',b'EXRAM OK')
            assert m.open('FD0:/PROGRAM.BAS')==5
            assert m.close_fd(5)==0
            m.shell('XDEL BASIC',b'EXRAM OK')
            m.shell('XDEL FAT12',b'EXRAM OK')
            m.shell('XDEL FDC',b'EXRAM OK')
            m.shell('XDEL MOCKFS',b'EXRAM OK')
        finally:
            m.close()
    print('BASIC VFS PASS')

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--rom',type=Path,required=True)
    p.add_argument('--examples',type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
