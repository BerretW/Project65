"""Assemble the P65 examples using ca65 and ld65 on PATH."""

import argparse
import binascii
from pathlib import Path
import subprocess
import sys
import tempfile

SOURCE = Path(__file__).resolve().parent
ROOT = SOURCE.parents[1]
FIRMWARE = ROOT / "Firmware"
sys.path.insert(0, str(ROOT / "tools"))
from ihex_gen import bin_to_ihex
from p65_format import BANK_SIZE, MODULE_TYPES, build_image
from build_identity import git_identity, stamp_image, describe_image


def build(output):
    identity = git_identity(ROOT)
    output.mkdir(parents=True, exist_ok=True)
    records = []

    def emit(filename, banks, name, *args, **kwargs):
        image = stamp_image(build_image(banks, name, *args, **kwargs), identity)
        (output / (filename + ".P65")).write_bytes(image)
        records.append(f"{filename}.P65 {describe_image(image)}")
    with tempfile.TemporaryDirectory() as work:
        work = Path(work)

        def assemble(name, first, config=None, flags=()):
            obj, raw = work / (name + ".o"), work / (name + ".bin")
            subprocess.run(["ca65", "-I", str(FIRMWARE / "src"), "--bin-include-dir", str(work),
                            *flags, str(SOURCE / (name + ".asm")), "-o", str(obj)], check=True)
            cfg = FIRMWARE / "config" / (config or ("p65_bank0.cfg" if first else "p65_bank.cfg"))
            subprocess.run(["ld65", "-C", str(cfg), str(obj), "-o", str(raw)], check=True)
            return raw.read_bytes()

        hello = assemble("hello", True)
        hwtest = assemble("hwtest", True)
        eetest = assemble("eetest", True)
        flashfs = assemble("flashfs", True)
        flashfmt = assemble("flashfmt", True)
        flashtst = assemble("flashtst", True)
        # Deterministic fixture read back by VFSTEST (generated there as well).
        fixture = bytes(((i * 13 + 5) ^ (i >> 8)) & 255 for i in range(1500))
        (output / "VFSFIX.BIN").write_bytes(fixture)
        vfstest = assemble("vfstest", True, flags=["-D", f"FIX_SIZE={len(fixture)}",
                                                   "-D", f"FIX_CRC={binascii.crc_hqx(fixture, 0)}"])
        loader = assemble("p65_fdc_loader", False, "p65_fdc_loader.cfg")
        (output / "FDC.hex").write_text("\n".join(bin_to_ihex(loader, 0x1800)) + "\n",
                                        encoding="ascii")
        (work / "p65_fdcload.bin").write_bytes(
            assemble("p65_fdc_loader", False, "p65_fdc_loader.cfg", ["-D", "FDC_USE_BLOCK=1"]))
        fdcload = assemble("p65_fdc_boot", True)
        fdc = assemble("fdc", True)
        # Separate filenames, same in-memory FDC module identity/ABI.
        for filename, spt, cylinders, rate, double in (
            ("FDC1440", 18, 80, 0, 0), ("FDC360", 9, 40, 2, 0), ("FDC720", 9, 80, 2, 0),
            ("FDC1200", 15, 80, 0, 0), ("FDC360HD", 9, 40, 1, 1),
        ):
            raw = assemble("fdc", True, flags=[
                "-D", f"FDC_SPT={spt}", "-D", f"FDC_CYLINDERS={cylinders}",
                "-D", f"FDC_RATE={rate}", "-D", f"FDC_DOUBLE_STEP={double}",
            ])
            emit(filename, [raw], "FDC", 0, 0x8040, required_hardware=1,
                module_type=MODULE_TYPES["driver"], init_address=0x8043,
                shutdown_address=0x8046, extension_address=0x8049)
        fdctest = assemble("fdctest", True)
        fdcinfo = assemble("fdcinfo", True)
        fat12 = assemble("fat12", True)
        fattest = assemble("fattest", True, flags=["-D", f"FIX_SIZE={len(fixture)}",
                                                   "-D", f"FIX_CRC={binascii.crc_hqx(fixture, 0)}"])
        testlib = assemble("testlib", True)
        modclient = assemble("modclient", True)
        testdrv = assemble("testdrv", True)
        exramtest = assemble("exramtest", True)
        counter = assemble("counter", True)
        bankdemo = assemble("bankdemo", True).ljust(BANK_SIZE, b"\0")
        vgademo = assemble("vgademo", True).ljust(BANK_SIZE, b"\0")
        basic = assemble("basic", True, "p65_basic.cfg")
        shell = assemble("shell", True, "p65_shell.cfg")
        termtest = assemble("termtest", True)
        commander = assemble("p65cmd", True, "p65_commander.cfg")
        vfswrite = assemble("vfswrite", True)
        vfsram = assemble("vfswrite", True, flags=["-D", "VFS_RAM_TEST=1"])
        mockfs = assemble("mockfs", True)
        vfsptest = assemble("vfsptest", True)
        basicext = assemble("basicext", True)
        picovga = assemble("picovga", True)
        rdpack = assemble("rdpack", True)
        (output / "RDPACK.hex").write_text("\n".join(bin_to_ihex(
            assemble("rdpack", False, "p65_fdc_loader.cfg", ["-D", "RDPACK_HEX=1"]), 0x1800))
            + "\n", encoding="ascii")
        for name, banks, hardware, kind in (
            ("HELLO", [hello], 0, "app"),
            ("BASIC", [basic], 0, "app"),
            ("SHELL", [shell], 0, "app"),
            ("TERMTEST", [termtest], 0, "app"),
            ("P65CMD", [commander], 0, "app"),
            ("BASICEXT", [basicext], 0, "basic_ext"),
            ("PICOVGA", [picovga], 2, "driver"),
            ("FDC", [fdc], 1, "driver"),
            ("FAT12", [fat12], 0, "driver"),
            ("FATTEST", [fattest], 0, "app"),
            ("FDCTEST", [fdctest], 1, "app"),
            ("FDCINFO", [fdcinfo], 1, "app"),
            ("FDCLOAD", [fdcload], 1, "app"),
            ("TESTLIB", [testlib], 0, "library"),
            ("MODCLIENT", [modclient], 0, "app"),
            ("TESTDRV", [testdrv], 0, "driver"),
            ("HWTEST", [hwtest], 1, "app"),
            ("EETEST", [eetest], 0, "app"),
            ("FLASHFS", [flashfs], 0, "driver"),
            ("FLASHFMT", [flashfmt], 0, "app"),
            ("FLASHTST", [flashtst], 0, "app"),
            ("VFSTEST", [vfstest], 0, "app"),
            ("VFSWRITE", [vfswrite], 0, "app"),
            ("VFSRAM", [vfsram], 0, "app"),
            ("MOCKFS", [mockfs], 0, "driver"),
            ("VFSPTEST", [vfsptest], 0, "app"),
            ("EXRTEST", [exramtest], 1, "app"),
            ("COUNTER", [counter], 0, "app"),
            ("RDPACK", [rdpack], 1, "app"),
            ("BANKDEMO", [bankdemo, assemble("bank1", False)], 0, "app"),
            ("VGADEMO", [vgademo, assemble("vga1", False)], 2, "app"),
            ("FULL512", [hello.ljust(BANK_SIZE, b"\0")] + [bytes(BANK_SIZE)] * 30
             + [bytes(BANK_SIZE - 1) + b"\xA5"], 0, "app"),
        ):
            options = {"minimum_abi": 3} if name == "SHELL" else {}
            if name in ("FDC", "TESTLIB", "TESTDRV", "PICOVGA", "MOCKFS", "FAT12", "FLASHFS"):     # init, shutdown, table
                options = {"init_address": 0x8043, "shutdown_address": 0x8046,
                           "extension_address": 0x8049}
            elif name in ("FDCTEST", "FDCLOAD", "MODCLIENT", "SHELL", "TERMTEST", "P65CMD"):
                options = {"extension_address": 0x8043}
            emit(name, banks, name, 0, 0x8080 if kind == "basic_ext" else 0x8040,
                required_hardware=hardware, module_type=MODULE_TYPES[kind], **options)

    (output / "P65BUILD.TXT").write_text("GIT " + identity.label + "\n" + "\n".join(records) + "\n", encoding="ascii")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", nargs="?", type=Path, default=ROOT / "output" / "examples" / "p65")
    build(parser.parse_args().output)
