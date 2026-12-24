"""Measure BASIC commands in Studio from one _bas_getline entry to the next.

Use the ROM, linker map and BASIC listing from the same AppartusOS build.
Counts include the prompt, echo and emulated IRQs. They are not UART timings.
"""

import argparse
import re
from pathlib import Path

from test_sprite_game import Studio


def getline_address(map_path, listing_path):
    symbols = map_path.read_text(encoding="utf-8")
    listing = listing_path.read_text(encoding="utf-8")

    def offset(label):
        match = re.search(rf"^([0-9A-F]+)r .+?{label}:", listing, re.MULTILINE)
        if not match:
            raise ValueError(f"{label} missing in {listing_path}")
        return int(match[1], 16)

    entry = re.search(r"_basic_main\s+([A-F0-9]+) RLA", symbols)
    if not entry:
        raise ValueError(f"_basic_main missing in {map_path}")
    return int(entry[1], 16) + offset("_bas_getline") - offset("_basic_main")


def benchmark(cli, rom, address):
    studio = Studio(cli, rom)

    def wait():
        result = studio.command(f"run 5000000 {address:04x}")
        if result["registers"]["pc"] != address:
            raise RuntimeError(f"BASIC input timeout: {studio.read_serial()}")
        return result["registers"]["cycles"]

    def command(text, label=None, expected="BASIC> "):
        nonlocal start
        studio.send(text + "\r")
        studio.command("step 1")
        end = wait()
        output = studio.read_serial()
        if expected not in output or "ERROR" in output:
            raise AssertionError((text, output))
        if label:
            print(f"{label}: {end - start} cycles")
        start = end
        return output

    def program(lines, label, expected):
        command("NEW")
        for line in lines:
            command(line)
        return command("RUN", label, f"\r\n{expected}\r\nReady.")

    try:
        studio.command("run 200000")
        studio.read_serial()
        studio.send("BASIC\r")
        start = wait()
        studio.read_serial()
        command("NEW", "NEW")
        for var in ("A", "AA"):
            program(["10 FOR I=1 TO 100", f"20 {var}={var}+1", "30 NEXT I",
                     f"40 PRINT {var}"], f"100 increments of {var}", 100)
        output = program(["10 FOR I=1 TO 50", "20 PRINT 32767", "30 NEXT I"],
                         "50 decimal prints", 32767)
        assert output.count("32767\r\n") == 50
        lines = ["10 I=0"] + [f"{i} REM PADDING LINE" for i in range(20, 300, 10)]
        lines += ["300 I=I+1", "310 IF I<50 THEN 300", "320 PRINT I"]
        program(lines, "50 iterations near program end", 50)
        command("330 REM TEST", "append")
        command("300 I=I+2", "replace")
        command("330", "delete")
        listing = command("LIST", "LIST")
        assert "300 I=I+2" in listing and "330 REM" not in listing
        command("RUN", "edited program", "\r\n50\r\nReady.")
        program(["512 RETURN", "256 PRINT ZZ", "1 ZZ=0", "257 END",
                 "511 ZZ=ZZ+1", "2 GOSUB 511"], "unordered insertion and GOSUB", 1)
    finally:
        studio.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("cli", "rom", "map", "listing"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    benchmark(args.cli, args.rom, getline_address(args.map, args.listing))
