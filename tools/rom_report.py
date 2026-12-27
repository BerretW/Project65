"""Compare ROM and RAM use of two ld65 builds of AppartusOS.

    python tools/rom_report.py OLD.map NEW.map [--bin-old OLD.bin --bin-new NEW.bin]
    python tools/rom_report.py BUILD.map --image BUILD.bin --profile D

Free ROM is what lies between the segments of the linker map. Segments pinned to
an address (jump table, vectors) are therefore never counted as free. With the
images given, every free region is also checked to contain only the fill byte.
"""

import argparse
from pathlib import Path
import re


ROM_START = 0xC100
ROM_END = 0x10000
SEGMENTS = ("ZEROPAGE", "OSZEROPAGE", "BSS", "STARTUP", "CODE", "RODATA", "DATA",
            "JMPTBL", "ROMTAIL", "VECTORS")


def read_map(path):
    text = path.read_text(encoding="utf-8", errors="replace")
    modules, module = {}, None
    for line in text[:text.index("Segment list:")].splitlines():
        if line and not line.startswith(" ") and line.endswith(":"):
            module = re.split(r"[/\\(]", line[:-1])[-1].rstrip(")").removesuffix(".o")
            modules.setdefault(module, {})
        match = re.match(r"\s+(\w+)\s+Offs=\w+\s+Size=(\w+)", line)
        if match and module:
            sizes = modules[module]
            sizes[match[1]] = sizes.get(match[1], 0) + int(match[2], 16)
    segments = {}
    body = text[text.index("Segment list:"):text.index("Exports list by name:")]
    for name, start, end, size in re.findall(
            r"^(\w+)\s+([0-9A-F]{6})\s+([0-9A-F]{6})\s+([0-9A-F]{6})", body, re.MULTILINE):
        segments[name] = (int(start, 16), int(end, 16), int(size, 16))
    return modules, segments


def free_regions(segments):
    position, regions = ROM_START, []
    for start, end, size in sorted(segments.values()):
        if start < ROM_START or not size:
            continue
        if start > position:
            regions.append((position, start - 1))
        position = max(position, end + 1)
    if position < ROM_END:
        regions.append((position, ROM_END - 1))
    return regions


def table(header, rows):
    print("| " + " | ".join(header) + " |")
    print("|---|" + "---:|" * (len(header) - 1))
    for row in rows:
        print("| " + " | ".join(str(cell) for cell in row) + " |")
    print()


def current_budget(path, image):
    """Report one build, checking actual ROM fill against linked segments.

    A DATA segment executes in RAM but its initial contents occupy ROM at
    __DATA_LOAD__. Include that load range instead of counting it as spare ROM.
    """
    _, segments = read_map(path)
    data = segments.get("DATA")
    if data and data[2]:
        match = re.search(r"\b__DATA_LOAD__\s+([0-9A-F]{6})\b",
                          path.read_text(encoding="utf-8", errors="replace"))
        if not match:
            raise ValueError("Nonempty DATA segment without __DATA_LOAD__ in map")
        start = int(match[1], 16)
        if not ROM_START <= start <= ROM_END - data[2]:
            raise ValueError("DATA load range outside firmware ROM")
        segments["DATA_LOAD"] = (start, start + data[2] - 1, data[2])

    regions = free_regions(segments)
    if image is not None:
        firmware = image.read_bytes()
        if len(firmware) != 0x4000:
            raise ValueError(f"{image}: expected 16384-byte ROM, got {len(firmware)}")
        for start, end in regions:
            if any(value != 0xFF for value in firmware[start - 0xC000:end - 0xC000 + 1]):
                raise ValueError(f"{image}: linker gap ${start:04X}-${end:04X} contains data")

    def count_between(low, high):
        return sum(max(0, min(end + 1, high) - max(start, low))
                   for start, end in regions)

    return {
        "free": sum(end - start + 1 for start, end in regions),
        "main": count_between(ROM_START, 0xFF00),
        "tail": count_between(0xFF00, 0xFFFA),
        "bss": segments.get("BSS", (0, 0, 0))[2],
        "zp": sum(segments.get(name, (0, 0, 0))[2]
                  for name in ("ZEROPAGE", "OSZEROPAGE")),
        "regions": regions,
    }


def print_current(path, image, profile):
    result = current_budget(path, image)
    print(f"ROM budget profile {profile or '?'}: "
          f"free={result['free']} B; main={result['main']} B; "
          f"tail={result['tail']} B; BSS={result['bss']} B; ZP={result['zp']} B")
    for start, end in result["regions"]:
        print(f"  free ${start:04X}-${end:04X}: {end - start + 1} B")


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("old", type=Path)
    parser.add_argument("new", type=Path, nargs="?")
    parser.add_argument("--image", type=Path, help="ROM to verify in single-build mode")
    parser.add_argument("--profile", help="Label for a single-build report")
    parser.add_argument("--bin-old", type=Path)
    parser.add_argument("--bin-new", type=Path)
    args = parser.parse_args()
    if args.new is None:
        if args.bin_old or args.bin_new:
            parser.error("single-build mode uses --image")
        print_current(args.old, args.image, args.profile)
        return
    if args.image or args.profile:
        parser.error("--image and --profile require single-build mode")
    (old_modules, old), (new_modules, new) = read_map(args.old), read_map(args.new)

    rows = []
    for name in SEGMENTS:
        a, b = old.get(name), new.get(name)
        if a or b:
            rows.append((name, *(f"${s[0]:04X}-${s[1]:04X}" if s else "-" for s in (a, b)),
                         *(s[2] if s else 0 for s in (a, b)),
                         f"{(b[2] if b else 0) - (a[2] if a else 0):+d}"))
    table(("Segment", "Old range", "New range", "Old", "New", "Change"), rows)

    totals = []
    for label, segments, image in (("old", old, args.bin_old), ("new", new, args.bin_new)):
        regions = free_regions(segments)
        if image:
            data = image.read_bytes()
            assert len(data) == 16384, f"{image} is {len(data)} bytes"
            for start, end in regions:
                assert set(data[start - 0xC000:end - 0xC000 + 1]) == {0xFF}, f"${start:04X} in use"
        totals.append(sum(end - start + 1 for start, end in regions))
        print(f"Free ROM ({label}): " + ", ".join(
            f"${start:04X}-${end:04X} = {end - start + 1}" for start, end in regions)
            + f"; total {totals[-1]} bytes")
    print(f"\nAdditional free ROM: {totals[1] - totals[0]:+d} bytes\n")

    def rom(sizes):
        return sum(sizes.get(name, 0) for name in
                   ("STARTUP", "CODE", "RODATA", "DATA", "JMPTBL", "ROMTAIL", "VECTORS"))

    rows = []
    for name in sorted(old_modules.keys() | new_modules.keys()):
        a, b = old_modules.get(name, {}), new_modules.get(name, {})
        if rom(a) or rom(b) or a.get("BSS") or b.get("BSS"):
            rows.append((name, rom(a), rom(b), f"{rom(b) - rom(a):+d}",
                         a.get("BSS", 0), b.get("BSS", 0), f"{b.get('BSS', 0) - a.get('BSS', 0):+d}"))
    rows.append(("**total**", *(sum(row[i] for row in rows) for i in (1, 2)),
                 f"{sum(int(row[3]) for row in rows):+d}",
                 *(sum(row[i] for row in rows) for i in (4, 5)),
                 f"{sum(int(row[6]) for row in rows):+d}"))
    table(("Module", "ROM old", "ROM new", "Change", "BSS old", "BSS new", "Change"), rows)


if __name__ == "__main__":
    main()
