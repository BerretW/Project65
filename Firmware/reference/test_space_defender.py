"""Space Defender checks for a ROM with the PicoVGA BASIC graphics commands.

Reference only: AppartusOS no longer contains VCLS, VPRINT, VSPRITE and the
other graphics commands (see basic_graphics.inc), so this does not run in CI.
Run it after Phase 5D restores those commands, e.g. as a BASIC extension.
"""

import argparse
import sys
from pathlib import Path

REFERENCE = Path(__file__).resolve().parent
sys.path.insert(0, str(REFERENCE.parent / "tests"))
from test_sprite_game import Studio, poke_address

GAME = REFERENCE / "space_defender.bas"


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
    test_game(args.cli, args.rom, poke_address(args.map, args.listing))
    test_single_hit(args.cli, args.rom)
    print("PicoVGA sprite game checks passed")
