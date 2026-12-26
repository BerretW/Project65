"""Integration checks against a built AppartusOS ROM and p65studio-cli."""

import argparse
import json
import re
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
GAME = ROOT / "examples" / "basic" / "space_defender.bas"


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

    def send(self, text):
        self.command("serial-send " + text.encode("ascii").hex())

    def read_serial(self):
        return bytes.fromhex(self.command("serial-read 65536")["hex"]).decode("ascii")

    def enter_basic(self):
        self.command("run 500000")
        self.read_serial()
        self.send("BASIC\r")
        self.command("run 1000000")
        assert "BASIC>" in self.read_serial()

    def close(self):
        if self.process.poll() is None:
            self.command("quit")
        self.process.stdin.close()
        self.process.stdout.close()
        if self.process.wait() != 0:
            raise RuntimeError("p65studio-cli failed")


def poke_address(map_path, listing_path):
    mapping = map_path.read_text(encoding="utf-8")
    listing = listing_path.read_text(encoding="utf-8")
    code = re.search(r"^CODE\s+([0-9A-Fa-f]+)", mapping, re.MULTILINE)
    basic = re.search(
        r"^(?:appartus_basic|sprite_basic)\.o:\s*\n\s*CODE\s+Offs=([0-9A-Fa-f]+)",
        mapping, re.MULTILINE,
    )
    poke = re.search(
        r"^([0-9A-Fa-f]+)r.*STA \(bas_tmp\)\s*; PROVEDEME",
        listing, re.MULTILINE,
    )
    if not (code and basic and poke):
        raise RuntimeError("Cannot locate BASIC POKE write in linker map and listing")
    return sum(int(match.group(1), 16) for match in (code, basic, poke))


def test_variables(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        program = (
            '10 X=10:Y=20:P=X:Q=Y\r'
            '20 AA=11:AZ=22:JA=33:JZ=44:ZZ=55\r'
            '30 BX=X:BY=Y\r'
            '40 PRINT X;",";Y;",";P;",";Q;",";BX;",";BY\r'
            '50 PRINT AA;",";AZ;",";JA;",";JZ;",";ZZ\r'
            '60 END\rRUN\r'
        )
        studio.send(program)
        studio.command("run 5000000")
        output = studio.read_serial()
        assert "\r\n10,20,10,20,10,20\r\n11,22,33,44,55\r\n" in output, output
    finally:
        studio.close()


def test_shell_basic_upload(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.command("run 500000")
        studio.read_serial()
        studio.send("SAVE GUARD 3000 0001\r")
        studio.command("run 500000")
        assert "Saved." in studio.read_serial()

        program = b'\x0a\x00PRINT "HELLO"\x00\x14\x00END\x00\x00\x00'
        studio.send("LOAD\r")
        studio.command("run 500000")
        assert "Send iHEX" in studio.read_serial()
        for offset in range(0, len(program), 16):
            chunk = program[offset:offset + 16]
            address = 0x2000 + offset
            record = bytes([len(chunk), address >> 8, address & 255, 0]) + chunk
            record += bytes([-sum(record) & 255])
            studio.send(":" + record.hex().upper() + "\r\n")
            studio.command("run 500000")
            output = studio.read_serial()
            assert "." in output, (record.hex(), output)
        studio.send(":00000001FF")
        studio.command("run 500000")
        assert "iHEX OK." in studio.read_serial()
        studio.send(f"SAVE DEMO 2000 {len(program):04X} DATA\rDIR\r")
        studio.command("run 1000000")
        output = studio.read_serial()
        assert "Saved." in output and "DEMO" in output and "[DAT]" in output and "GUARD" in output, output
        studio.send("BASIC\r")
        studio.command("run 500000")
        output = studio.read_serial()
        assert "BASIC>" in output, output
        studio.send("LOAD DEMO\rLIST\r")
        studio.command("run 1000000")
        output = studio.read_serial()
        assert "Loaded." in output and '10 PRINT "HELLO"' in output and "20 END" in output, output
        studio.send('10 PRINT "EDITED"\rRUN\r')
        studio.command("run 1000000")
        output = studio.read_serial()
        assert "\r\nEDITED\r\n" in output, output
    finally:
        studio.close()


def test_game(cli, rom, address):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        source = GAME.read_text()
        assert all(len(line) <= 79 for line in source.splitlines())
        studio.send(source.replace("\n", "\r") + "RUN\r ")
        studio.command(f"break {address:x} on")

        def capture(count):
            values = []
            for _ in range(count):
                result = studio.command("run 10000000")
                assert result["reason"] == "breakpoint", result
                values.append(result["registers"]["a"])
                studio.command("step 1")
            return values

        uploaded = capture(120)
        assert uploaded[:7] == [27, 1, 0, 152, 0, 200, 7]
        assert uploaded[40:47] == [27, 1, 1, 152, 0, 40, 2]
        assert uploaded[80:87] == [27, 1, 2, 0, 0, 0, 3]
        assert uploaded[7:39] == [
            1, 128, 1, 128, 3, 192, 3, 192, 7, 224, 7, 224, 15, 240, 15, 240,
            31, 248, 31, 248, 63, 252, 127, 254, 255, 255, 51, 204, 35, 196, 0, 0,
        ]
        assert uploaded[47:79] == [
            24, 24, 12, 48, 31, 248, 63, 252, 111, 246, 255, 255, 219, 219, 255, 255,
            255, 255, 189, 189, 165, 165, 36, 36, 66, 66, 129, 129, 0, 0, 0, 0,
        ]
        assert uploaded[87:119] == [
            1, 128, 1, 128, 1, 128, 1, 128, 3, 192, 3, 192, 1, 128, 1, 128,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        ]
        assert [uploaded[i] for i in (39, 79, 119)] == [1, 1, 0]
        studio.read_serial()

        for key, x, y in (("d", 156, 200), ("a", 152, 200),
                          ("w", 152, 196), ("s", 152, 200)):
            studio.send(key)
            data = capture(70)
            packets = [data[i:i + 7] for i in range(0, len(data), 7)]
            assert [27, 2, 0, x & 255, x >> 8, y, 1] in packets, (key, packets)
            assert studio.read_serial() == ""

        studio.send(" ")
        data = capture(70)
        packets = [data[i:i + 7] for i in range(0, len(data), 7)]
        assert any(p[:3] == [27, 2, 2] and p[6] == 1 for p in packets), packets
        assert studio.read_serial() == ""
    finally:
        studio.close()


def test_single_hit(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(GAME.read_text().replace("\n", "\r") + "RUN\r ")
        # Fire as soon as the game starts; the enemy is then above the player.
        for _ in range(200):
            studio.command("run 100000")
            row = bytes.fromhex(studio.command("video")["characters_hex"])[:40]
            if row.startswith(b"SCORE:0 "):
                break
        assert row.startswith(b"SCORE:0 "), row
        studio.read_serial()
        studio.send(" ")
        studio.command("run 10000000")
        assert studio.read_serial() == ""
        row = bytes.fromhex(studio.command("video")["characters_hex"])[:40]
        assert row.startswith(b"SCORE:100 "), row
        studio.command("run 10000000")
        row = bytes.fromhex(studio.command("video")["characters_hex"])[:40]
        assert row.startswith(b"SCORE:100 "), row
        assert studio.read_serial() == ""
    finally:
        studio.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    parser.add_argument("--listing", type=Path, required=True)
    args = parser.parse_args()
    test_variables(args.cli, args.rom)
    test_shell_basic_upload(args.cli, args.rom)
    test_game(args.cli, args.rom, poke_address(args.map, args.listing))
    test_single_hit(args.cli, args.rom)
    print("BASIC variable and PicoVGA sprite game checks passed")
