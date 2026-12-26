"""Count CPU cycles of kernel routines through their fixed ABI addresses.

The same calls work with every AppartusOS build, so two ROMs can be compared.
Interrupts are disabled while a routine is measured; UART time is not modelled.
"""

import argparse
from pathlib import Path

from test_sprite_game import Studio


def measure(studio, setup, call):
    """Cycles from JSR to the instruction behind it."""
    program = b"\x78" + setup + bytes((0x20, call & 255, call >> 8)) + b"\xea\xea"
    studio.command("write 1800 " + program.hex())
    studio.command("set pc 1800")
    start = 0x1801 + len(setup)
    first = studio.command(f"run 100 {start:x}")["registers"]
    assert first["pc"] == start
    last = studio.command(f"run 1000000 {start + 3:x}")["registers"]
    assert last["pc"] == start + 3
    return last["cycles"] - first["cycles"]


def zero_page(**values):
    return b"".join(bytes((0xA9, value, 0x85, int(address[1:], 16)))
                    for address, value in values.items())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    args = parser.parse_args()
    studio = Studio(args.cli, args.rom)
    try:
        studio.command("run 500000")
        for size in (16, 256, 1024):
            setup = zero_page(z49=0, z4A=0x30, z4B=0, z4C=0x28, z4D=size & 255, z4E=size >> 8)
            print(f"copy {size} bytes down: {measure(studio, setup, 0xFF4E)} cycles")
        studio.command("write 3800 " + b"NAME\0".hex())
        for text, size in (("save new file, 1000 bytes", 1000), ("replace it", 1000)):
            setup = zero_page(z40=0, z41=0x30, z42=0, z43=0x38, z47=0, z49=0, z4A=0x30,
                              z4D=size & 255, z4E=size >> 8)
            print(f"{text}: {measure(studio, setup, 0xFF42)} cycles")
        print(f"find file: {measure(studio, zero_page(z42=0, z43=0x38), 0xFF3F)} cycles")
        print(f"print one character: {measure(studio, bytes((0xA9, 65)), 0xFF09)} cycles")
        print(f"PicoVGA character: {measure(studio, bytes((0xA9, 65)), 0xFF60)} cycles")
        print(f"read tick: {measure(studio, b'', 0xFF6C)} cycles")
    finally:
        studio.close()


if __name__ == "__main__":
    main()
