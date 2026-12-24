"""Assemble the P65 examples using ca65 and ld65 on PATH."""

import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

SOURCE = Path(__file__).resolve().parent
FIRMWARE = SOURCE.parents[1]
sys.path.insert(0, str(FIRMWARE.parent / "tools"))
from p65_format import BANK_SIZE, build_image


def build(output):
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as work:
        work = Path(work)

        def assemble(name, first):
            obj, raw = work / (name + ".o"), work / (name + ".bin")
            subprocess.run(["ca65", "-I", str(FIRMWARE / "src"),
                            str(SOURCE / (name + ".asm")), "-o", str(obj)], check=True)
            cfg = FIRMWARE / "config" / ("p65_bank0.cfg" if first else "p65_bank.cfg")
            subprocess.run(["ld65", "-C", str(cfg), str(obj), "-o", str(raw)], check=True)
            return raw.read_bytes()

        hello = assemble("hello", True)
        bankdemo = assemble("bankdemo", True).ljust(BANK_SIZE, b"\0")
        vgademo = assemble("vgademo", True).ljust(BANK_SIZE, b"\0")
        for name, banks, hardware in (
            ("HELLO", [hello], 0),
            ("BANKDEMO", [bankdemo, assemble("bank1", False)], 0),
            ("VGADEMO", [vgademo, assemble("vga1", False)], 2),
            ("FULL512", [hello.ljust(BANK_SIZE, b"\0")] + [bytes(BANK_SIZE)] * 30
             + [bytes(BANK_SIZE - 1) + b"\xA5"], 0),
        ):
            (output / (name + ".P65")).write_bytes(build_image(banks, name, 0, 0x8040,
                                                            required_hardware=hardware))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    build(parser.parse_args().output)
