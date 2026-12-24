"""Verify P65/XMODEM and the banked ABI through the original Studio CLI."""

import argparse
import binascii
import json
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from p65_format import BANK_SIZE, HEADER_SIZE, build_image


class Studio:
    def __init__(self, cli, rom, exram=True, sd=False):
        opts = ["--exram"] if exram else []
        if sd:
            opts += ["--pico-slot", "15", "--pga-sd-volatile"]
        self.proc = subprocess.Popen(
            [str(cli), "--board", "v11", *opts, "--interactive", str(rom)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def command(self, line):
        self.proc.stdin.write(line + "\n")
        self.proc.stdin.flush()
        result = json.loads(self.proc.stdout.readline())
        assert result["ok"], result
        return result

    def send(self, data, steps=50000):
        if isinstance(data, str):
            data = data.encode("ascii")
        self.command("serial-send " + data.hex())
        self.command(f"run {steps}")
        return bytes.fromhex(self.command("serial-read 65536")["hex"])

    def output(self, steps=50000):
        self.command(f"run {steps}")
        return bytes.fromhex(self.command("serial-read 65536")["hex"])

    def close(self):
        self.command("quit")
        self.proc.communicate(timeout=10)
        assert self.proc.returncode == 0, f"Studio exited with {self.proc.returncode:#x}"


def frame(sequence, data):
    payload = data.ljust(128, b"\x1a")
    crc = binascii.crc_hqx(payload, 0)
    return bytes((1, sequence, sequence ^ 255)) + payload + crc.to_bytes(2, "big")


def start(studio):
    result = studio.send("XLOAD SERIAL\r")
    assert result.endswith(b"XLOAD SERIAL\r\nC"), result


def send_image(studio, image, errors=False):
    start(studio)
    for i, offset in enumerate(range(0, len(image), 128), 1):
        block = frame(i & 255, image[offset:offset + 128])
        if errors and i == 1:
            damaged = block[:-1] + bytes((block[-1] ^ 1,))
            assert studio.send(damaged) == b"\x15"
        result = studio.send(block)
        assert result == b"\x06", (i, result)
        if errors and i in (1, 256):
            assert studio.send(block) == b"\x06"
    result = studio.send(b"\x04")
    assert result.startswith(b"\x06") and b"EXRAM OK" in result, result


def confirm_exram_test(studio, answer):
    result = studio.send(answer, 5000000)
    for _ in range(10):
        if b"> " in result:
            break
        result += studio.output(5000000)
    assert b"> " in result, result
    return result


def test(cli, rom, full):
    studio = Studio(cli, rom)
    # Bank zero calls bank one, whose routine calls bank two. Both callees
    # emit a byte from the same logical address after restoring their banks.
    code = bytes.fromhex("A9008542A9808543A901207EFFA9412009FF60")
    callee = bytes.fromhex("A902207EFFA9422009FF60")
    deepest = bytes.fromhex("A9432009FF60")
    banks = [(bytes(HEADER_SIZE) + code).ljust(BANK_SIZE, b"\0"),
             callee.ljust(BANK_SIZE, b"\0"), deepest]
    if full:
        banks[-1] = deepest.ljust(BANK_SIZE, b"\0")
        banks.extend(bytes(BANK_SIZE) for _ in range(28))
        banks.append(bytes(BANK_SIZE - 1) + b"\xA5")
    image = build_image(banks, "BANKDEMO", 0, 0x8040)
    try:
        startup = studio.output(1000000)
        assert b"AppartusOS" in startup and startup.endswith(b"> "), startup
        for command in ("HELP", "?"):
            help_text = studio.send(command + "\r", 1000000)
            assert b"HELP VER DIR" in help_text and help_text.endswith(b"> "), help_text
            assert b"XLOAD file|SERIAL XRUN XBANK 0-31 XTEST XINFO\r\n" in help_text, help_text
            assert b"XINFO (hex):" in help_text and b"XHELP" not in help_text, help_text
        retired_help = studio.send("XHELP\r", 1000000)
        assert b"?EXRAM/P65 ERROR" in retired_help, retired_help
        info = studio.send("XINFO\r")
        assert b"00 NO P65\r\n" in info, info
        send_image(studio, image, errors=True)
        info = studio.send("XINFO\r")
        assert b"BANKDEMO" in info, info
        assert b"EXRAM OK" in studio.send("XBANK 31\r")
        if full:
            assert studio.command("read BFFF 1")["bytes"] == [0xA5]
        result = studio.send("XRUN\r")
        assert b"CBAEXRAM OK" in result, result
        assert studio.command("read 8000 1")["bytes"] == [0]
        assert studio.command("status")["exram_bank"] == 31
        assert b"?EXRAM" in studio.send("XBANK 32\r")
        assert b"?EXRAM" in studio.send("XBANK 000000001\r")

        result = studio.send("XTEST\r\n", 1000000)
        assert result.endswith(b"ERASE ALL EXRAM? Y/N\r\n"), result
        assert b"Cancel." in studio.send(b"N", 1000000)
        assert b"BANKDEMO" in studio.send("XINFO\r", 1000000)

        start(studio)
        assert studio.send(frame(1, image[:128])) == b"\x06"
        result = studio.send(b"\x04")
        assert result.startswith(b"\x18\x18") and b"?EXRAM" in result, result
        assert b"?EXRAM" in studio.send("XRUN\r")

        start(studio)
        assert b"?EXRAM" in studio.send(b"\x18\x18")
        start(studio)
        invalid = frame(1, b"!" + image[1:128])
        assert studio.send(invalid).startswith(b"\x18\x18")

        small = build_image([bytes(HEADER_SIZE) + b"\x60"], "SHORT", 0, 0x8040)
        start(studio)
        assert studio.send(frame(1, small[:-1] + b"\xEA")) == b"\x06"
        assert studio.send(b"\x04").startswith(b"\x18\x18")
        assert b"?EXRAM" in studio.send("XRUN\r")

        studio.send("XTEST\r", 1000000)
        result = studio.send(b"Z", 1000000)
        assert result == b"ERASE ALL EXRAM? Y/N\r\n", result
        result = confirm_exram_test(studio, b"y\r")
        assert b"EXRAM OK" in result, result
        info = studio.send("XINFO\r")
        assert b"00 NO P65\r\n" in info, info
    finally:
        studio.close()

    missing = Studio(cli, rom, exram=False)
    try:
        missing.output(1000000)
        assert b"ERASE ALL EXRAM?" in missing.send("XTEST\r", 1000000)
        result = confirm_exram_test(missing, b"Y")
        assert b"?EXRAM/P65 ERROR" in result, result
        start(missing)
        result = missing.send(frame(1, image[:128]))
        assert result.startswith(b"\x18\x18"), result
    finally:
        missing.close()

    with tempfile.TemporaryDirectory() as work:
        path = Path(work) / "game.p65"
        path.write_bytes(image)
        sd = Studio(cli, rom, sd=True)
        try:
            assert b"> " in sd.output(500000)
            assert sd.command(f"sd-import-p65 /GAME.P65 {path}")["bytes_written"] == len(image)
            assert sd.command(f"load-p65 {path}")["entry"] == 0x8040
            assert sd.command("read-bank 0 8000 4")["hex"] == "50363543"
            result = sd.send("XLOAD GAME.P65\r", 2000000)
            for _ in range(50):
                if b"EXRAM OK" in result or b"?EXRAM" in result:
                    break
                result += sd.output(2000000)
            assert b"EXRAM OK" in result, result
            assert b"CBAEXRAM OK" in sd.send("XRUN\r")
            assert b"F GAME.P65" in sd.send("SDDIR\r")
            path.write_bytes(small)
            sd.command(f"load-p65 {path}")
            assert b"?EXRAM" in sd.send("XRUN\r")
        finally:
            sd.close()


def test_examples(cli, rom, directory):
    studio = Studio(cli, rom)
    try:
        studio.output()
        for name, expected in (
            ("HELLO", b"HELLO FROM P65"),
            ("BANKDEMO", b"HELLO FROM BANK 1\r\nRETURNED TO BANK 0"),
        ):
            send_image(studio, (directory / f"{name}.P65").read_bytes())
            result = studio.send("XRUN\r")
            assert expected in result and b"EXRAM OK" in result, result
    finally:
        studio.close()

    vga = Studio(cli, rom, sd=True)
    try:
        vga.output()
        send_image(vga, (directory / "VGADEMO.P65").read_bytes())
        vga.command("video-log on")
        vga.command("break-bank 1 8000 on")
        assert b"EXRAM OK" not in vga.send("XRUN\r")
        state = vga.command("status")
        assert state["registers"]["pc"] == 0x8000 and state["exram_bank"] == 1, state
        vga.command("break-bank 1 8000 off")
        assert b"EXRAM OK" in vga.output()
        sprites = vga.command("sprite-log 2")["sprites"]
        assert sprites == [{
            "opcode": 1, "id": 0, "status": 1, "x": 40, "y": 32, "color": 2,
            "visible": 1, "bitmap_hex": "FFFF" + "8001" * 14 + "FFFF",
        }], sprites
    finally:
        vga.close()
    assert (directory / "FULL512.P65").stat().st_size == 32 * BANK_SIZE


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--full", action="store_true")
    parser.add_argument("--examples", type=Path)
    args = parser.parse_args()
    test(args.cli, args.rom, args.full)
    if args.examples:
        test_examples(args.cli, args.rom, args.examples)
    print("P65 serial, SD and banked ABI checks passed.")
