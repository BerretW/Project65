"""Regression for copied fixed-RAM IRQ handlers and IRQ storm containment."""
import argparse
from pathlib import Path
from test_vfs import Machine
from test_fat12 import load
from p65_format import build_image

def image(name, line=6, legacy=False):
    bank = bytearray(0xA0)
    # Main: TAKE, store coalesced flag and carry, then return.
    bank[0x40:0x50] = bytes.fromhex(f'A2{line:02X}20D8FF8D023008688D03301860EA')
    # Init: bind current module to line; source address $8080 or legacy mask.
    bank[0x60:0x68] = bytes.fromhex(
        f'A930A0FEA2{line:02X}20D2' if legacy else f'A980A080A2{line:02X}20E0')
    bank[0x68:0x6A] = bytes.fromhex('FF60')
    # A=0 ACK, A=1 quiesce. Test-only counters in fixed RAM.
    # INC counters indexed by A, then write device's ACK port.
    code = bytes.fromhex('AAFE0030A9008D30C01860')
    bank[0x80:0xA0] = code.ljust(32, b'\xea')
    return build_image([bank], name, 0, 0x8040, init_address=0x8060)

def test(cli, rom):
    m = Machine(cli, rom, banks=8)
    try:
        assert m.read(0xffdb, 5) == b'IRQA\x01'
        m.shell('IRQ', b'IRQ OK')
        load(m, image('IRQTEST'))
        m.poke(0x3000, bytes(4))
        m.shell('XBANK 7')
        bank = m.bank()
        m.command('irq 6 1 C030')
        m.output(10000)
        assert m.read(0x3000, 2) == b'\x01\x00'
        assert m.bank() == bank
        m.shell('IRQ', b'IRQ OK')
        m.shell('XRUN IRQTEST', b'EXRAM OK')
        assert m.read(0x3002, 1) == b'\x01'
        m.shell('XRUN IRQTEST', b'EXRAM OK')
        assert m.read(0x3002, 1) == b'\x00'
        # No ACK response: bounded ISR, prompt still available.
        m.command('irq 6 1')
        m.output(10000)
        m.shell('IRQ', b'IRQ FAULT 06')
        assert m.command('status')['registers']['p'] & 4
        m.command('irq 6 0')
        m.shell('IRQ ON', b'IRQ OK')
        assert not m.command('status')['registers']['p'] & 4
        m.shell('XDEL IRQTEST', b'EXRAM OK')
        assert m.read(0x3001, 1) == b'\x01'
        # Removed registration: the interrupt now faults instead of calling freed code.
        m.command('irq 6 1')
        m.output(10000)
        m.shell('IRQ', b'IRQ FAULT 06')
        m.command('irq 6 0')
        m.shell('IRQ ON', b'IRQ OK')
        # Legacy mask API remains functional.
        load(m, image('IRQOLD', 4, True))
        m.command('irq 4 1 C030')
        m.output(10000)
        m.shell('IRQ', b'IRQ OK')
        m.shell('XRUN IRQOLD', b'EXRAM OK')
        assert m.read(0x3002, 1) == b'\x01'
        m.shell('XDEL IRQOLD', b'EXRAM OK')
        # Unknown source and recovery.
        m.command('irq 5 1')
        m.output(10000)
        m.shell('IRQ', b'IRQ FAULT 05')
        m.command('irq 5 0')
        m.shell('IRQ ON', b'IRQ OK')
        print('IRQ device ACK, pending, bank, unload, legacy and containment PASS')
    finally:
        m.close()

if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--cli', type=Path, required=True)
    p.add_argument('--rom', type=Path, required=True)
    a = p.parse_args()
    test(a.cli, a.rom)
