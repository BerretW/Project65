import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from PIL import Image

from assets import Asset, Meta, Project, Source, auto_palette, pack_image


class AssetTests(unittest.TestCase):
    def setUp(self):
        image = Image.new("RGBA", (16, 8), (255, 0, 0, 255))
        image.putpixel((0, 0), (0, 0, 0, 0))
        image.putpixel((1, 0), (0, 255, 0, 255))
        image.putpixel((8, 0), (0, 0, 255, 255))
        self.project = Project(sources=[Source("tiles.png", "tile", image)])
        self.project.assets = [Asset("first", 0, 0, 0, 2), Asset("second", 0, 1, 0, 2)]

    def test_packed_nibbles_transparency_and_opaque_black(self):
        palette = [(0, 0, 0), (7, 0, 0), (0, 7, 0)] + [(0, 0, 0)] * 13
        image = Image.new("RGBA", (8, 8), (0, 0, 0, 255))
        image.putpixel((0, 0), (255, 0, 0, 0))
        image.putpixel((1, 0), (0, 255, 0, 255))
        packed = pack_image(image, palette)
        self.assertEqual(len(packed), 32)
        self.assertEqual(packed[:2], bytes([0x02, 0x33]))
        keyed = pack_image(image, palette, key=(0, 0, 0))
        self.assertEqual(keyed[:2], bytes([0x02, 0x00]))

    def test_auto_palette_excludes_transparency_and_converts_rgb333(self):
        image = Image.new("RGBA", (2, 1), (255, 128, 0, 255))
        image.putpixel((0, 0), (0, 255, 0, 0))
        palette = auto_palette(image)
        self.assertEqual(len(palette), 16)
        self.assertEqual(palette[1], (7, 4, 0))

    def test_auto_palette_rejects_transparent_images(self):
        with self.assertRaisesRegex(ValueError, "neprůhledné"):
            auto_palette(Image.new("RGBA", (8, 8)))

    def test_project_roundtrip_and_export(self):
        source = self.project.sources[0]
        source.transparent_key = True
        self.project.sources.append(Source("sprite.bmp", "sprite", Image.new("RGBA", (16, 16), "white")))
        self.project.assets.append(Asset("ship", 1, 0, 0, 3))
        self.project.palettes[2][1] = (7, 2, 3)
        restored = Project.loads(self.project.dumps())
        self.assertEqual(restored.sources[0].image.tobytes(), source.image.tobytes())
        self.assertTrue(restored.sources[0].transparent_key)
        self.assertEqual(restored.export(), self.project.export())
        output = restored.export()
        self.assertIn("p65_palette_2:\n    .byte $00, $00, $23, $07", output)
        self.assertIn("p65_asset_first_id = 0", output)
        self.assertIn("p65_asset_second_id = 1", output)
        self.assertIn("p65_asset_ship_palette = 3", output)
        self.assertEqual(len(pack_image(restored.sources[1].image, restored.palettes[3])), 128)

    def test_invalid_project_and_symbol_collisions_rejected(self):
        self.project.assets[1].name = "first_palette"
        with self.assertRaisesRegex(ValueError, "Kolize"):
            self.project.export()
        obj = json.loads(Project().dumps())
        obj["palettes"][0][0] = [8, 0, 0]
        with self.assertRaises(ValueError):
            Project.loads(json.dumps(obj))
        self.project.assets[1].name = "second"
        self.project.assets[1].x = 2
        with self.assertRaises(ValueError):
            self.project.export()

    def test_limit_is_not_silently_truncated(self):
        self.project.assets = [Asset(f"tile_{i}", 0, 0, 0, 0) for i in range(257)]
        with self.assertRaisesRegex(ValueError, "256"):
            self.project.export()

    def test_meta_roundtrip_references_and_bmp_sheets(self):
        image = Image.new("RGBA", (16, 16), (0, 0, 0, 0))
        image.putpixel((1, 0), (255, 0, 0, 255))
        self.project.sources.append(Source("ship.png", "sprite", image))
        self.project.assets.append(Asset("ship", 1, 0, 0, 0))
        self.project.metas = [Meta("wall", "tile", 2, 1, ["first", "second"]),
                              Meta("vessel", "sprite", 2, 1, ["ship", None])]
        restored = Project.loads(self.project.dumps())
        self.assertEqual(restored.metas, self.project.metas)
        obj = json.loads(self.project.dumps())
        del obj["metas"]
        self.assertEqual(Project.loads(json.dumps(obj)).metas, [])
        sheets = restored.render_sheets()
        self.assertEqual(sheets["tile"].size, (16, 8))
        self.assertEqual(sheets["sprite"].size, (16, 16))
        self.assertEqual(sheets["sprite"].getpixel((0, 0)), (255, 0, 255))
        self.assertEqual(sheets["sprite"].getpixel((1, 0)), (255, 0, 0))
        restored.metas[0].cells[0] = "ship"
        with self.assertRaisesRegex(ValueError, "typ"):
            restored.validate()

    def test_meta_preview_uses_each_palette_and_preserves_transparency(self):
        image = Image.new("RGBA", (8, 8), (255, 0, 0, 255))
        image.putpixel((0, 0), (0, 0, 0, 0))
        image.putpixel((1, 0), (255, 0, 255, 255))
        project = Project(sources=[Source("tile.png", "tile", image)],
                          assets=[Asset("red", 0, 0, 0, 0), Asset("blue", 0, 0, 0, 1)])
        project.palettes[1] = [(0, 0, 7)] * 16
        meta = Meta("test", "tile", 2, 2, ["red", "blue", None, "red"])
        rendered = project.render_meta(meta)
        self.assertEqual(rendered.size, (16, 16))
        self.assertEqual(rendered.getpixel((0, 0))[3], 0)
        self.assertEqual(rendered.getpixel((1, 0)), (255, 0, 255, 255))
        self.assertEqual(rendered.getpixel((2, 0)), (255, 0, 0, 255))
        self.assertEqual(rendered.getpixel((10, 0)), (0, 0, 255, 255))
        self.assertEqual(rendered.getpixel((0, 8))[3], 0)
        self.assertEqual(rendered.getpixel((10, 8)), (255, 0, 0, 255))
        sprite = Image.new("RGBA", (16, 16), (255, 0, 0, 255))
        project.sources.append(Source("sprite.png", "sprite", sprite))
        project.assets.append(Asset("ship", 1, 0, 0, 0))
        rendered = project.render_meta(Meta("ship", "sprite", 1, 2, ["ship", None]))
        self.assertEqual(rendered.size, (16, 32))
        self.assertEqual(rendered.getpixel((0, 0)), (255, 0, 0, 255))
        self.assertEqual(rendered.getpixel((0, 16))[3], 0)

    def test_empty_and_colliding_meta_are_rejected(self):
        self.project.metas = [Meta("wall", "tile", 1, 1, [None])]
        self.project.dumps()
        with self.assertRaisesRegex(ValueError, "neobsahuje"):
            self.project.export()
        self.project.metas = [Meta("wall", "tile", 1, 1, ["first"]),
                              Meta("WALL", "tile", 1, 1, ["second"])]
        with self.assertRaisesRegex(ValueError, "Kolize"):
            self.project.validate()
        self.project.metas = [Meta("put", "tile", 1, 1, ["first"])]
        self.project.validate()

    @unittest.skipUnless(shutil.which("ca65") and shutil.which("ld65"), "ca65 and ld65 not installed")
    def test_meta_export_is_data_only_with_linked_tables(self):
        image = Image.new("RGBA", (16, 16), "white")
        self.project.sources.append(Source("ship.png", "sprite", image))
        self.project.assets.append(Asset("ship", 1, 0, 0, 3))
        self.project.metas = [
            Meta("wall", "tile", 2, 2, ["first", None, "second", "first"]),
            Meta("ship", "sprite", 2, 1, ["ship", None]),
        ]
        output = self.project.export()
        self.assertNotIn("_draw:", output)
        self.assertNotIn("p65_meta_put", output)
        self.assertNotIn("P65_META_", output)
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "assets.inc65").write_text(output, encoding="ascii")
            (root / "test.asm").write_text('.segment "CODE"\n.include "assets.inc65"\n', encoding="ascii")
            (root / "test.cfg").write_text(
                'MEMORY { ROM: start = $0000, size = $1000, file = %O; }\n'
                'SEGMENTS { CODE: load = ROM, type = ro; }\n', encoding="ascii")
            for command in (["ca65", "test.asm", "-o", "test.o"],
                            ["ld65", "-C", "test.cfg", "test.o", "-o", "test.bin"]):
                result = subprocess.run(command, cwd=root, capture_output=True, text=True, errors="replace")
                self.assertEqual(result.returncode, 0, result.stderr)
            data = (root / "test.bin").read_bytes()
            sprite_address = 2 * 32 + 2 * 32
            tables = bytes([2, 2, 0, 2, 0, 255, 1, 2, 0, 2,
                            2, 1, sprite_address, 0, 3, 0, 0, 255])
            self.assertEqual(len(data), sprite_address + 128 + len(tables))
            self.assertEqual(data[-len(tables):], tables)

    @unittest.skipUnless(shutil.which("ca65"), "ca65 not installed")
    def test_export_assembles_and_has_expected_bytes(self):
        self.project.palettes[2][1] = (7, 2, 3)
        self.project.assets[0].name = "lda"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "assets.inc65").write_text(self.project.export(), encoding="ascii")
            (root / "test.asm").write_text(
                '.setcpu "65C02"\n.segment "CODE"\n.include "assets.inc65"\n'
                '.assert p65_tileset_end - p65_tileset = 64, error, "size"\n'
                '.assert p65_asset_lda_id = 0, error, "first"\n'
                '.assert p65_asset_second_id = 1, error, "second"\n',
                encoding="ascii",
            )
            result = subprocess.run(["ca65", "test.asm", "-o", "test.o"], cwd=root,
                                    capture_output=True, text=True, errors="replace")
            self.assertEqual(result.returncode, 0, result.stderr)
            if shutil.which("ld65"):
                (root / "test.cfg").write_text(
                    'MEMORY { ROM: start = $0000, size = $1000, file = %O; }\n'
                    'SEGMENTS { CODE: load = ROM, type = ro; }\n', encoding="ascii")
                result = subprocess.run(["ld65", "-C", "test.cfg", "test.o", "-o", "test.bin"],
                                        cwd=root, capture_output=True, text=True, errors="replace")
                self.assertEqual(result.returncode, 0, result.stderr)
                source = self.project.sources[0]
                expected_palette = bytes(v for r, g, b in self.project.palettes[2] for v in (g * 16 + b, r))
                expected = expected_palette + b"".join(
                    pack_image(source.cell(a.x, a.y), self.project.palettes[a.palette])
                    for a in self.project.assets
                )
                self.assertEqual((root / "test.bin").read_bytes(), expected)


if __name__ == "__main__":
    unittest.main()
