#!/usr/bin/env python3
"""Convert tilemap.bmp and sprites.bmp into Project65 SHMUP assets."""

import argparse
from pathlib import Path

from PIL import Image


PALETTE_4BPP = (
    (0, 0, 0), (255, 0, 0), (0, 255, 0), (255, 255, 0),
    (0, 0, 255), (255, 0, 255), (0, 255, 255), (255, 255, 255),
    (0, 0, 0), (36, 36, 36), (73, 73, 73), (109, 109, 109),
    (146, 146, 146), (182, 182, 182), (219, 219, 219), (255, 255, 255),
)


def palette_index(rgb):
    r, g, b = rgb[:3]
    return min(
        range(16),
        key=lambda i: (r - PALETTE_4BPP[i][0]) ** 2
        + (g - PALETTE_4BPP[i][1]) ** 2
        + (b - PALETTE_4BPP[i][2]) ** 2,
    )


def make_tilemap(path):
    image = Image.new("RGB", (320, 240), (8, 24, 48))
    px = image.load()
    for y in range(240):
        for x in range(320):
            if y < 48:
                px[x, y] = (8, 24, 48)
            elif y % 16 < 4:
                px[x, y] = (24, 72, 96)
            else:
                px[x, y] = (12, 12, 24)
            if (x + y) % 64 == 0:
                px[x, y] = (220, 32, 32)
    image.save(path)


def make_sprites(path):
    image = Image.new("RGB", (128, 128), (0, 0, 0))
    px = image.load()
    colors = (PALETTE_4BPP[7], PALETTE_4BPP[1], PALETTE_4BPP[3],
              PALETTE_4BPP[5], PALETTE_4BPP[6])

    def box(sx, sy, cx, cy, color):
        for y in range(max(0, cy - 6), min(16, cy + 7)):
            for x in range(max(0, cx - 6), min(16, cx + 7)):
                dx, dy = abs(x - cx), abs(y - cy)
                if dx + dy < 9:
                    px[sx * 16 + x, sy * 16 + y] = color

    box(0, 0, 8, 8, colors[0])
    for i in range(1, 5):
        sx, sy = i % 8, i // 8
        box(sx, sy, 8, 8, colors[i])
    image.save(path)


def quantize_tile(source):
    tiles = []
    ids = {}
    tile_map = bytearray(64 * 64 * 2)

    for map_y in range(64):
        for map_x in range(64):
            if map_x >= 40 or map_y >= 30:
                tile_id, palette = 0, 0
            else:
                pattern = []
                sx = map_x * 8
                sy = map_y * 8
                for y in range(sy, sy + 8):
                    for x in range(sx, sx + 8):
                        pattern.append(palette_index(source.getpixel((x, y))))
                key = bytes(pattern)
                tile_id = ids.get(key)
                if tile_id is None:
                    if len(tiles) >= 255:
                        tile_id = 0
                    else:
                        tile_id = len(tiles) + 1
                        ids[key] = tile_id
                        tiles.append(pattern)
                palette = 0
            offset = 2 * (map_y * 64 + map_x)
            tile_map[offset] = tile_id
            tile_map[offset + 1] = palette

    tileset = bytearray(256 * 32)
    for tile_id, pattern in enumerate(tiles, start=1):
        for row in range(8):
            left = pattern[row * 8]
            right = pattern[row * 8 + 7]
            for col in range(8):
                pass
            high = 0
            low = 0
            for col in range(4):
                high |= pattern[row * 8 + col] << (28 - col * 4)
            for col in range(4, 8):
                low |= pattern[row * 8 + col] << (28 - (col - 4) * 4)
            base = tile_id * 32 + row * 4
            # A4 tileset uses two pixels per byte in 4bpp.
            for col in range(4):
                tileset[base + col] = (
                    (pattern[row * 8 + col * 2] << 4)
                    | pattern[row * 8 + col * 2 + 1]
                )

    return bytes(tileset), bytes(tile_map)


def sprite_4bpp(source, sx, sy):
    out = bytearray(128)
    for y in range(16):
        for x in range(8):
            left = palette_index(source.getpixel((sx * 16 + x * 2, sy * 16 + y)))
            right = palette_index(source.getpixel((sx * 16 + x * 2 + 1, sy * 16 + y)))
            out[y * 8 + x] = (left << 4) | right
    return out


def sprite_mono(source, sx, sy):
    out = bytearray(32)
    for y in range(16):
        value_lo = 0
        value_hi = 0
        for x in range(8):
            if palette_index(source.getpixel((sx * 16 + x, sy * 16 + y))) != 0:
                value_hi |= 1 << (7 - x)
            if palette_index(source.getpixel((sx * 16 + x + 8, sy * 16 + y))) != 0:
                value_lo |= 1 << (7 - x)
        out[y * 2] = value_hi
        out[y * 2 + 1] = value_lo
    return out


def ca65_bytes(name, data):
    lines = [f"{name}:"]
    for offset in range(0, len(data), 16):
        chunk = data[offset:offset + 16]
        lines.append("    .byte " + ", ".join(f"${b:02X}" for b in chunk))
    return "\n".join(lines) + "\n"


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tilemap", type=Path, default=root / "examples" / "shmup" / "tilemap.bmp")
    parser.add_argument("--sprites", type=Path, default=root / "examples" / "shmup" / "sprites.bmp")
    parser.add_argument("--out", type=Path, default=root / "output" / "examples" / "shmup")
    args = parser.parse_args()

    args.out.mkdir(parents=True, exist_ok=True)
    if not args.tilemap.exists():
        make_tilemap(args.tilemap)
    if not args.sprites.exists():
        make_sprites(args.sprites)

    tile_image = Image.open(args.tilemap).convert("RGB")
    sprite_image = Image.open(args.sprites).convert("RGB")
    if tile_image.size != (320, 240):
        raise ValueError(f"tilemap.bmp must be 320x240, got {tile_image.size}")
    if sprite_image.size != (128, 128):
        raise ValueError(f"sprites.bmp must be 128x128, got {sprite_image.size}")

    tileset, tilemap = quantize_tile(tile_image)
    (args.out / "shmup_tilemap.bin").write_bytes(tilemap)
    (args.out / "shmup_tileset.bin").write_bytes(tileset)
    (args.out / "shmup_sprites.bin").write_bytes(
        b"".join(sprite_4bpp(sprite_image, sx, sy) for sy in range(8) for sx in range(8))
    )

    inc = ["; Generated by tools/convert_shmup_assets.py\n"]
    inc.append(ca65_bytes("shmup_tilemap", tilemap))
    inc.append(ca65_bytes("shmup_tileset", tileset))
    for i, (sx, sy) in enumerate(((0, 0), (1, 0), (2, 0), (3, 0))):
        inc.append(ca65_bytes(f"sprite_mono_{i}", sprite_mono(sprite_image, sx, sy)))
    (args.out / "shmup_assets.inc65").write_text("".join(inc), encoding="ascii")

    print(f"Generated assets in {args.out}")
    print(f"  tileset: {len(tileset)} bytes")
    print(f"  tilemap: {len(tilemap)} bytes")
    print(f"  sprite sheet: 8192 bytes")


if __name__ == "__main__":
    main()
