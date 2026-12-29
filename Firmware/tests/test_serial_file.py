"""Exact XMODEM-CRC VFS transfers without allocating module banks."""
import argparse
import binascii
from pathlib import Path
from tempfile import TemporaryDirectory
from test_external_shell import BootMachine
from test_p65 import frame
from test_fat12 import load
from test_fdc_universal import format_request
from p65_format import build_image

def receive(m, path, data, faults=False, steps=100000, replace=False):
    command = f"RECV {path} {len(data):08X}" + (" /Y" if replace else "")
    reply = m.send(command + "\r", 1000000)
    marker = f'FILE RECV {len(data):08X}\r\nC'.encode()
    for _ in range(120):
        if reply.endswith(marker):
            break
        assert b'?' not in reply, reply
        reply += m.output(100000)
    assert reply.endswith(marker), reply
    for i, pos in enumerate(range(0, len(data), 128), 1):
        block = frame(i & 255, data[pos:pos+128])
        if faults and i == 1:
            assert m.send(block[:-1] + bytes([block[-1] ^ 1]), steps) == b'\x15'
        reply = m.send(block, steps)
        for _ in range(120):
            if reply:
                break
            reply += m.output(100000)
        assert reply == b'\x06', (i, reply)
        if faults and i in (1, 256):
            assert m.send(block, steps) == b'\x06'
    result = m.until_prompt(b'\x04')
    assert result == b'\x06FILE RECEIVED\r\n> ', result

def download(m, path, data, faults=False, steps=100000):
    reply = m.send(f'SEND {path}\r', 1000000)
    for _ in range(120):
        if reply.endswith(b'FILE SEND\r\n'):
            break
        assert b'?' not in reply, reply
        reply += m.output(100000)
    assert reply.endswith(b'FILE SEND\r\n'), reply
    reply = m.send(b'C', steps)
    actual = bytearray()
    for i, pos in enumerate(range(0, len(data), 128), 1):
        for _ in range(120):
            if len(reply) >= 133:
                break
            reply += m.output(100000)
        expected = frame(i & 255, data[pos:pos+128])
        assert reply == expected, (i, len(reply), reply[:16])
        if faults and i in (1, 256):
            assert m.send(b'\x15', steps) == expected
        actual.extend(reply[3:131])
        reply = m.send(b'\x06', steps)
    for _ in range(120):
        if reply:
            break
        reply += m.output(100000)
    assert reply == b'\x04', reply
    result = m.until_prompt(b'\x06')
    checksum = binascii.crc_hqx(len(data).to_bytes(4, 'little'), 0)
    assert result == f'FILE SENT {len(data):08X} {checksum:04X}\r\n> '.encode(), result
    assert actual[:len(data)] == data

def test(cli, rom, examples):
    m = BootMachine(cli, rom, banks=8, sd=True)
    try:
        m.command(f'sd-import-p65 /SHELL.P65 {(examples/"SHELL.P65").resolve()}')
        m.until_prompt(b'')
        # More than the machine's TOTAL 128 KiB of EXRAM, not just free RAM.
        # A valid nine-bank P65 file is transported without loading/activating it.
        first = bytearray(16384)
        first[64] = 0x60
        big = build_image([first] + [bytes([i])*16384 for i in range(1,8)]
                          + [b'\x00\x1a\xff'*7], 'NINEBANK', 0, 0x8040)
        before = m.shell('XMAP')
        receive(m, 'SD:/NINEBANK.P65', big, faults=True)
        download(m, 'SD:/NINEBANK.P65', big, faults=True)
        assert m.shell('XMAP') == before
        assert b'NINEBANK' not in m.shell('XLIST')
        data = bytes(range(256)) + b'\x1a\x00\xff'
        receive(m, 'RAM:/RAW', data, faults=True)
        download(m, 'RAM:/RAW', data, faults=True)
        m.shell('RECV RAM:/RAW 00000001', b'?VFS 06')
        m.shell('RECV RAM:/BAD 00000XYZ', b'?Args.')
        m.shell('SEND SD:/MISSING.BIN', b'?VFS 05')
        # Early EOT must abort unpublished RAM output.
        assert m.send('RECV RAM:/SHORT 00000080\r',1000000).endswith(b'C')
        assert b'\x18\x18' in m.until_prompt(b'\x04')
        assert b'SHORT' not in m.shell('DIR RAM:/')
        # A canceled download releases its descriptor.
        assert m.send('SEND RAM:/RAW\r',1000000).endswith(b'FILE SEND\r\n')
        assert b'\x18\x18' in m.until_prompt(b'\x18')
        download(m, 'RAM:/RAW', data)
        receive(m, 'SD:/EMPTY.BIN', b'')
        download(m, 'SD:/EMPTY.BIN', b'')
        with TemporaryDirectory() as d:
            disk = Path(d)/'blank.img'
            disk.write_bytes(bytes(360*1024))
            m.command('fdc on')
            m.command(f'fdc insert {disk}')
            load(m,(examples/'FDC.P65').read_bytes())
            format_request(m,'360K',b'Y',b'FORMAT FD0 OK')
            load(m,(examples/'FAT12.P65').read_bytes())
            receive(m,'FD0:/SERIALDATA.BIN',data,steps=1000000)
            download(m,'FD0:/SERIALDATA.BIN',data,steps=1000000)
        print('SERIAL FILE SD/RAM/FAT12, nine-bank P65, retries, cancellation and exact lengths PASS')
    finally:
        m.close()

if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--cli',type=Path,required=True)
    p.add_argument('--rom',type=Path,required=True)
    p.add_argument('--examples',type=Path,required=True)
    a=p.parse_args()
    test(a.cli,a.rom,a.examples)
