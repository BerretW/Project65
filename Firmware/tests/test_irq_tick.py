"""Verify the AppartusOS IRQ tick with a built ROM and Studio CLI."""

import argparse
from pathlib import Path
import re

from test_sprite_game import Studio


def test_example(cli, rom, example, mhz):
    studio = Studio(cli, rom)
    try:
        studio.command("run 500000")
        studio.read_serial()
        records = example.read_text(encoding="ascii").splitlines()
        size = sum(int(record[1:3], 16) for record in records if record[7:9] == "00")
        studio.send("LOAD\r")
        studio.command("run 500000")
        assert "Send iHEX" in studio.read_serial()
        for record in records:
            studio.send(record + "\r\n")
            studio.command("run 200000")
            output = studio.read_serial()
            assert ("iHEX OK." if record[7:9] == "01" else ".") in output, output
        studio.send(f"SAVE TICK 3100 {size:04X}\r")
        studio.command("run 500000")
        assert "Saved." in studio.read_serial()
        studio.send("RUN TICK\r")
        output = ""
        for _ in range(3):
            studio.command(f"run {mhz * 1000000}")
            output += studio.read_serial()
        assert "IRQ TICK TEST: 100 TICKS/SECOND. Q=QUIT" in output, output
        samples = re.findall(r"SEC=(\d{4}) TICK=\$([0-9A-F]{4})", output)
        assert len(samples) >= 10, output
        assert [int(second) for second, _ in samples] == list(range(1, len(samples) + 1)), output
        ticks = [int(tick, 16) for _, tick in samples]
        assert all(99 <= (b - a) % 65536 <= 101 for a, b in zip(ticks, ticks[1:])), output
        studio.send("q\r")
        studio.command("run 100000")
        output = studio.read_serial()
        assert "IRQ TICK TEST DONE" in output and "> " in output, output
    finally:
        studio.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--mhz", type=int, choices=(2, 4, 8), default=4)
    parser.add_argument("--example", type=Path, help="built IRQ tick test HEX")
    args = parser.parse_args()

    studio = Studio(args.cli, args.rom)
    try:
        studio.command("run 500000")
        banner = studio.read_serial()
        assert re.search(r"AppartusOS v\d+\.\d+\b", banner) and banner.endswith("> "), banner
        assert studio.command("read C01B 1")["bytes"][0] & 0xC0 == 0x40
        assert studio.command("read C01E 1")["bytes"][0] & 0x40

        # JSR OS_TICK_READ; store A/X; repeat.
        studio.command("write 1800 206CFF8D00198E01194C0018")
        studio.command("set pc 1800")
        before = studio.command("run 10000")["registers"]["cycles"]
        first = studio.command("read 1900 2")["bytes"]
        after = studio.command(f"run {args.mhz * 1000000}")["registers"]["cycles"]
        last = studio.command("read 1900 2")["bytes"]
        count = (last[0] | last[1] << 8) - (first[0] | first[1] << 8)
        expected = (after - before) / (args.mhz * 10000)
        assert count > 256, (count, expected)
        assert abs(count - expected) < 3, (count, expected)

        # OS_TICK_READ preserves the caller's interrupt mask and Y.
        # SEI; LDY #$A5; JSR $FF6C; PHP; PLA; STA $1902; STY $1903; loop.
        studio.command("write 1800 78A0A5206CFF08688D02198C03194C0E18")
        studio.command("set pc 1800")
        studio.command("run 1000")
        flags, y = studio.command("read 1902 2")["bytes"]
        assert flags & 0x04 and y == 0xA5, (flags, y)

        # Pending timer interrupts must not advance the count while IRQs are masked.
        studio.command("write 1800 206CFF8D00198E01194C0018")
        studio.command("set pc 1800")
        studio.command("run 100000")
        masked_first = studio.command("read 1900 2")["bytes"]
        studio.command("run 100000")
        assert studio.command("read 1900 2")["bytes"] == masked_first

        # CLI; JSR read; PHP; PLA; STA flags; store Y; loop.
        studio.command("write 1800 58A0A5206CFF08688D02198C03194C0E18")
        studio.command("set pc 1800")
        studio.command("run 10000")
        flags, y = studio.command("read 1902 2")["bytes"]
        assert not flags & 0x04 and y == 0xA5, (flags, y)

        # IRQs preserve CPU registers when execution resumes at a tight loop.
        studio.command("write 1800 4C0018")
        studio.command("set pc 1800")
        studio.command("set a 39")
        studio.command("set x 5A")
        studio.command("set y A5")
        studio.command("run 100000")
        regs = studio.command("run 100 1800")["registers"]
        assert (regs["a"], regs["x"], regs["y"]) == (0x39, 0x5A, 0xA5), regs
        print(f"IRQ tick checks passed at {args.mhz} MHz ({count} ticks).")
    finally:
        studio.close()
    if args.example:
        test_example(args.cli, args.rom, args.example, args.mhz)
        print("IRQ tick example checks passed.")


if __name__ == "__main__":
    main()
