"""Exercise the 256-sprite BASIC example against a built firmware and Studio CLI."""

import argparse
from pathlib import Path

from test_sprite_game import Studio, poke_address


EXAMPLE = Path(__file__).parent / "fixtures" / "sprites256.bas"


def test_control_flow(cli, rom):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(
            '10 A=0:IF 1 THEN GOSUB 100:A=A+10\r'
            '20 GOSUB 120\r'
            '30 INPUT K:IF K=1 THEN 50\r'
            '40 PRINT "BAD":END\r'
            '50 PRINT A:END\r'
            '100 A=A+1:GOSUB 110:A=A+2:RETURN\r'
            '110 A=A+4:RETURN\r'
            '120 A=A+8:RETURN\r'
            'RUN\r'
        )
        studio.command("run 4000000")
        assert "? " in studio.read_serial()
        studio.send("1\r")
        studio.command("run 1000000")
        output = studio.read_serial()
        assert "\r\n25\r\nReady." in output, output
        studio.send(
            'NEW\r10 INPUT A:INPUT B:INPUT C:PRINT A;",";B;",";C:END\r'
            'RUN\r12X\r$\r0B2\r$10\r0B11\r-5\r'
        )
        studio.command("run 4000000")
        output = studio.read_serial()
        assert output.count("?SYNTAX") == 3, output
        assert "\r\n16,3,-5\r\nReady." in output, output
    finally:
        studio.close()


def test_sprites(cli, rom, address):
    studio = Studio(cli, rom)
    try:
        studio.enter_basic()
        studio.send(EXAMPLE.read_text().replace("\n", "\r"))
        studio.command("run 4000000")
        output = studio.read_serial()
        assert "?" not in output, output
        studio.send("RUN\r")
        studio.command(f"break {address:x} on")

        def capture(count):
            values = []
            for _ in range(count):
                result = studio.command("run 10000000")
                assert result["reason"] == "breakpoint", result
                values.append(result["registers"]["a"])
                studio.command("step 1")
            return values

        def prompt(expected):
            result = studio.command("run 1000000")
            assert result["reason"] == "limit", result
            output = studio.read_serial()
            assert expected in output and "? " in output, output
            return output

        def define(sprite):
            x = 17 * (sprite % 18)
            y = 16 * (sprite // 18)
            return [27, 1, sprite, x & 255, x >> 8, y, 1 + sprite % 7] + [126] * 32 + [1]

        def move(sprite, x, y, enabled):
            return [27, 2, sprite, x & 255, x >> 8, y, enabled]

        assert capture(3) == [4, 7, 147]
        assert capture(36 * 40) == sum((define(s) for s in range(36)), [])
        prompt("GRID COUNT36 LAST ID35")
        studio.send("1\r")
        assert capture(40) == define(36)
        prompt("GRID COUNT37 LAST ID36")
        studio.send("1\r")
        assert capture(219 * 40) == sum((define(s) for s in range(37, 256)), [])
        assert capture(256 * 7) == sum(
            (move(s, 17 * (s % 18) + 8, 16 * (s // 18), 1) for s in range(256)), []
        )
        prompt("CHECK GRID.")
        studio.send("1\r")
        assert capture(256 * 7) == sum((move(s, 0, 96, 0) for s in range(256)), [])
        assert capture(16 * 7) == sum((move(s, 3 + 17 * (s % 18), 96, 1) for s in range(16)), [])
        prompt("SPRITES ON SAME ROWS:16")

        for invalid in ("257", "-1", "1.5"):
            studio.send(invalid + "\r")
            output = prompt("NEXT COUNT 1-256" if invalid != "1.5" else "?SYNTAX")
            assert "Ready." not in output, output

        studio.send("256\r")
        assert capture(240 * 7) == sum((move(s, 3 + 17 * (s % 18), 96, 1) for s in range(16, 256)), [])
        prompt("SPRITES ON SAME ROWS:256")
        studio.send("1\r")
        assert capture(255 * 7) == sum((move(s, 0, 96, 0) for s in range(1, 256)), [])
        prompt("SPRITES ON SAME ROWS:1")
        studio.send("0\r")
        studio.command("run 1000000")
        output = studio.read_serial()
        assert "Ready." in output, output
    finally:
        studio.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    parser.add_argument("--listing", type=Path, required=True)
    args = parser.parse_args()
    test_control_flow(args.cli, args.rom)
    test_sprites(args.cli, args.rom, poke_address(args.map, args.listing))
