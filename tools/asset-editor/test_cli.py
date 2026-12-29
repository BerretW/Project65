import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from PIL import Image
from assets import pack_image
from project_io import load_project, save_project

HERE = Path(__file__).resolve().parent


class CliTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.project = self.root / "project.p65assets.json"

    def cli(self, *args, ok=True, project=None):
        result = subprocess.run([sys.executable, str(HERE / "cli.py"), "-p",
                                 str(project or self.project), *map(str, args)],
                                capture_output=True, text=True)
        if ok:
            self.assertEqual(result.returncode, 0, result.stderr)
            return json.loads(result.stdout)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        return result

    def test_roundtrip_export(self):
        self.cli("init")
        self.cli("init", ok=False)
        image = Image.new("RGBA", (16, 8), (255, 0, 255, 255))
        image.putpixel((1, 0), (255, 0, 0, 255))
        image.putpixel((9, 0), (0, 255, 0, 255))
        image.save(self.root / "sheet.png")
        self.cli("import", self.root / "sheet.png", "--key", "--auto-palette")
        cells = self.cli("add", 0, 0, 0, "--width", 2, "--meta", "wall")["cells"]
        self.cli("rename", cells[0], "brick")
        self.cli("remove", "brick", ok=False)
        self.cli("paint", "brick", 2, 0, 1)
        self.cli("new-asset", "ship", "--kind", "sprite")
        self.cli("paint", "ship", 0, 0, 2)
        self.cli("render", "wall", self.root / "wall.png", "--meta", "--scale", 2)
        with Image.open(self.root / "wall.png") as preview:
            self.assertEqual(preview.size, (32, 16))
            self.assertEqual(preview.getpixel((16, 0))[3], 0)
        project, _ = load_project(self.project)
        self.assertFalse(project.sources[0].transparent_key)
        self.assertEqual(project.metas[0].cells[0], "brick")
        out = self.root / "output"
        self.cli("export", out)
        self.cli("export", out, ok=False)
        self.cli("export", out, "--force")
        info = json.loads((out / "manifest.json").read_text())
        self.assertEqual(info["counts"], {"tile": 2, "sprite": 1})
        self.assertEqual(len((out / "palettes.bin").read_bytes()), 512)
        for item, asset in zip(info["assets"], project.assets):
            source = project.sources[asset.source]
            raw = (out / item["file"]).read_bytes()
            self.assertEqual(raw[item["offset"]:item["offset"]+item["bytes"]],
                             pack_image(source.cell(asset.x, asset.y), project.palettes[asset.palette], source.key))
        self.assertEqual((out / "assets.inc65").read_text(), project.export())

    def test_batch_and_conflict(self):
        self.cli("init")
        original = self.project.read_bytes()
        batch = self.root / "batch.json"
        batch.write_text(json.dumps([["new-asset", "tile"], ["rename", "missing", "foo"]]))
        self.cli("batch", batch, ok=False)
        self.assertEqual(original, self.project.read_bytes())
        batch.write_text(json.dumps([["new-asset", "tile"], ["paint", "tile", "0", "0", "2"]]))
        project, digest = load_project(self.project)
        self.cli("batch", batch)
        with self.assertRaises(ValueError):
            save_project(project, self.project, expected=digest)
        self.assertEqual(self.cli("info")["counts"]["tile"], 1)
        self.cli("render", "tile", self.project, "--force", ok=False)

    def test_existing_project(self):
        path = HERE / "exampledata" / "project.p65assets.json"
        original = path.read_bytes()
        project, _ = load_project(path)
        out = self.root / "existing"
        self.cli("export", out, project=path)
        self.assertEqual((out / "assets.inc65").read_text(), project.export())
        self.assertEqual((out / "assets.inc65").read_text(), (path.parent / "assets.inc65").read_text())
        self.assertEqual(path.read_bytes(), original)
        self.assertEqual(self.cli("info", project=path)["counts"]["sprite"],
                         sum(project.sources[a.source].kind == "sprite" for a in project.assets))


if __name__ == "__main__":
    unittest.main()
