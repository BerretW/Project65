import tempfile
import tkinter as tk
import unittest
from pathlib import Path
from unittest.mock import patch

from PIL import Image, ImageTk

from editor import Editor
from meta_editor import MetaEditor
from assets import Asset, Meta, Project, Source, pack_image
from meta_transform import MetaTransform
from palette_picker import RGB333Picker
from pixel_editor import PixelEditor


class EditorTests(unittest.TestCase):
    def setUp(self):
        try:
            self.editor = Editor()
        except tk.TclError as exc:
            self.skipTest(f"Tk display unavailable: {exc}")
        self.editor.withdraw()
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.addCleanup(self.editor.destroy)

    def test_import_select_export_and_reopen(self):
        root = Path(self.tmp.name)
        image_path = root / "tiles.bmp"
        Image.new("RGB", (16, 8), (255, 0, 0)).save(image_path)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(image_path),)):
            self.editor.import_image()
        self.editor.select_cell(type("Event", (), {"x": 17, "y": 2})())
        self.editor.add_cell()
        self.assertEqual((self.editor.project.assets[0].x, self.editor.project.assets[0].y), (1, 0))
        self.editor.output.selection_set(0)
        self.editor.palette.set(5)
        self.editor.assign_palette()
        project_path = root / "test.p65assets.json"
        export_path = root / "assets.inc65"
        with patch("editor.filedialog.asksaveasfilename", return_value=str(project_path)):
            self.editor.save_project()
        with patch("editor.filedialog.asksaveasfilename", return_value=str(export_path)):
            self.editor.export()
        self.assertIn("p65_asset_tiles_1_0_palette = 5", export_path.read_text(encoding="ascii"))
        with Image.open(root / "assets_tileset.bmp") as bitmap:
            self.assertEqual(bitmap.size, (8, 8))
        with patch("editor.filedialog.askopenfilename", return_value=str(project_path)):
            self.editor.open_project()
        self.assertEqual(self.editor.project.assets[0].palette, 5)
        self.assertEqual(self.editor.project.sources[0].image.size, (16, 8))

    def test_unsaved_changes_are_not_discarded_without_confirmation(self):
        self.editor.project.palettes[0][1] = (1, 2, 3)
        with patch("editor.messagebox.askyesno", return_value=False):
            self.editor.new_project()
        self.assertEqual(self.editor.project.palettes[0][1], (1, 2, 3))

    def test_meta_rectangle_edit_and_reference_protection(self):
        root = Path(self.tmp.name)
        path = root / "tiles.png"
        Image.new("RGBA", (16, 16), "red").save(path)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        self.editor.select_cell(type("Event", (), {"x": 1, "y": 1})())
        dialog = MetaEditor(self.editor, Meta("wall", "tile", 2, 2, [None] * 4))
        dialog.update_idletasks()
        self.assertLessEqual(dialog.grid_frame.winfo_reqwidth(), 180)
        self.assertLessEqual(dialog.grid_frame.winfo_reqheight(), 180)
        dialog.fill_rectangle()
        self.assertEqual(len(dialog.pending), 4)
        dialog.choice.set("(prázdné)")
        dialog.set_cell(3)
        dialog.save()
        self.assertEqual(len(self.editor.project.assets), 3)
        self.assertIsNone(self.editor.project.metas[0].cells[3])
        self.editor.output.selection_set(0)
        with patch("editor.messagebox.showerror") as error:
            self.editor.remove_asset()
        error.assert_called_once()
        self.assertEqual(len(self.editor.project.assets), 3)
        with patch("editor.simpledialog.askstring", return_value="renamed"):
            self.editor.rename_asset()
        self.assertEqual(self.editor.project.metas[0].cells[0], "renamed")
        restored = type(self.editor.project).loads(self.editor.project.dumps())
        self.assertEqual(restored.metas[0].cells[0], "renamed")

    def test_meta_pixel_shift_compacts_and_preserves_shared_assets(self):
        image = Image.new("RGBA", (48, 48))
        image.paste((255, 0, 0, 255), (10, 12, 35, 37))
        assets = [Asset(f"part_{x}_{y}", 0, x, y, 0) for y in range(3) for x in range(3)]
        meta = Meta("ship", "sprite", 3, 3, [asset.name for asset in assets])
        shared = Meta("shared", "sprite", 1, 1, [assets[0].name])
        self.editor.project = Project([Source("ship.png", "sprite", image)], assets,
                                      metas=[meta, shared])
        original = self.editor.project.dumps()
        original_image = self.editor.project.render_meta(meta)
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        transform = MetaTransform(dialog)
        transform.shift(-1, 0)
        transform.compact()
        self.assertEqual(transform.image.size, (32, 32))
        self.assertEqual((transform.offset_x, transform.offset_y), (-10, -12))
        transform.apply()
        self.assertEqual(self.editor.project.dumps(), original)
        self.assertEqual((dialog.meta.width, dialog.meta.height), (2, 2))
        self.assertEqual(len(dialog.buttons), 4)
        with patch("meta_editor.messagebox.askyesno", return_value=True) as confirm:
            dialog.save()
        confirm.assert_called_once()
        project = self.editor.project
        self.assertEqual(len(project.assets), 5)
        self.assertEqual(project.metas[1].cells, ["part_0_0"])
        rendered = project.render_meta(project.metas[0])
        self.assertEqual(rendered.crop((0, 0, 25, 25)).tobytes(),
                         original_image.crop((10, 12, 35, 37)).tobytes())
        self.assertEqual(rendered.getpixel((31, 31))[3], 0)
        restored = Project.loads(project.dumps())
        self.assertEqual(restored.render_meta(restored.metas[0]).tobytes(), rendered.tobytes())
        self.assertEqual(restored.export().count("_palette = 0"), 5)
        self.assertEqual(restored.render_sheets()["sprite"].size, (80, 16))

    def test_meta_transform_preserves_originals_when_declined_and_cancelled(self):
        image = Image.new("RGBA", (32, 16))
        image.paste((255, 0, 0, 255), (9, 0, 24, 16))
        assets = [Asset("left", 0, 0, 0, 0), Asset("right", 0, 1, 0, 0)]
        meta = Meta("ship", "sprite", 2, 1, ["left", "right"])
        self.editor.project = Project([Source("ship.png", "sprite", image)], assets, metas=[meta])
        original = self.editor.project.dumps()
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        transform = MetaTransform(dialog)
        transform.compact()
        transform.close()
        dialog.destroy()
        self.assertEqual(self.editor.project.dumps(), original)
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        transform = MetaTransform(dialog)
        transform.compact()
        transform.apply()
        with patch("meta_editor.messagebox.askyesno", return_value=False):
            dialog.save()
        self.assertEqual([a.name for a in self.editor.project.assets[:2]], ["left", "right"])
        self.assertEqual((self.editor.project.metas[0].width, self.editor.project.metas[0].height), (1, 1))

    def test_meta_transform_refuses_lossy_palette_mixing_and_clipping(self):
        image = Image.new("RGBA", (32, 16))
        image.putpixel((15, 0), (255, 0, 0, 255))
        image.putpixel((16, 0), (0, 0, 255, 255))
        assets = [Asset("red", 0, 0, 0, 0), Asset("blue", 0, 1, 0, 1)]
        meta = Meta("ship", "sprite", 2, 1, ["red", "blue"])
        self.editor.project = Project([Source("ship.png", "sprite", image)], assets, metas=[meta])
        self.editor.project.palettes = [[(0, 0, 0)] * 16 for _ in range(16)]
        self.editor.project.palettes[0][1] = (7, 0, 0)
        self.editor.project.palettes[1][1] = (0, 0, 7)
        original = self.editor.project.dumps()
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        transform = MetaTransform(dialog)
        with patch("meta_transform.messagebox.showinfo") as info:
            transform.shift(0, -1)
        info.assert_called_once()
        transform.compact()
        with patch("meta_transform.messagebox.showerror") as error:
            transform.apply()
        error.assert_called_once()
        self.assertEqual(self.editor.project.dumps(), original)
        self.assertEqual(dialog.pending, [])
        transform.close()
        dialog.destroy()

    def test_both_final_bmp_sheets_are_written(self):
        root = Path(self.tmp.name)
        tile_path = root / "tiles.png"
        sprite_path = root / "sprites.png"
        Image.new("RGBA", (8, 8), (0, 0, 0, 0)).save(tile_path)
        Image.new("RGBA", (16, 16), (255, 0, 0, 255)).save(sprite_path)
        for path, kind in ((tile_path, "tile"), (sprite_path, "sprite")):
            self.editor.kind.set(kind)
            with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
                self.editor.import_image()
            self.editor.add_all()
        with patch("editor.filedialog.asksaveasfilename", return_value=str(root / "assets.inc65")):
            self.editor.export()
        with Image.open(root / "assets_tileset.bmp") as tiles:
            self.assertEqual(tiles.getpixel((0, 0)), (255, 0, 255))
        with Image.open(root / "assets_sprites.bmp") as sprites:
            self.assertEqual(sprites.getpixel((0, 0)), (255, 0, 0))

    def test_drag_selection_creates_meta_and_reuses_existing_assets(self):
        path = Path(self.tmp.name) / "sheet.png"
        Image.new("RGBA", (32, 24), "red").save(path)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(17, 17))
        self.editor.add_cell()
        self.editor.select_cell(event(33, 33))
        self.editor.drag_selection(event(17, 17))
        self.editor.finish_selection(event(17, 17))
        self.assertEqual(self.editor.selection, (0, 1, 1, 2, 2))
        self.editor.add_cell()
        meta = self.editor.project.metas[0]
        self.assertEqual((meta.kind, meta.width, meta.height), ("tile", 2, 2))
        self.assertEqual(meta.cells, ["sheet_1_1", "sheet_2_1", "sheet_1_2", "sheet_2_2"])
        self.assertEqual(len(self.editor.project.assets), 4)
        restored = type(self.editor.project).loads(self.editor.project.dumps())
        self.assertEqual(restored.metas[0].cells, meta.cells)
        self.editor.add_cell()
        self.assertEqual(len(self.editor.project.assets), 4)
        self.assertNotEqual(self.editor.project.metas[0].name, self.editor.project.metas[1].name)

    def test_meta_preview_updates_after_palette_and_grid_changes(self):
        path = Path(self.tmp.name) / "sheet.png"
        Image.new("RGBA", (16, 8), "red").save(path)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(0, 0))
        self.editor.finish_selection(event(17, 0))
        self.editor.add_cell()
        self.assertEqual(self.editor.metas.curselection(), (0,))
        self.assertIsNotNone(self.editor.meta_preview_photo)
        preview = ImageTk.getimage(self.editor.meta_preview_photo).convert("RGB")
        self.assertEqual(preview.getpixel((32, 64)), (255, 0, 0))
        self.editor.project.palettes[0][1:] = [(0, 7, 0)] * 15
        self.editor.update_palette()
        preview = ImageTk.getimage(self.editor.meta_preview_photo).convert("RGB")
        self.assertEqual(preview.getpixel((32, 64)), (0, 255, 0))
        meta = self.editor.project.metas[0]
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        dialog.choice.set("(prázdné)")
        dialog.set_cell(1)
        dialog.save()
        preview = ImageTk.getimage(self.editor.meta_preview_photo).convert("RGB")
        self.assertIn(preview.getpixel((96, 64)), ((212, 212, 212), (168, 168, 168)))
        self.editor.remove_meta()
        self.assertIsNone(self.editor.meta_preview_photo)

    def test_palette_switch_previews_then_assigns_all_meta_assets(self):
        path = Path(self.tmp.name) / "sheet.png"
        Image.new("RGBA", (16, 8), "red").save(path)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(0, 0))
        self.editor.finish_selection(event(17, 0))
        self.editor.add_cell()
        self.editor.output.selection_set(0)
        self.editor.show_asset()
        self.editor.project.palettes[1][1:] = [(0, 7, 0)] * 15
        original_export = self.editor.project.export()
        self.editor.palette.set(1)
        self.editor.preview_palette()
        self.assertEqual([a.palette for a in self.editor.project.assets], [0, 0])
        self.assertEqual(self.editor.project.export(), original_export)
        asset_preview = ImageTk.getimage(self.editor.preview_photo).convert("RGB")
        meta_preview = ImageTk.getimage(self.editor.meta_preview_photo).convert("RGB")
        self.assertEqual(asset_preview.getpixel((64, 64)), (0, 255, 0))
        self.assertEqual(meta_preview.getpixel((32, 64)), (0, 255, 0))
        self.assertIn("nepřiřazeno", self.editor.meta_preview_info.cget("text"))
        self.editor.select_meta()
        meta_preview = ImageTk.getimage(self.editor.meta_preview_photo).convert("RGB")
        self.assertEqual(meta_preview.getpixel((32, 64)), (255, 0, 0))
        self.editor.preview_palette()
        self.editor.assign_meta_palette()
        self.assertEqual([a.palette for a in self.editor.project.assets], [1, 1])
        self.assertEqual(self.editor.meta_preview_info.cget("text"), "Přiřazené palety")

    def test_generating_palette_refreshes_meta_and_source_preview_without_assigning(self):
        path = Path(self.tmp.name) / "orange.png"
        Image.new("RGBA", (16, 8), (255, 128, 0, 255)).save(path)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(0, 0))
        self.editor.finish_selection(event(17, 0))
        self.editor.add_cell()
        self.editor.palette.set(1)
        self.editor.preview_palette()
        self.editor.select_meta()
        before = ImageTk.getimage(self.editor.meta_preview_photo).convert("RGB")
        self.assertNotEqual(before.getpixel((32, 64)), (255, 145, 0))
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.generate_palette()
        meta_preview = ImageTk.getimage(self.editor.meta_preview_photo).convert("RGB")
        source_preview = ImageTk.getimage(self.editor.preview_photo).convert("RGB")
        self.assertEqual(meta_preview.getpixel((32, 64)), (255, 145, 0))
        self.assertEqual(source_preview.getpixel((64, 64)), (255, 145, 0))
        self.assertEqual([a.palette for a in self.editor.project.assets], [0, 0])
        self.assertIn("P1", self.editor.meta_preview_info.cget("text"))
        self.assertIn("nepřiřazeno", self.editor.meta_preview_info.cget("text"))
        self.editor.project.palettes[1][1:] = [(0, 0, 7)] * 15
        self.editor.output.selection_set(0)
        self.editor.show_asset()
        self.editor.palette.set(1)
        self.editor.select_meta()
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.generate_palette()
        asset_preview = ImageTk.getimage(self.editor.preview_photo).convert("RGB")
        self.assertEqual(asset_preview.getpixel((64, 64)), (255, 145, 0))
        self.assertEqual([a.palette for a in self.editor.project.assets], [0, 0])

    def test_palette_scopes_keep_sprites_and_palettes_independent(self):
        path = Path(self.tmp.name) / "sheet.png"
        image = Image.new("RGBA", (32, 16), (255, 128, 0, 255))
        image.paste((64, 32, 128, 255), (16, 0, 32, 16))
        image.save(path)
        self.editor.kind.set("sprite")
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        self.assertEqual(self.editor.palette_scope.get(), "Celý obrázek")
        original_pixels = self.editor.project.sources[0].image.tobytes()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(1, 1))
        self.editor.palette_scope.set("Výběr obrázku")
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.generate_palette()
        orange = list(self.editor.project.palettes[0])
        self.editor.add_cell()
        self.editor.palette.set(1)
        self.editor.select_cell(event(33, 1))
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.generate_palette()
        purple = list(self.editor.project.palettes[1])
        self.editor.add_cell()
        self.assertEqual(orange[1], (7, 4, 0))
        self.assertEqual(purple[1], (2, 1, 4))
        self.assertNotEqual(orange, purple)
        self.assertEqual(self.editor.project.palettes[0], orange)
        self.assertEqual(self.editor.project.sources[0].image.tobytes(), original_pixels)
        self.assertEqual([asset.palette for asset in self.editor.project.assets], [0, 1])
        self.editor.palette.set(0)
        self.editor.update_palette()
        self.assertEqual(self.editor.color_buttons[1].cget("bg"), "#ff9100")
        self.editor.palette.set(1)
        self.editor.update_palette()
        self.assertEqual(self.editor.color_buttons[1].cget("bg"), "#482491")
        restored = Project.loads(self.editor.project.dumps())
        self.assertEqual(restored.palettes[0], [list(c) for c in orange])
        self.assertEqual(restored.palettes[1], [list(c) for c in purple])
        output = restored.export()
        self.assertIn("p65_palette_0:\n    .byte $00, $00, $40, $07", output)
        self.assertIn("p65_palette_1:\n    .byte $00, $00, $14, $02", output)
        self.assertIn("p65_asset_sheet_0_0_palette = 0", output)
        self.assertIn("p65_asset_sheet_1_0_palette = 1", output)

        self.editor.palette_scope.set("Celý obrázek")
        self.editor.palette.set(4)
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.generate_palette()
        self.assertIn(orange[1], self.editor.project.palettes[4])
        self.assertIn(purple[1], self.editor.project.palettes[4])

    def test_selection_palette_uses_entire_rectangle_and_original_color_key(self):
        path = Path(self.tmp.name) / "keyed.png"
        image = Image.new("RGBA", (24, 16), (255, 0, 0, 255))
        image.paste((0, 0, 255, 255), (16, 0, 24, 16))
        image.putpixel((0, 0), (0, 0, 0, 255))
        image.putpixel((9, 0), (0, 0, 0, 255))
        image.save(path)
        self.editor.key.set(True)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(17, 1))
        self.editor.finish_selection(event(33, 17))
        self.editor.palette_scope.set("Výběr obrázku")
        self.editor.palette.set(1)
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.generate_palette()
        colors = self.editor.project.palettes[1][1:3]
        self.assertEqual(set(colors), {(7, 0, 0), (0, 0, 7)})

    def test_palette_generation_rejects_missing_or_transparent_selection(self):
        path = Path(self.tmp.name) / "empty.png"
        Image.new("RGBA", (8, 8), (0, 0, 0, 0)).save(path)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        self.editor.palette_scope.set("Výběr obrázku")
        original = self.editor.project.dumps()
        with patch("editor.messagebox.showinfo") as info:
            self.editor.generate_palette()
        info.assert_called_once()
        self.editor.select_cell(type("Event", (), {"x": 1, "y": 1})())
        with patch("editor.messagebox.showerror") as error, patch("editor.messagebox.askyesno") as confirm:
            self.editor.generate_palette()
        error.assert_called_once()
        confirm.assert_not_called()
        self.assertEqual(self.editor.project.dumps(), original)

    def test_editing_unassigned_palette_refreshes_meta_preview(self):
        path = Path(self.tmp.name) / "green.png"
        Image.new("RGBA", (16, 8), "green").save(path)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(0, 0))
        self.editor.finish_selection(event(17, 0))
        self.editor.add_cell()
        self.editor.project.palettes[1][1:] = [(0, 0, 0)] * 15
        self.editor.palette.set(1)
        self.editor.select_meta()
        with patch("editor.choose_rgb333", return_value=(0, 7, 0)):
            self.editor.edit_color(1)
        preview = ImageTk.getimage(self.editor.meta_preview_photo).convert("RGB")
        self.assertEqual(preview.getpixel((32, 64)), (0, 255, 0))
        self.assertEqual([a.palette for a in self.editor.project.assets], [0, 0])

    def test_cancelling_color_picker_keeps_palette(self):
        before = self.editor.project.dumps()
        with patch("editor.choose_rgb333", return_value=None):
            self.editor.edit_color(1)
        self.assertEqual(self.editor.project.dumps(), before)

    def test_rgb333_picker_offers_all_supported_colors_and_returns_selection(self):
        picker = RGB333Picker(self.editor, (0, 0, 0))
        colors = set()
        for blue in range(8):
            picker.blue.set(blue)
            for green, row in enumerate(picker.buttons):
                for red, button in enumerate(row):
                    actual = button.cget("bg")
                    expected = "#" + "".join(f"{v * 255 // 7:02x}" for v in (red, green, blue))
                    self.assertEqual(actual, expected)
                    colors.add(actual)
        self.assertEqual(len(colors), 512)
        picker.select(7, 3)
        picker.accept()
        self.assertEqual(picker.result, (7, 3, 7))
        picker = RGB333Picker(self.editor, (2, 4, 6))
        picker.cancel()
        self.assertIsNone(picker.result)

    def test_create_and_edit_tile_and_sprite(self):
        event = lambda x, y: type("Event", (), {"x": x * 24 + 1, "y": y * 24 + 1})()
        for kind, size in (("tile", 8), ("sprite", 16)):
            self.editor.kind.set(kind)
            with patch("editor.simpledialog.askstring", return_value=f"new_{kind}"):
                self.editor.new_asset()
            dialog = next(w for w in self.editor.winfo_children() if isinstance(w, PixelEditor))
            dialog.start_stroke(event(0, 0), False)
            dialog.paint(event(size - 1, 0))
            dialog.start_stroke(event(1, 0), True)
            dialog.save()
            asset = self.editor.project.assets[-1]
            source = self.editor.project.sources[asset.source]
            self.assertEqual(source.image.size, (size, size))
            packed = pack_image(source.cell(0, 0), self.editor.project.palettes[0])
            self.assertEqual(packed[0], 0x10)
            self.assertEqual(packed[1], 0x11)
            self.assertEqual(packed[size // 2], 0)
            self.editor.edit_asset()
            dialog = next(w for w in self.editor.winfo_children() if isinstance(w, PixelEditor))
            dialog.clear()
            dialog.undo()
            self.assertEqual(dialog.image.getpixel((0, 0)), (255, 0, 0, 255))
            dialog.clear()
            dialog.destroy()
            self.assertEqual(source.image.getpixel((0, 0)), (255, 0, 0, 255))
        restored = Project.loads(self.editor.project.dumps())
        self.assertIn("p65_asset_new_tile:", restored.export())
        self.assertIn("p65_asset_new_sprite:", restored.export())
        self.assertEqual(restored.render_sheets()["sprite"].getpixel((0, 0)), (255, 0, 0))

    def test_edit_shared_keyed_source_preserves_transparency_and_updates_assets(self):
        path = Path(self.tmp.name) / "keyed.png"
        image = Image.new("RGBA", (16, 8), (0, 0, 0, 255))
        image.putpixel((8, 0), (255, 0, 0, 255))
        image.save(path)
        self.editor.key.set(True)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        self.editor.select_cell(type("Event", (), {"x": 1, "y": 1})())
        self.editor.add_cell()
        self.editor.add_cell()
        self.editor.output.selection_set(0)
        self.editor.show_asset()
        source = self.editor.project.sources[0]
        original = source.image.tobytes()
        self.editor.edit_asset()
        dialog = next(w for w in self.editor.winfo_children() if isinstance(w, PixelEditor))
        dialog.start_stroke(type("Event", (), {"x": 1, "y": 1})(), False)
        self.assertEqual(source.image.tobytes(), original)
        dialog.undo()
        dialog.save()
        self.assertTrue(source.transparent_key)
        self.assertEqual(source.image.tobytes(), original)
        self.editor.edit_asset()
        dialog = next(w for w in self.editor.winfo_children() if isinstance(w, PixelEditor))
        dialog.start_stroke(type("Event", (), {"x": 1, "y": 1})(), False)
        dialog.select_color(8)
        dialog.start_stroke(type("Event", (), {"x": 25, "y": 1})(), False)
        dialog.save()
        self.assertFalse(source.transparent_key)
        self.assertEqual(source.image.getpixel((0, 0)), (255, 0, 0, 255))
        self.assertEqual(source.image.getpixel((1, 0)), (0, 0, 0, 255))
        self.assertEqual(source.image.getpixel((9, 0))[3], 0)
        self.assertEqual(source.image.getpixel((8, 0)), (255, 0, 0, 255))
        restored = Project.loads(self.editor.project.dumps())
        for asset in restored.assets:
            self.assertEqual(pack_image(restored.sources[asset.source].cell(asset.x, asset.y),
                                        restored.palettes[asset.palette])[0], 0x18)
        with Image.open(path) as original_file:
            self.assertEqual(original_file.getpixel((0, 0)), (0, 0, 0, 255))

    def test_new_asset_cancel_and_invalid_name_do_not_change_project(self):
        before = self.editor.project.dumps()
        with patch("editor.simpledialog.askstring", return_value="new_sprite"):
            self.editor.new_asset()
        dialog = next(w for w in self.editor.winfo_children() if isinstance(w, PixelEditor))
        dialog.start_stroke(type("Event", (), {"x": 1, "y": 1})(), False)
        dialog.destroy()
        self.assertEqual(self.editor.project.dumps(), before)
        with patch("editor.simpledialog.askstring", return_value="invalid name"), \
                patch("editor.messagebox.showerror") as error:
            self.editor.new_asset()
        error.assert_called_once()
        self.assertEqual(self.editor.project.dumps(), before)

    def test_picker_copy_paste_clear_and_cancel(self):
        path = Path(self.tmp.name) / "sheet.png"
        image = Image.new("RGBA", (64, 32), (0, 0, 0, 255))
        image.putpixel((1, 0), (255, 0, 0, 255))
        image.putpixel((17, 0), (0, 255, 0, 255))
        image.save(path)
        self.editor.kind.set("sprite")
        self.editor.key.set(True)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(1, 1))
        self.editor.finish_selection(event(33, 1))
        self.editor.copy_cells()
        self.editor.select_cell(event(1, 33))
        self.editor.finish_selection(event(33, 33))
        self.editor.add_cell()
        before = self.editor.project.dumps()
        with patch("editor.messagebox.askyesno", return_value=False):
            self.editor.paste_cells()
            self.editor.clear_cells()
        self.assertEqual(self.editor.project.dumps(), before)
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.paste_cells()
        source = self.editor.project.sources[0]
        self.assertFalse(source.transparent_key)
        self.assertEqual(source.image.getpixel((1, 16)), (255, 0, 0, 255))
        self.assertEqual(source.image.getpixel((17, 16)), (0, 255, 0, 255))
        self.assertEqual(source.image.getpixel((0, 16))[3], 0)
        self.assertEqual(source.image.getpixel((48, 0))[3], 0)
        meta = self.editor.project.metas[0]
        self.assertEqual(self.editor.project.render_meta(meta).getpixel((1, 0)), (255, 0, 0, 255))
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.clear_cells()
        self.assertEqual(len(self.editor.project.assets), 2)
        self.assertEqual(self.editor.project.render_meta(meta).getpixel((1, 0))[3], 0)
        restored = Project.loads(self.editor.project.dumps())
        self.assertEqual(restored.sources[0].image.getpixel((1, 16))[3], 0)

    def test_picker_paste_rejects_wrong_type_and_out_of_bounds(self):
        root = Path(self.tmp.name)
        for kind, size in (("sprite", 16), ("tile", 8)):
            path = root / f"{kind}.png"
            Image.new("RGBA", (size * 2, size), "red").save(path)
            self.editor.kind.set(kind)
            with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
                self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.sources.selection_clear(0, "end")
        self.editor.sources.selection_set(0)
        self.editor.select_source()
        self.editor.select_cell(event(0, 0))
        self.editor.finish_selection(event(33, 0))
        self.editor.copy_cells()
        self.editor.select_cell(event(33, 0))
        before = self.editor.project.dumps()
        with patch("editor.messagebox.showerror") as error:
            self.editor.paste_cells()
        error.assert_called_once()
        self.editor.sources.selection_clear(0, "end")
        self.editor.sources.selection_set(1)
        self.editor.select_source()
        self.editor.select_cell(event(0, 0))
        with patch("editor.messagebox.showerror") as error:
            self.editor.paste_cells()
        error.assert_called_once()
        self.assertEqual(self.editor.project.dumps(), before)

    def test_assign_meta_palette_confirms_shared_assets(self):
        path = Path(self.tmp.name) / "sheet.png"
        Image.new("RGBA", (16, 8), "red").save(path)
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(0, 0))
        self.editor.finish_selection(event(17, 0))
        self.editor.add_cell()
        self.editor.add_cell()
        self.editor.palette.set(3)
        with patch("editor.messagebox.askyesno", return_value=False) as confirm:
            self.editor.assign_meta_palette()
        confirm.assert_called_once()
        self.assertEqual([asset.palette for asset in self.editor.project.assets], [0, 0])
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.assign_meta_palette()
        self.assertEqual([asset.palette for asset in self.editor.project.assets], [3, 3])
        self.assertEqual(self.editor.project.metas[0].cells, self.editor.project.metas[1].cells)

    def test_drag_sprite_and_oversized_selection(self):
        path = Path(self.tmp.name) / "sprites.png"
        Image.new("RGBA", (256, 272), "white").save(path)
        self.editor.kind.set("sprite")
        with patch("editor.filedialog.askopenfilenames", return_value=(str(path),)):
            self.editor.import_image()
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(0, 0))
        self.editor.finish_selection(event(999, 999))
        self.assertEqual(self.editor.selection, (0, 0, 0, 15, 16))
        with patch("editor.messagebox.showerror") as error:
            self.editor.add_cell()
        error.assert_called_once()
        self.assertEqual(self.editor.project.assets, [])
        self.editor.select_cell(event(0, 0))
        self.editor.finish_selection(event(33, 33))
        self.editor.add_cell()
        meta = self.editor.project.metas[0]
        self.assertEqual((meta.kind, meta.width, meta.height), ("sprite", 2, 2))
        self.editor.select_cell(event(0, 0))
        self.editor.finish_selection(event(289, 0))
        self.editor.add_cell()
        meta = self.editor.project.metas[1]
        self.assertEqual((meta.width, meta.height), (10, 1))
        dialog = MetaEditor(self.editor, meta, 1)
        dialog.update_idletasks()
        self.assertEqual(len(dialog.buttons), 10)
        dialog.destroy()


if __name__ == "__main__":
    unittest.main()
