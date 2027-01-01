#!/usr/bin/env python3
"""Prepare a raw file for the ROM recovery monitor (no P65 driver required).

Send the generated Intel HEX as ASCII after LOAD, then enter the printed
FLASHWR command. The first format is deliberately a separate manual command.
"""
import argparse
from pathlib import Path
import re
from ihex_gen import bin_to_ihex

NAME = re.compile(r"[A-Z0-9_-]{1,12}(?:\.[A-Z0-9_-]{1,3})?\Z")
START = 0x1800
END = 0x5E00


def prepare(source: Path, destination: Path, name: str | None = None) -> str:
    name = (name or source.name).upper()
    if not NAME.fullmatch(name):
        raise ValueError("use a 12.3 Flash filename (A-Z, digits, _ or -)")
    if source.resolve() == destination.resolve():
        raise ValueError("output must not overwrite the source binary")
    data = source.read_bytes()
    if not 0 < len(data) <= END - START:
        raise ValueError("recovery upload must be 1..17920 bytes; use shell RECV for larger files")
    destination.write_bytes(("\r\n".join(bin_to_ihex(data, START)) + "\r\n").encode("ascii"))
    return f"FLASHWR {name} {START:04X} {len(data):04X}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("hex_output", type=Path)
    parser.add_argument("--name", help="target 12.3 name, defaults to source filename")
    args = parser.parse_args()
    try:
        command = prepare(args.source, args.hex_output, args.name)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    print("In ROM monitor: LOAD")
    print(f"Send ASCII file: {args.hex_output}")
    print(f"After HEX OK: {command}")


if __name__ == "__main__":
    main()
