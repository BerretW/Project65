"""Verify the AppartusOS IRQ tick with a built ROM and Studio CLI."""

import argparse
import json
from pathlib import Path
import re
import subprocess


class Studio:
    def __init__(self, cli, rom):
        self.process = subprocess.Popen(
            [str(cli), "--board", "v11", "--pico-slot", "15", "--interactive", str(rom)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
        )

    def command(self, command):
        self.process.stdin.write(command + "\n")
        self.process.stdin.flush()
        line = self.process.stdout.readline()
        if not line:
            raise RuntimeError("p65studio-cli exited unexpectedly")
        result = json.loads(line)
        if not result["ok"]:
            raise RuntimeError(result["error"])
        return result

    def read_serial(self):
        return bytes.fromhex(self.command("serial-read 65536")["hex"]).decode("ascii")

    def close(self):
        if self.process.poll() is None:
            self.command("quit")
        self.process.stdin.close()
        self.process.stdout.close()
        if self.process.wait() != 0:
            raise RuntimeError("p65studio-cli failed")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--mhz", type=int, choices=(2, 4, 8), default=4)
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


if __name__ == "__main__":
    main()
