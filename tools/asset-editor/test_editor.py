import tempfile
import tkinter as tk
import unittest
from pathlib import Path
from unittest.mock import patch

from PIL import Image, ImageTk

from editor import Editor
from meta_editor import MetaEditor
from assets import Asset, Meta, Project, Source, pack_image
from meta_pixel_editor import MetaPixelEditor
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
        names = patch("editor.simpledialog.askstring",
                      side_effect=lambda *args, **kwargs: kwargs.get("initialvalue"))
        names.start()
        self.addCleanup(names.stop)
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
        self.assertIn("p65_asset_T1_palette = 5", export_path.read_text(encoding="ascii"))
        with Image.open(root / "assets_tileset.bmp") as bitmap:
            self.assertEqual(bitmap.size, (8, 8))
        with patch("editor.filedialog.askopenfilename", return_value=str(project_path)):
            self.editor.open_project()
        self.assertEqual(self.editor.project.assets[0].palette, 5)
        self.assertEqual(self.editor.project.sources[0].image.size, (16, 8))

    def test_search_zoom_and_external_change(self):
        from project_io import load_project, save_project
        path = Path(self.tmp.name) / "shared.p65assets.json"
        project = Project([Source("sheet", "tile", Image.new("RGBA", (16, 8)))],
                          [Asset("first", 0, 0, 0, 0), Asset("second", 0, 1, 0, 0)])
        save_project(project, path, create=True)
        self.editor.open_project(path)
        self.editor.query.set("second")
        self.assertEqual(len(self.editor.visible_assets), 1)
        self.assertIn("T001", self.editor.output.get(0))
        self.editor.sources.selection_set(0)
        self.editor.zoom.set(4)
        self.editor.show_source()
        self.editor.select_cell(type("Event", (), {"x": 33, "y": 2})())
        self.assertEqual(self.editor.cell, (0, 1, 0))
        project, digest = load_project(path)
        project.assets[0].palette = 3
        save_project(project, path, expected=digest)
        with patch("editor.messagebox.showerror") as error:
            self.editor.save_project()
            error.assert_called_once()
        self.assertEqual(load_project(path)[0].assets[0].palette, 3)

    def test_game_editor_stages_changes_and_preserves_references(self):
        from game_editor import GameEditor
        from game_data import Animation, make_mask, new_map
        project = Project([Source("tile", "tile", Image.new("RGBA", (8,8), "red"))],
                          [Asset("wall",0,0,0,0)])
        project.tilemaps = [new_map("level",2,2)]
        project.animations = [Animation("flash","tile",True,[["wall",6]])]
        project.masks = [make_mask(project,"hit",project.assets[0])]
        self.editor.project = project
        self.editor.refresh()
        dlg = GameEditor(self.editor)
        dlg.withdraw()
        dlg.map_panel.brush.set("wall")
        dlg.map_panel.paint(type("Event", (), {"x":1,"y":1})(),False)
        dlg.anim_panel.ticks.set(10)
        dlg.anim_panel.change_frame(True)
        dlg.mask_panel.paint(type("Event", (), {"x":1,"y":1})(),0)
        self.assertIsNone(project.tilemaps[0].cells[0])
        dlg.apply()
        self.assertEqual(self.editor.project.tilemaps[0].cells[0],"wall")
        self.assertEqual(self.editor.project.animations[0].frames,[["wall",10]])
        self.assertEqual(self.editor.project.masks[0].pixels[0],0)
        self.editor.output.selection_set(0)
        with patch("editor.simpledialog.askstring",return_value="brick"):
            self.editor.rename_asset()
        self.assertEqual(self.editor.project.tilemaps[0].cells[0],"brick")
        self.assertEqual(self.editor.project.animations[0].frames,[["brick",10]])
        self.assertEqual(self.editor.project.masks[0].asset,"brick")
        self.editor.output.selection_set(0)
        with patch("editor.messagebox.showerror") as error:
            self.editor.remove_asset()
            error.assert_called_once()
        self.assertEqual(len(self.editor.project.assets),1)

    def test_unsaved_changes_are_not_discarded_without_confirmation(self):
        self.editor.project.palettes[0][1] = (1, 2, 3)
        with patch("editor.messagebox.askyesno", return_value=False):
            self.editor.new_project()
        self.assertEqual(self.editor.project.palettes[0][1], (1, 2, 3))

    def test_creation_names_for_individual_assets_and_metaobjects(self):
        source = Source("sheet.png", "sprite", Image.new("RGBA", (32, 16), "red"))
        self.editor.project = Project([source])
        self.editor.refresh()
        self.editor.sources.selection_set(0)
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(1, 1))
        with patch("editor.simpledialog.askstring", return_value="ship") as name:
            self.editor.add_cell()
        self.assertEqual(name.call_args.kwargs["initialvalue"], "S1")
        self.assertEqual(self.editor.project.assets[0].name, "ship")
        self.editor.finish_selection(event(33, 1))
        with patch("editor.simpledialog.askstring", return_value="fleet") as name:
            self.editor.add_cell()
        self.assertEqual(name.call_args.kwargs["initialvalue"], "S1")
        self.assertEqual(self.editor.project.metas[0].name, "fleet")
        self.assertEqual(self.editor.project.metas[0].cells, ["ship", "fleet_1"])
        self.editor.add_cell()
        self.assertEqual(self.editor.project.metas[1].name, "S1")
        self.editor.add_cell()
        self.assertEqual(self.editor.project.metas[2].name, "S2")
        restored = Project.loads(self.editor.project.dumps())
        self.assertIn("p65_asset_ship:", restored.export())
        self.assertIn("p65_meta_fleet:", restored.export())

    def test_automatic_batch_names_and_independent_meta_defaults(self):
        tile = Source("tiles.png", "tile", Image.new("RGBA", (24, 8), "red"))
        sprite = Source("sprites.png", "sprite", Image.new("RGBA", (32, 16), "red"))
        self.editor.project = Project([tile, sprite], [Asset("t1", 0, 0, 0, 0)])
        self.editor.refresh()
        self.editor.sources.selection_set(0)
        with patch("editor.simpledialog.askstring") as name:
            self.editor.add_all()
        name.assert_not_called()
        self.assertEqual([a.name for a in self.editor.project.assets], ["t1", "T2", "T3", "T4"])
        self.editor.sources.selection_clear(0, "end")
        self.editor.sources.selection_set(1)
        self.editor.select_source()
        self.editor.add_all()
        self.assertEqual([a.name for a in self.editor.project.assets[-2:]], ["S1", "S2"])
        with patch("editor.simpledialog.askstring", return_value="custom") as name, \
                patch("editor.simpledialog.askinteger", side_effect=[1, 1]):
            self.editor.add_meta()
        self.assertEqual(name.call_args.kwargs["initialvalue"], "S1")
        dialog = next(w for w in self.editor.winfo_children() if isinstance(w, MetaEditor))
        self.assertEqual(dialog.meta.name, "custom")
        dialog.destroy()
        with patch("editor.simpledialog.askstring", return_value=None) as name:
            self.editor.new_asset()
        self.assertEqual(name.call_args.kwargs["initialvalue"], "T5")
        self.editor.kind.set("sprite")
        with patch("editor.simpledialog.askstring", return_value=None) as name:
            self.editor.new_asset()
        self.assertEqual(name.call_args.kwargs["initialvalue"], "S3")

    def test_cancelled_invalid_and_duplicate_names_do_not_change_project(self):
        source = Source("tiles.png", "tile", Image.new("RGBA", (16, 8), "red"))
        self.editor.project = Project([source], [Asset("T1", 0, 0, 0, 0)])
        self.editor.refresh()
        self.editor.sources.selection_set(0)
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(1, 1))
        before = self.editor.project.dumps()
        with patch("editor.simpledialog.askstring", return_value=None):
            self.editor.add_cell()
        self.assertEqual(self.editor.project.dumps(), before)
        for invalid in ("bad name", "t1"):
            with patch("editor.simpledialog.askstring", return_value=invalid), \
                    patch("editor.messagebox.showerror") as error:
                self.editor.add_cell()
            error.assert_called_once()
            self.assertEqual(self.editor.project.dumps(), before)
        self.editor.finish_selection(event(17, 1))
        with patch("editor.simpledialog.askstring", return_value=None):
            self.editor.add_cell()
        self.assertEqual(self.editor.project.dumps(), before)
        with patch("editor.simpledialog.askstring", return_value="bad name"), \
                patch("editor.messagebox.showerror") as error:
            self.editor.add_cell()
        error.assert_called_once()
        self.assertEqual(self.editor.project.dumps(), before)

    def test_meta_asset_visibility_is_only_a_view_and_tracks_selection(self):
        source = Source("tiles.png", "tile", Image.new("RGBA", (32, 8), "red"))
        assets = [Asset(name, 0, index, 0, 0) for index, name in enumerate(("part_a", "free_a", "part_b", "free_b"))]
        metas = [Meta("wall", "tile", 2, 1, ["part_a", "part_b"]),
                 Meta("shared", "tile", 1, 1, ["part_a"])]
        self.editor.project = Project([source], assets, metas=metas)
        self.editor.refresh()
        original_project = self.editor.project.dumps()
        original_export = self.editor.project.export()
        self.assertFalse(self.editor.show_meta_assets.get())
        self.assertEqual([a.name for a in self.editor.visible_assets], ["free_a", "free_b"])
        self.assertTrue(self.editor.output.get(0).startswith("T001"))
        self.assertTrue(self.editor.output.get(1).startswith("T003"))
        self.editor.select_output_asset(assets[3])
        self.editor.show_asset()
        self.editor.show_meta_assets.set(True)
        self.editor.refresh()
        self.assertEqual(self.editor.output.curselection(), (3,))
        self.assertIn("META", self.editor.output.get(0))
        self.assertIs(self.editor.selected_output_asset(), assets[3])
        self.assertEqual(self.editor.project.dumps(), original_project)
        self.assertEqual(self.editor.project.export(), original_export)
        self.editor.select_output_asset(assets[0])
        self.editor.show_asset()
        self.editor.show_meta_assets.set(False)
        self.editor.refresh()
        self.assertEqual(self.editor.output.curselection(), ())
        self.assertIsNone(self.editor.preview_asset)
        self.assertEqual(self.editor.project.dumps(), original_project)

    def test_filtered_asset_actions_use_visible_entries_and_real_ids(self):
        source = Source("tiles.png", "tile", Image.new("RGBA", (32, 8), "red"))
        assets = [Asset(name, 0, index, 0, 0) for index, name in enumerate(("part_a", "free_a", "part_b", "free_b"))]
        self.editor.project = Project([source], list(assets),
                                      metas=[Meta("wall", "tile", 2, 1, ["part_a", "part_b"])])
        self.editor.refresh()
        self.editor.select_output_asset(assets[3])
        self.editor.palette.set(5)
        self.editor.assign_palette()
        self.assertEqual(assets[3].palette, 5)
        self.assertEqual(assets[1].palette, 0)
        self.editor.move_asset(-1)
        self.assertEqual([asset.name for asset in self.editor.project.assets],
                         ["part_a", "free_b", "part_b", "free_a"])
        self.assertIs(self.editor.selected_output_asset(), assets[3])
        self.assertEqual(self.editor.output.curselection(), (0,))
        self.assertTrue(self.editor.output.get(0).startswith("T001"))
        with patch("editor.simpledialog.askstring", return_value="renamed"):
            self.editor.rename_asset()
        self.assertEqual(assets[3].name, "renamed")
        self.editor.remove_asset()
        self.assertNotIn(assets[3], self.editor.project.assets)
        self.assertEqual([a.name for a in self.editor.visible_assets], ["free_a"])
        self.assertTrue(self.editor.output.get(0).startswith("T002"))

    def test_meta_changes_recalculate_visibility_and_keep_selected_asset(self):
        source = Source("tiles.png", "tile", Image.new("RGBA", (24, 8), "red"))
        assets = [Asset(name, 0, index, 0, 0) for index, name in enumerate(("first", "free", "other"))]
        meta = Meta("wall", "tile", 1, 1, ["first"])
        self.editor.project = Project([source], assets, metas=[meta])
        self.editor.refresh()
        self.editor.select_output_asset(assets[1])
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        dialog.choice.set("other")
        dialog.set_cell(0)
        dialog.save()
        self.assertEqual([a.name for a in self.editor.visible_assets], ["first", "free"])
        self.assertIs(self.editor.selected_output_asset(), assets[1])
        self.assertEqual(self.editor.output.curselection(), (1,))
        self.editor.remove_meta()
        self.assertEqual([a.name for a in self.editor.visible_assets], ["first", "free", "other"])
        self.assertIs(self.editor.selected_output_asset(), assets[1])

    def test_rename_meta_updates_selection_export_and_project(self):
        for kind, size in (("sprite", 16), ("tile", 8)):
            with self.subTest(kind=kind):
                source = Source("sheet.png", kind, Image.new("RGBA", (size, size), "red"))
                asset = Asset("piece", 0, 0, 0, 0)
                meta = Meta("old", kind, 1, 1, ["piece"])
                self.editor.project = Project([source], [asset], metas=[meta])
                self.editor.refresh()
                self.editor.metas.selection_clear(0, "end")
                self.editor.metas.selection_set(0)
                self.editor.select_meta()
                preview = self.editor.project.render_meta(meta).tobytes()
                with patch("editor.simpledialog.askstring", return_value="new_name") as prompt:
                    self.editor.rename_meta()
                self.assertEqual(prompt.call_args.kwargs["initialvalue"], "old")
                self.assertEqual(self.editor.metas.curselection(), (0,))
                self.assertIn("new_name", self.editor.metas.get(0))
                self.assertEqual(meta.cells, ["piece"])
                self.assertEqual(self.editor.project.render_meta(meta).tobytes(), preview)
                restored = Project.loads(self.editor.project.dumps())
                self.assertEqual(restored.metas[0].name, "new_name")
                self.assertIn("p65_meta_new_name:", restored.export())
                self.assertNotIn("p65_meta_old:", restored.export())

    def test_rename_meta_cancel_and_invalid_names_leave_project_unchanged(self):
        source = Source("sheet.png", "tile", Image.new("RGBA", (8, 8), "red"))
        self.editor.project = Project([source], [Asset("piece", 0, 0, 0, 0)],
                                      metas=[Meta("first", "tile", 1, 1, ["piece"]),
                                             Meta("second", "tile", 1, 1, ["piece"])])
        self.editor.refresh()
        before = self.editor.project.dumps()
        with patch("editor.messagebox.showinfo") as info:
            self.editor.rename_meta()
        info.assert_called_once()
        self.editor.metas.selection_set(0)
        for name in (None, "first"):
            with patch("editor.simpledialog.askstring", return_value=name):
                self.editor.rename_meta()
            self.assertEqual(self.editor.project.dumps(), before)
        for name in ("bad name", "SECOND", ""):
            with patch("editor.simpledialog.askstring", return_value=name), \
                    patch("editor.messagebox.showerror") as error:
                self.editor.rename_meta()
            error.assert_called_once()
            self.assertEqual(self.editor.project.dumps(), before)
            self.assertEqual(self.editor.metas.curselection(), (0,))

    def test_rename_meta_parts_handles_shared_repeated_and_name_collisions(self):
        image = Image.new("RGBA", (40, 8), "red")
        assets = [Asset(name, 0, index, 0, 0) for index, name in enumerate(
            ("first", "shared", "last", "T1_1", "T1_3_palette"))]
        meta = Meta("T1", "tile", 2, 2, ["first", "shared", "first", "last"])
        other = Meta("T2", "tile", 1, 1, ["shared"])
        self.editor.project = Project([Source("sheet.png", "tile", image)], assets,
                                      metas=[meta, other])
        self.editor.refresh()
        self.editor.metas.selection_set(0)
        self.editor.select_meta()
        before = self.editor.project.dumps()
        original_render = self.editor.project.render_meta(meta).tobytes()
        with patch("editor.messagebox.askyesno", return_value=False):
            self.editor.rename_meta_parts()
        self.assertEqual(self.editor.project.dumps(), before)
        with patch("editor.messagebox.askyesno", return_value=True) as confirm:
            self.editor.rename_meta_parts()
        self.assertIn("Sdílených částí ponecháno: 1", confirm.call_args.args[1])
        self.assertEqual(meta.cells, ["T1_2", "shared", "T1_2", "T1_4"])
        self.assertEqual(other.cells, ["shared"])
        self.assertEqual([a.name for a in assets], ["T1_2", "shared", "T1_4", "T1_1", "T1_3_palette"])
        self.assertEqual(self.editor.project.render_meta(meta).tobytes(), original_render)
        self.assertEqual(self.editor.metas.curselection(), (0,))
        restored = Project.loads(self.editor.project.dumps())
        output = restored.export()
        self.assertIn("p65_asset_T1_2_id = 0", output)
        self.assertIn("p65_asset_shared_id = 1", output)
        self.assertIn("p65_asset_T1_4_id = 2", output)
        self.assertIn("p65_meta_T1:\n    .byte 2, 2", output)
        self.assertNotIn("p65_asset_first:", output)
        with patch("editor.messagebox.showinfo") as info, patch("editor.messagebox.askyesno") as confirm:
            self.editor.rename_meta_parts()
        info.assert_called_once()
        confirm.assert_not_called()

    def test_new_meta_parts_use_meta_name_and_avoid_existing_symbols(self):
        image = Image.new("RGBA", (24, 8), "red")
        source = Source("sheet.png", "tile", image)
        existing = Asset("wall_1_palette", 0, 0, 0, 0)
        self.editor.project = Project([source], [existing])
        self.editor.refresh()
        self.editor.sources.selection_set(0)
        event = lambda x, y: type("Event", (), {"x": x, "y": y})()
        self.editor.select_cell(event(17, 1))
        self.editor.finish_selection(event(33, 1))
        with patch("editor.simpledialog.askstring", return_value="wall"):
            self.editor.add_cell()
        meta = self.editor.project.metas[0]
        self.assertEqual(meta.cells, ["wall_2", "wall_3"])
        restored = Project.loads(self.editor.project.dumps())
        self.assertIn("p65_asset_wall_2:", restored.export())
        self.assertIn("p65_asset_wall_3:", restored.export())

    def test_rename_meta_parts_handles_swaps_and_long_names(self):
        image = Image.new("RGBA", (16, 8), "red")
        assets = [Asset("T1_2", 0, 0, 0, 0), Asset("T1_1", 0, 1, 0, 0)]
        meta = Meta("T1", "tile", 2, 1, ["T1_2", "T1_1"])
        self.editor.project = Project([Source("sheet.png", "tile", image)], assets, metas=[meta])
        self.editor.refresh()
        self.editor.metas.selection_set(0)
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.rename_meta_parts()
        self.assertEqual(meta.cells, ["T1_1", "T1_2"])
        self.assertEqual([a.name for a in assets], ["T1_1", "T1_2"])
        self.assertEqual([(a.x, a.y) for a in assets], [(0, 0), (1, 0)])
        meta.name = "L" * 64
        self.editor.refresh()
        with patch("editor.messagebox.askyesno", return_value=True):
            self.editor.rename_meta_parts()
        self.assertEqual(meta.cells, ["L" * 62 + "_1", "L" * 62 + "_2"])
        self.editor.project.validate()

    def test_generated_meta_parts_use_name_during_editor_and_transform(self):
        image = Image.new("RGBA", (16, 8))
        image.putpixel((7, 0), (255, 0, 0, 255))
        image.putpixel((8, 0), (255, 0, 0, 255))
        source = Source("sheet.png", "tile", image)
        self.editor.project = Project([source])
        self.editor.refresh()
        self.editor.sources.selection_set(0)
        self.editor.select_cell(type("Event", (), {"x": 1, "y": 1})())
        dialog = MetaEditor(self.editor, Meta("bridge", "tile", 2, 1, [None, None]))
        dialog.fill_rectangle()
        self.assertEqual(dialog.meta.cells, ["bridge_1", "bridge_2"])
        transform = MetaTransform(dialog)
        transform.compact()
        transform.apply()
        self.assertEqual(dialog.meta.cells, ["bridge_3"])
        dialog.save()
        self.assertEqual(self.editor.project.metas[0].cells, ["bridge_3"])
        self.assertEqual([a.name for a in self.editor.project.assets], ["bridge_3"])

    def test_new_asset_is_selected_after_hidden_meta_parts(self):
        source = Source("tile.png", "tile", Image.new("RGBA", (8, 8), "red"))
        asset = Asset("part", 0, 0, 0, 0)
        self.editor.project = Project([source], [asset], metas=[Meta("wall", "tile", 1, 1, ["part"])])
        self.editor.refresh()
        self.assertEqual(self.editor.output.size(), 0)
        with patch("editor.simpledialog.askstring", return_value="new_tile"):
            self.editor.new_asset()
        dialog = next(w for w in self.editor.winfo_children() if isinstance(w, PixelEditor))
        dialog.save()
        self.assertEqual(self.editor.output.size(), 1)
        self.assertEqual(self.editor.asset_index(), 1)
        self.assertEqual(self.editor.selected_output_asset().name, "new_tile")
        self.assertTrue(self.editor.output.get(0).startswith("T001"))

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
        self.editor.show_meta_assets.set(True)
        self.editor.refresh()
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
        bitmap_bytes = sum(len(pack_image(restored.sources[a.source].cell(a.x, a.y),
                                          restored.palettes[a.palette])) for a in restored.assets)
        self.assertEqual(bitmap_bytes, 5 * 128)
        self.assertIn("p65_meta_ship:\n    .byte 2, 2", restored.export())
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

    def test_repeated_metatile_transforms_keep_only_used_generated_source(self):
        image = Image.new("RGBA", (16, 16))
        image.putpixel((5, 5), (255, 0, 0, 255))
        image.putpixel((11, 11), (255, 0, 0, 255))
        assets = [Asset(f"tile_{x}_{y}", 0, x, y, 0) for y in range(2) for x in range(2)]
        meta = Meta("wall", "tile", 2, 2, [asset.name for asset in assets])
        self.editor.project = Project([Source("tiles.png", "tile", image)], assets, metas=[meta])
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        transform = MetaTransform(dialog)
        transform.compact()
        transform.apply()
        transform = MetaTransform(dialog)
        transform.shift(1, 0)
        transform.shift(0, 1)
        transform.apply()
        self.assertEqual(dialog.transform_offset, (-4, -4))
        with patch("meta_editor.messagebox.askyesno", return_value=True):
            dialog.save()
        project = Project.loads(self.editor.project.dumps())
        self.assertEqual(len(project.sources), 2)
        self.assertEqual(len(project.assets), 1)
        self.assertEqual((project.metas[0].width, project.metas[0].height), (1, 1))
        rendered = project.render_meta(project.metas[0])
        self.assertEqual(rendered.getpixel((1, 1)), (255, 0, 0, 255))
        self.assertEqual(rendered.getpixel((7, 7)), (255, 0, 0, 255))
        self.assertIn("p65_tile_count = 1", project.export())

    def test_meta_pixel_editor_draws_across_cells_and_preserves_shared_assets(self):
        image = Image.new("RGBA", (48, 16))
        image.putpixel((0, 0), (255, 0, 0, 255))
        image.putpixel((16, 0), (0, 0, 255, 255))
        image.putpixel((32, 0), (255, 0, 0, 255))
        assets = [Asset("left", 0, 0, 0, 0), Asset("middle", 0, 1, 0, 0),
                  Asset("right", 0, 2, 0, 3)]
        meta = Meta("ship", "sprite", 3, 1, [a.name for a in assets])
        shared = Meta("shared", "sprite", 1, 1, ["middle"])
        self.editor.project = Project([Source("ship.png", "sprite", image)], assets,
                                      metas=[meta, shared])
        original = self.editor.project.dumps()
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        pixel = MetaPixelEditor(dialog)
        pixel.update_idletasks()
        event = lambda x, y: type("Event", (), {"x": x * pixel.scale + 1, "y": y * pixel.scale + 1})()
        pixel.select_color(2)
        pixel.start_stroke(event(14, 1), False)
        pixel.paint(event(17, 1))
        pixel.start_stroke(event(16, 0), True)
        pixel.undo()
        self.assertEqual(pixel.image.getpixel((16, 0)), (0, 0, 255, 255))
        pixel.apply()
        self.assertEqual(self.editor.project.dumps(), original)
        self.assertEqual(dialog.meta.cells[2], "right")
        self.assertNotEqual(dialog.meta.cells[:2], ["left", "middle"])
        with patch("meta_editor.messagebox.askyesno", return_value=True):
            dialog.save()
        restored = Project.loads(self.editor.project.dumps())
        self.assertNotIn("left", [a.name for a in restored.assets])
        self.assertIn("middle", [a.name for a in restored.assets])
        self.assertEqual(restored.metas[0].cells[2], "right")
        self.assertEqual(next(a.palette for a in restored.assets if a.name == "right"), 3)
        result = restored.render_meta(restored.metas[0])
        for x in range(14, 18):
            self.assertEqual(result.getpixel((x, 1)), (0, 255, 0, 255))
        self.assertEqual(restored.render_meta(restored.metas[1]).getpixel((0, 1))[3], 0)
        self.assertIn("p65_meta_ship:\n    .byte 3, 1", restored.export())

    def test_meta_pixel_editor_cancel_and_incompatible_palette(self):
        image = Image.new("RGBA", (16, 16))
        image.putpixel((0, 0), (255, 0, 0, 255))
        meta = Meta("ship", "sprite", 1, 1, ["red"])
        self.editor.project = Project([Source("ship.png", "sprite", image)],
                                      [Asset("red", 0, 0, 0, 0)], metas=[meta])
        self.editor.project.palettes = [[(0, 0, 0)] * 16 for _ in range(16)]
        self.editor.project.palettes[0][1] = (7, 0, 0)
        self.editor.project.palettes[1][1] = (0, 0, 7)
        original = self.editor.project.dumps()
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        pixel = MetaPixelEditor(dialog)
        pixel.update_idletasks()
        pixel.palette.set(1)
        pixel.update_palette()
        pixel.start_stroke(type("Event", (), {"x": 13, "y": 1})(), False)
        with patch("meta_pixel_editor.messagebox.showerror") as error:
            pixel.apply()
        error.assert_called_once()
        self.assertEqual(dialog.pending, [])
        pixel.close()
        dialog.destroy()
        self.assertEqual(self.editor.project.dumps(), original)

    def test_meta_pixel_editor_scroll_and_new_metatile(self):
        meta = Meta("wall", "tile", 128, 1, [None] * 128)
        self.editor.project = Project(metas=[meta])
        dialog = MetaEditor(self.editor, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), 0)
        pixel = MetaPixelEditor(dialog)
        pixel.update_idletasks()
        pixel.scroll_x("moveto", 1)
        pixel.zoom.set(16)
        pixel.change_zoom()
        x = int(pixel.canvas.canvasx(100) // pixel.scale)
        self.assertGreater(x, 100)
        event = type("Event", (), {"x": 100, "y": 1})()
        pixel.start_stroke(event, False)
        pixel.clear()
        pixel.undo()
        self.assertEqual(pixel.image.getpixel((x, 0)), (255, 0, 0, 255))
        pixel.start_stroke(event, True)
        self.assertEqual(pixel.image.getpixel((x, 0))[3], 0)
        pixel.undo()
        pixel.apply()
        self.assertEqual(len(dialog.pending), 1)
        dialog.save()
        restored = Project.loads(self.editor.project.dumps())
        self.assertEqual(restored.render_meta(restored.metas[0]).getpixel((x, 0)), (255, 0, 0, 255))
        self.assertIn("p65_tile_count = 1", restored.export())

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
        self.assertEqual(meta.cells, ["T1", "T1_1", "T1_2", "T1_3"])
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
        self.editor.show_meta_assets.set(True)
        self.editor.refresh()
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
        self.editor.show_meta_assets.set(True)
        self.editor.refresh()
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
        self.assertIn("p65_asset_S1_palette = 0", output)
        self.assertIn("p65_asset_S2_palette = 1", output)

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
