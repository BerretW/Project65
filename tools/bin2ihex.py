#!/usr/bin/env python3
"""Convert a flat binary with a fixed load address to Intel HEX."""

import argparse
from pathlib import Path


def record(address, data=b"", kind=0):
    payload = bytes([len(data), address >> 8, address & 0xff, kind]) + data
    checksum = (-sum(payload) & 0xff)
    return ":" + payload.hex().upper() + f"{checksum:02X}\r\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--address", type=lambda value: int(value, 0), default=0x1800)
    parser.add_argument("--bytes-per-record", type=int, default=16)
    args = parser.parse_args()

    binary = args.binary.read_bytes()
    text = []
    for offset in range(0, len(binary), args.bytes_per_record):
        address = args.address + offset
        if address > 0xffff:
            raise ValueError("64K 16-bit address limit exceeded")
        chunk = binary[offset:offset + args.bytes_per_record]
        text.append(record(address, chunk))
    text.append(record(0, kind=1))
    args.output.write_text("".join(text), encoding="ascii", newline="\n")
    print(f"Wrote {args.output} ({len(binary)} bytes at ${args.address:04X})")


if __name__ == "__main__":
    main()
