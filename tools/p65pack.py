"""Pack ordered bank binaries into a validated P65 v2 image."""

import argparse
from pathlib import Path
import sys

from p65_format import IMAGE_SIZE_MAX, MODULE_TYPES, build_image, parse_image


def _integer(value):
    try:
        return int(value, 0)
    except ValueError as error:
        raise argparse.ArgumentTypeError("expected an integer (decimal or 0x-prefixed)") from error


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--name", required=True, help="application name (up to 31 printable ASCII bytes)")
    parser.add_argument("--entry-bank", type=_integer, required=True)
    parser.add_argument("--entry-address", type=_integer, required=True,
                        help="logical 6502 entry address, $8000-$BFFF")
    parser.add_argument("--minimum-abi", type=_integer,
                        help="default: 2 for a plain application, 3 for a module")
    parser.add_argument("--type", choices=sorted(MODULE_TYPES), default="app")
    parser.add_argument("--init-address", type=_integer, default=0,
                        help="init routine in bank 0 (0 = none)")
    parser.add_argument("--shutdown-address", type=_integer, default=0,
                        help="shutdown routine in bank 0 (0 = none)")
    parser.add_argument("--extension-table", type=_integer, default=0,
                        help="interface table address in bank 0 (0 = none)")
    parser.add_argument("--required-hardware", type=_integer, default=0,
                        help="hardware requirement bit mask (bits 0-5)")
    parser.add_argument("--flags", type=_integer, default=0, help="reserved; must be zero in v2")
    parser.add_argument("--flash-output", type=Path,
                        help="also write a 512 KiB image padded with $FF")
    parser.add_argument("output", type=Path, help="output P65 image")
    parser.add_argument("banks", nargs="+", type=Path, help="ordered bank files; bank 0 reserves 64 bytes")
    args = parser.parse_args(argv)

    try:
        input_paths = {path.resolve() for path in args.banks}
        output_paths = {args.output.resolve()}
        if args.flash_output is not None:
            output_paths.add(args.flash_output.resolve())
        if len(output_paths) != 1 + (args.flash_output is not None):
            raise ValueError("P65 and flash output paths must be different.")
        if input_paths & output_paths:
            raise ValueError("Output path must not overwrite a bank input file.")
        if len(args.banks) > 32:
            raise ValueError("P65 supports at most 32 banks.")
        banks = [path.read_bytes() for path in args.banks]
        image = build_image(
            banks, args.name, args.entry_bank, args.entry_address,
            args.minimum_abi, args.required_hardware, args.flags,
            MODULE_TYPES[args.type], args.init_address, args.shutdown_address,
            args.extension_table)
        header = parse_image(image)
        args.output.write_bytes(image)
        if args.flash_output is not None:
            args.flash_output.write_bytes(image.ljust(IMAGE_SIZE_MAX, b"\xFF"))
    except (OSError, ValueError) as error:
        parser.error(str(error))

    print(f"{header.name}: {header.image_size} bytes, {header.bank_count} bank(s), "
          f"entry bank {header.entry_bank} at ${header.entry_address:04X}, "
          f"CRC32 ${header.image_crc32:08X}")
    if args.flash_output is not None:
        print(f"Flash image: {IMAGE_SIZE_MAX} bytes ($FF padded)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
