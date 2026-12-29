"""Desktop editor for PicoVGA tile and sprite assets."""

import argparse
import tkinter as tk
from dataclasses import replace
from pathlib import Path
from tkinter import filedialog, messagebox, simpledialog, ttk

from PIL import Image, ImageDraw, ImageTk

from assets import (Asset, Meta, MAX_ASSETS, MAX_IMAGE_BYTES, MAX_META_CELLS, MAX_META_SIZE, SIZES,
                    Project, Source, auto_palette, decode_image, meta_asset_names, name_new_meta_assets,
                    next_asset_name, pack_image, rectangle_assets, rgb333_hex)
from meta_editor import MetaEditor
from palette_picker import choose_rgb333
from pixel_editor import PixelEditor, key_to_alpha
from game_data import referenced_assets, referenced_metas, remap_refs
from project_io import load_project, save_project, atomic_write, export_bundle


class Editor(tk.Tk):
    def __init__(self, project_path=None):
        super().__init__()
        self.title("P65 Asset Editor")
        self.geometry("1250x800")
        self.minsize(900, 600)
        self.project = Project()
        self.path = None
        self.disk_digest = None
        self.cell = None
        self.selection = None
        self.drag_anchor = None
        self.cell_clipboard = None
        self.photo = None
        self.preview_photo = None
        self.meta_preview_photo = None
        self.preview_asset = None
        self.meta_preview_palette = None
        self.visible_assets = []
        self.kind = tk.StringVar(value="tile")
        self.key = tk.BooleanVar(value=False)
        self.palette = tk.IntVar(value=0)
        self.palette_scope = tk.StringVar(value="Celý obrázek")
        self.show_meta_assets = tk.BooleanVar(value=False)
        self.query = tk.StringVar()
        self.zoom = tk.IntVar(value=2)
        self.status = tk.StringVar(value="Načtěte PNG/BMP do knihovny.")
        self.build_ui()
        self.saved_state = self.project.dumps()
        self.protocol("WM_DELETE_WINDOW", self.close)
        self.bind("<Control-s>", lambda _: self.save_project())
        self.bind("<Control-Shift-S>", lambda _: self.save_project(save_as=True))
        self.bind("<Control-o>", lambda _: self.open_project())
        if project_path:
            self.open_project(project_path)

    def build_ui(self):
        bar = ttk.Frame(self, padding=8)
        bar.pack(fill="x")
        for label, command in (("Nový", self.new_project), ("Otevřít projekt", self.open_project),
                               ("Uložit (Ctrl+S)", self.save_project), ("Uložit jako…", lambda: self.save_project(save_as=True)),
                               ("Export assets.inc65", self.export), ("Export balíčku…", self.export_all), ("Herní data…", self.game_editor)):
            ttk.Button(bar, text=label, command=command).pack(side="left", padx=(0, 6))
        panes = ttk.Panedwindow(self, orient="horizontal")
        panes.pack(fill="both", expand=True, padx=8)
        left, middle, right = (ttk.Frame(panes, padding=6) for _ in range(3))
        panes.add(left, weight=1)
        panes.add(middle, weight=3)
        panes.add(right, weight=2)

        ttk.Label(left, text="KNIHOVNA OBRÁZKŮ").pack(anchor="w")
        source_list = ttk.Frame(left)
        source_list.pack(fill="both", expand=True, pady=5)
        self.sources = tk.Listbox(source_list, exportselection=False, height=10)
        scrollbar = ttk.Scrollbar(source_list, command=self.sources.yview)
        self.sources.configure(yscrollcommand=scrollbar.set)
        scrollbar.pack(side="right", fill="y")
        self.sources.pack(side="left", fill="both", expand=True)
        self.sources.bind("<<ListboxSelect>>", lambda _: self.select_source())
        ttk.Radiobutton(left, text="Dlaždice 8×8", variable=self.kind, value="tile").pack(anchor="w")
        ttk.Radiobutton(left, text="Sprity 16×16", variable=self.kind, value="sprite").pack(anchor="w")
        ttk.Checkbutton(left, text="Průhledná barva levého horního bodu",
                        variable=self.key).pack(anchor="w")
        ttk.Button(left, text="Přidat PNG / BMP…", command=self.import_image).pack(fill="x", pady=4)
        ttk.Button(left, text="Odstranit zdroj", command=self.remove_source).pack(fill="x")

        ttk.Label(middle, text="VÝBĚR  ·  klikněte nebo tažením označte obdélník").pack(anchor="w")
        zoom_row = ttk.Frame(middle)
        zoom_row.pack(fill="x")
        ttk.Label(zoom_row, text="Zvětšení ×").pack(side="left")
        zoom_picker = ttk.Combobox(zoom_row, textvariable=self.zoom, values=(1, 2, 3, 4),
                                   state="readonly", width=4)
        zoom_picker.pack(side="left")
        zoom_picker.bind("<<ComboboxSelected>>", lambda _: self.show_source())
        container = ttk.Frame(middle)
        container.pack(fill="both", expand=True, pady=5)
        self.canvas = tk.Canvas(container, background="#242a32", highlightthickness=0)
        sx = ttk.Scrollbar(container, orient="horizontal", command=self.canvas.xview)
        sy = ttk.Scrollbar(container, orient="vertical", command=self.canvas.yview)
        self.canvas.configure(xscrollcommand=sx.set, yscrollcommand=sy.set)
        self.canvas.grid(row=0, column=0, sticky="nsew")
        sy.grid(row=0, column=1, sticky="ns")
        sx.grid(row=1, column=0, sticky="ew")
        container.rowconfigure(0, weight=1)
        container.columnconfigure(0, weight=1)
        self.canvas.bind("<Button-1>", self.select_cell)
        self.canvas.bind("<B1-Motion>", self.drag_selection)
        self.canvas.bind("<ButtonRelease-1>", self.finish_selection)
        self.canvas.bind("<Control-c>", lambda _: self.picker_shortcut(self.copy_cells))
        self.canvas.bind("<Control-v>", lambda _: self.picker_shortcut(self.paste_cells))
        self.canvas.bind("<Delete>", lambda _: self.picker_shortcut(self.clear_cells))
        actions = ttk.Frame(middle)
        actions.pack(fill="x")
        ttk.Button(actions, text="Přidat výběr →", command=self.add_cell).pack(side="left")
        ttk.Button(actions, text="Přidat všechny buňky →", command=self.add_all).pack(side="left", padx=5)
        clipboard_actions = ttk.Frame(middle)
        clipboard_actions.pack(fill="x", pady=(4, 0))
        for text, command in (("Kopírovat", self.copy_cells), ("Vložit", self.paste_cells),
                              ("Vymazat buňky", self.clear_cells)):
            ttk.Button(clipboard_actions, text=text, command=command).pack(side="left", padx=(0, 4))
        self.cell_info = ttk.Label(middle, text="Není vybrána buňka.")
        self.cell_info.pack(anchor="w", pady=4)

        ttk.Label(right, text="VÝSTUPNÍ ASSETY  ·  pořadí dlaždic určuje jejich ID").pack(anchor="w")
        ttk.Checkbutton(right, text="Zobrazit části metaobjektů", variable=self.show_meta_assets,
                        command=self.refresh).pack(anchor="w")
        search = ttk.Frame(right)
        search.pack(fill="x")
        ttk.Label(search, text="Hledat").pack(side="left")
        ttk.Entry(search, textvariable=self.query).pack(side="left", fill="x", expand=True, padx=4)
        ttk.Button(search, text="×", width=2, command=lambda: self.query.set("")).pack(side="left")
        output_list = ttk.Frame(right)
        output_list.pack(fill="both", expand=True, pady=5)
        self.output = tk.Listbox(output_list, exportselection=False, height=12)
        scrollbar = ttk.Scrollbar(output_list, command=self.output.yview)
        self.output.configure(yscrollcommand=scrollbar.set)
        scrollbar.pack(side="right", fill="y")
        self.output.pack(side="left", fill="both", expand=True)
        self.query.trace_add("write", lambda *_: self.refresh())
        self.output.bind("<<ListboxSelect>>", lambda _: self.show_asset())
        self.output.bind("<Double-Button-1>", lambda _: self.edit_asset())
        row = ttk.Frame(right)
        row.pack(fill="x")
        for text, command in (("↑", lambda: self.move_asset(-1)), ("↓", lambda: self.move_asset(1)),
                              ("Přejmenovat", self.rename_asset), ("Odebrat", self.remove_asset)):
            ttk.Button(row, text=text, command=command).pack(side="left", padx=(0, 3))
        row = ttk.Frame(right)
        row.pack(fill="x", pady=(4, 0))
        ttk.Button(row, text="Nový asset…", command=self.new_asset).pack(side="left")
        ttk.Button(row, text="Upravit pixely…", command=self.edit_asset).pack(side="left", padx=4)

        ttk.Label(right, text="METAOBJEKTY  ·  metasprity a metatily").pack(anchor="w", pady=(8, 0))
        meta_panel = ttk.Frame(right)
        meta_panel.pack(fill="x", pady=3)
        meta_controls = ttk.Frame(meta_panel)
        meta_controls.pack(side="left", fill="both", expand=True)
        self.metas = tk.Listbox(meta_controls, exportselection=False, height=4)
        self.metas.pack(fill="both", expand=True)
        self.metas.bind("<<ListboxSelect>>", lambda _: self.select_meta())
        self.metas.bind("<Double-Button-1>", lambda _: self.edit_meta())
        meta_row = ttk.Frame(meta_controls)
        meta_row.pack(fill="x", pady=(4, 0))
        for text, command in (("Nový", self.add_meta), ("Upravit", self.edit_meta), ("Odebrat", self.remove_meta)):
            ttk.Button(meta_row, text=text, width=7, command=command).pack(side="left", padx=(0, 3))
        meta_actions = ttk.Frame(meta_controls)
        meta_actions.pack(fill="x", pady=(4, 0))
        ttk.Button(meta_actions, text="Přejmenovat", command=self.rename_meta).pack(side="left")
        ttk.Button(meta_actions, text="Přiřadit paletu všem", command=self.assign_meta_palette).pack(side="left", padx=4)
        ttk.Button(meta_controls, text="Přejmenovat části podle metaobjektu",
                   command=self.rename_meta_parts).pack(anchor="w", pady=(4, 0))
        meta_visual = ttk.Frame(meta_panel)
        meta_visual.pack(side="left", padx=(8, 0))
        self.meta_preview_info = ttk.Label(meta_visual, text="Náhled metaobjektu")
        self.meta_preview_info.pack()
        self.meta_preview = ttk.Label(meta_visual, text="Vyberte\nmetaobjekt", anchor="center")
        self.meta_preview.pack()

        palette_bar = ttk.Frame(right)
        palette_bar.pack(fill="x", pady=(12, 4))
        ttk.Label(palette_bar, text="PALETA").pack(side="left")
        palette_selector = ttk.Combobox(palette_bar, values=list(range(16)), width=4,
                                         textvariable=self.palette, state="readonly")
        palette_selector.pack(side="left", padx=6)
        palette_selector.bind("<<ComboboxSelected>>", lambda _: self.preview_palette())
        ttk.Button(palette_bar, text="Přiřadit assetu", command=self.assign_palette).pack(side="left")
        self.colors = ttk.Frame(right)
        self.colors.pack(anchor="w")
        self.color_buttons = []
        for i in range(16):
            button = tk.Button(self.colors, width=3, height=1, command=lambda n=i: self.edit_color(n))
            button.grid(row=i // 8, column=i % 8, padx=2, pady=2)
            self.color_buttons.append(button)
        ttk.Label(right, text="Index 0 je průhledný; ostatní barvy jsou RGB333.").pack(anchor="w")
        palette_source = ttk.Frame(right)
        palette_source.pack(anchor="w", pady=4)
        ttk.Combobox(palette_source, textvariable=self.palette_scope, state="readonly", width=18,
                     values=("Celý obrázek", "Výběr obrázku")).pack(side="left")
        ttk.Button(palette_source, text="Vytvořit paletu", command=self.generate_palette).pack(side="left", padx=4)
        self.preview_info = ttk.Label(right, text="Náhled převodu")
        self.preview_info.pack(anchor="w")
        self.preview = ttk.Label(right, text="")
        self.preview.pack(anchor="w", pady=4)
        ttk.Label(self, textvariable=self.status, relief="sunken", anchor="w", padding=4).pack(fill="x", pady=(5, 0))
        self.update_palette()

    def source_index(self):
        selection = self.sources.curselection()
        return selection[0] if selection else None

    def selected_output_asset(self):
        selection = self.output.curselection()
        return self.visible_assets[selection[0]] if selection and selection[0] < len(self.visible_assets) else None

    def asset_index(self):
        selected = self.selected_output_asset()
        return next((i for i, asset in enumerate(self.project.assets) if asset is selected), None)

    def select_output_asset(self, asset):
        self.output.selection_clear(0, "end")
        row = next((i for i, item in enumerate(self.visible_assets) if item is asset), None)
        if row is not None:
            self.output.selection_set(row)
            self.output.see(row)

    def refresh(self):
        source_index, selected_asset = self.source_index(), self.selected_output_asset()
        self.sources.delete(0, "end")
        for source in self.project.sources:
            self.sources.insert("end", f"{source.name}  [{source.size}×{source.size}]")
        self.output.delete(0, "end")
        self.visible_assets = []
        meta_names = {name for meta in self.project.metas for name in meta.cells if name is not None}
        tile_id = 0
        for asset in self.project.assets:
            source = self.project.sources[asset.source]
            prefix = f"T{tile_id:03}" if source.kind == "tile" else "SPR"
            tile_id += source.kind == "tile"
            query = self.query.get().strip().casefold()
            if ((query and query in f"{prefix} {asset.name} P{asset.palette}".casefold())
                    or (not query and (self.show_meta_assets.get() or asset.name not in meta_names))):
                self.visible_assets.append(asset)
                self.output.insert("end", f"{prefix}  {asset.name}  ·  P{asset.palette}"
                                   + ("  ·  META" if asset.name in meta_names else ""))
        meta_index = self.metas.curselection()
        self.metas.delete(0, "end")
        for meta in self.project.metas:
            self.metas.insert("end", f"{'MT' if meta.kind == 'tile' else 'MS'}  {meta.name}  ·  {meta.width}×{meta.height}")
        if meta_index and meta_index[0] < len(self.project.metas):
            self.metas.selection_set(meta_index[0])
        if source_index is not None and source_index < len(self.project.sources):
            self.sources.selection_set(source_index)
        if selected_asset is not None:
            self.select_output_asset(selected_asset)
        if self.preview_asset is not None and not any(
                asset is self.preview_asset for asset in self.visible_assets):
            self.preview_asset = None
        self.show_source()
        self.show_asset_preview()
        self.show_meta()

    def import_image(self):
        paths = filedialog.askopenfilenames(filetypes=[("Obrázky", "*.png *.bmp")])
        for name in paths:
            try:
                path = Path(name)
                if path.stat().st_size > MAX_IMAGE_BYTES:
                    raise ValueError("Obrázek je příliš velký (maximum 16 MB).")
                source = Source(path.name, self.kind.get(), decode_image(path.read_bytes()), self.key.get())
                candidate = replace(self.project, sources=self.project.sources + [source])
                candidate.validate()
                self.project = candidate
            except (OSError, ValueError) as exc:
                messagebox.showerror("Import", f"{name}\n{exc}", parent=self)
                continue
        self.refresh()
        if paths and self.project.sources:
            self.sources.selection_clear(0, "end")
            self.sources.selection_set(len(self.project.sources) - 1)
            self.select_source()

    def remove_source(self):
        index = self.source_index()
        if index is None:
            return
        if any(a.source == index for a in self.project.assets):
            messagebox.showerror("Knihovna", "Zdroj používají výstupní assety. Nejprve je odeberte.", parent=self)
            return
        del self.project.sources[index]
        for asset in self.project.assets:
            if asset.source > index:
                asset.source -= 1
        self.cell = None
        self.selection = None
        self.drag_anchor = None
        self.refresh()

    def select_source(self):
        self.preview_asset = None
        self.show_source()
        self.preview_info.config(text=f"Náhled zdroje · P{self.palette.get()}")

    def show_source(self):
        self.canvas.delete("all")
        index = self.source_index()
        if index is None:
            self.cell = None
            self.selection = None
            self.cell_info.config(text="Není vybrána buňka.")
            if self.preview_asset is None:
                self.preview_photo = None
                self.preview.config(image="", text="")
            return
        source = self.project.sources[index]
        self.photo = ImageTk.PhotoImage(source.image.resize(
            (source.image.width * self.zoom.get(), source.image.height * self.zoom.get()), Image.Resampling.NEAREST))
        self.canvas.create_image(0, 0, image=self.photo, anchor="nw")
        self.canvas.config(scrollregion=(0, 0, source.image.width * self.zoom.get(), source.image.height * self.zoom.get()))
        if self.selection and self.selection[0] == index:
            self.show_selection()
        else:
            self.cell_info.config(text="Klikněte na buňku nebo označte obdélník.")
            if self.preview_asset is None:
                self.preview_photo = None
                self.preview.config(image="", text="")

    def show_selection(self):
        index, x0, y0, x1, y1 = self.selection
        source = self.project.sources[index]
        size = source.size * self.zoom.get()
        self.canvas.delete("selection")
        self.canvas.create_rectangle(x0 * size, y0 * size, (x1 + 1) * size,
                                     (y1 + 1) * size, outline="#ffcc33", width=2,
                                     tags="selection")
        width, height = x1 - x0 + 1, y1 - y0 + 1
        self.cell_info.config(text=f"Výběr: {x0}, {y0}  ·  {width}×{height}  ·  {source.name}")
        self.preview_info.config(text=f"Náhled zdroje · P{self.palette.get()}")
        self.show_preview(source.cell(x0, y0), source.key, self.palette.get())

    def select_cell(self, event):
        self.drag_anchor = None
        index = self.source_index()
        if index is None:
            return
        source = self.project.sources[index]
        x = int(self.canvas.canvasx(event.x)) // (source.size * self.zoom.get())
        y = int(self.canvas.canvasy(event.y)) // (source.size * self.zoom.get())
        if 0 <= x < source.image.width // source.size and 0 <= y < source.image.height // source.size:
            self.canvas.focus_set()
            self.preview_asset = None
            self.drag_anchor = (index, x, y)
            self.cell = (index, x, y)
            self.selection = (index, x, y, x, y)
            self.show_selection()

    def drag_selection(self, event):
        if self.drag_anchor is None or self.source_index() != self.drag_anchor[0]:
            return
        index, ax, ay = self.drag_anchor
        source = self.project.sources[index]
        x = max(0, min(source.image.width // source.size - 1,
                       int(self.canvas.canvasx(event.x)) // (source.size * self.zoom.get())))
        y = max(0, min(source.image.height // source.size - 1,
                       int(self.canvas.canvasy(event.y)) // (source.size * self.zoom.get())))
        x0, x1 = sorted((ax, x))
        y0, y1 = sorted((ay, y))
        self.cell = (index, x0, y0)
        self.selection = (index, x0, y0, x1, y1)
        self.show_selection()

    def finish_selection(self, event):
        self.drag_selection(event)
        self.drag_anchor = None

    def picker_shortcut(self, command):
        command()
        return "break"

    def selected_rectangle(self):
        if not self.selection or self.selection[0] != self.source_index():
            messagebox.showinfo("Výběr", "Nejprve označte buňku nebo obdélník zdrojového obrázku.", parent=self)
            return None
        index, x0, y0, x1, y1 = self.selection
        source = self.project.sources[index]
        size = source.size
        return source, (x0 * size, y0 * size, (x1 + 1) * size, (y1 + 1) * size)

    def copy_cells(self):
        selected = self.selected_rectangle()
        if selected is None:
            return
        source, box = selected
        image = key_to_alpha(source.image.crop(box), source.key)
        self.cell_clipboard = (source.kind, image)
        self.status.set(f"Zkopírováno buněk: {image.width // source.size}×{image.height // source.size}.")

    def paste_cells(self):
        selected = self.selected_rectangle()
        if selected is None:
            return
        if self.cell_clipboard is None:
            messagebox.showinfo("Vložení", "Nejprve zkopírujte buňky ve výběru obrázku.", parent=self)
            return
        source, box = selected
        kind, clipboard = self.cell_clipboard
        if source.kind != kind:
            messagebox.showerror("Vložení", "Kopírované buňky a cílový zdroj musí mít stejný typ.", parent=self)
            return
        x, y = box[:2]
        if x + clipboard.width > source.image.width or y + clipboard.height > source.image.height:
            messagebox.showerror("Vložení", "Kopírovaná oblast se do cílového obrázku nevejde.", parent=self)
            return
        width, height = clipboard.width // source.size, clipboard.height // source.size
        if not messagebox.askyesno("Vložení", f"Přepsat {width}×{height} buněk od začátku výběru?\n"
                                   "Změní se i sdílené assety a metaobjekty.", parent=self):
            return
        image = key_to_alpha(source.image, source.key)
        image.paste(clipboard, (x, y))
        source.image, source.transparent_key = image, False
        self.refresh()
        self.status.set(f"Vloženo buněk: {width}×{height}.")

    def clear_cells(self):
        selected = self.selected_rectangle()
        if selected is None:
            return
        source, box = selected
        if not messagebox.askyesno("Vymazání", "Vymazat vybrané buňky zdroje?\n"
                                   "Sdílené assety zůstanou v seznamu, ale budou průhledné.", parent=self):
            return
        image = key_to_alpha(source.image, source.key)
        image.paste((0, 0, 0, 0), box)
        source.image, source.transparent_key = image, False
        self.refresh()
        self.status.set("Vybrané buňky byly vymazány.")

    def add_cells(self, cells, *, ask_name=False):
        index = self.source_index()
        if index is None:
            return
        source = self.project.sources[index]
        used = {a.name.lower() for a in self.project.assets}
        additions = []
        for x, y in cells:
            name = next_asset_name(source.kind, used)
            if ask_name:
                name = simpledialog.askstring("Nový asset", "ca65 identifikátor:",
                                              initialvalue=name, parent=self)
                if name is None:
                    return
            additions.append(Asset(name, index, x, y, self.palette.get()))
        if len(additions) + len(self.project.assets) > MAX_ASSETS:
            messagebox.showerror("Assety", "Příliš mnoho assetů v projektu.", parent=self)
            return
        candidate = replace(self.project, assets=self.project.assets + additions)
        try:
            candidate.validate()
        except ValueError as exc:
            messagebox.showerror("Assety", str(exc), parent=self)
            return
        self.project = candidate
        self.refresh()
        self.status.set(f"Přidáno assetů: {len(additions)}.")

    def add_cell(self):
        if not self.selection or self.selection[0] != self.source_index():
            messagebox.showinfo("Assety", "Nejprve vyberte buňku obrázku.", parent=self)
            return
        index, x0, y0, x1, y1 = self.selection
        width, height = x1 - x0 + 1, y1 - y0 + 1
        if width == height == 1:
            self.add_cells([(x0, y0)], ask_name=True)
            return
        if width > MAX_META_SIZE or height > MAX_META_SIZE or width * height > MAX_META_CELLS:
            messagebox.showerror("Metaobjekt", f"Metaobjekt může mít nejvýše {MAX_META_CELLS} buněk a rozměr nejvýše {MAX_META_SIZE}.", parent=self)
            return
        source = self.project.sources[index]
        name = simpledialog.askstring("Nový metaobjekt", "ca65 identifikátor:",
                                      initialvalue=next_asset_name(
                                          source.kind, {meta.name.lower() for meta in self.project.metas}),
                                      parent=self)
        if name is None:
            return
        additions, cells = rectangle_assets(self.project.sources, self.project.assets, index,
                                             x0, y0, width, height, self.palette.get())
        cells = name_new_meta_assets(name, source.kind, additions, cells,
                                     self.project.assets, self.project.sources)
        meta = Meta(name, source.kind, width, height, cells)
        candidate = replace(self.project, assets=self.project.assets + additions, metas=self.project.metas + [meta])
        try:
            candidate.validate()
        except ValueError as exc:
            messagebox.showerror("Metaobjekt", str(exc), parent=self)
            return
        self.project = candidate
        self.refresh()
        self.metas.selection_clear(0, "end")
        self.metas.selection_set(len(self.project.metas) - 1)
        self.metas.see(len(self.project.metas) - 1)
        self.select_meta()
        self.status.set(f"Vytvořen metaobjekt {name} ({width}×{height}).")

    def add_all(self):
        index = self.source_index()
        if index is not None:
            source = self.project.sources[index]
            self.add_cells([(x, y) for y in range(source.image.height // source.size)
                            for x in range(source.image.width // source.size)])

    def remove_asset(self):
        index = self.asset_index()
        if index is not None:
            name = self.project.assets[index].name
            if name in referenced_assets(self.project):
                messagebox.showerror("Assety", "Asset používá mapa, animace nebo maska.", parent=self)
                return
            if any(name in meta.cells for meta in self.project.metas):
                messagebox.showerror("Assety", "Asset používá metaobjekt. Nejprve jej z něj odeberte.", parent=self)
                return
            if self.preview_asset is self.project.assets[index]:
                self.preview_asset = None
            del self.project.assets[index]
            self.refresh()

    def new_asset(self):
        kind = self.kind.get()
        name = simpledialog.askstring("Nový asset", "ca65 identifikátor:",
                                      initialvalue=next_asset_name(
                                          kind, {asset.name.lower() for asset in self.project.assets}),
                                      parent=self)
        if name is None:
            return
        size = SIZES[kind]
        source = Source(f"{name}.png", kind, Image.new("RGBA", (size, size)))
        asset = Asset(name, len(self.project.sources), 0, 0, self.palette.get())
        candidate = replace(self.project, sources=self.project.sources + [source], assets=self.project.assets + [asset])
        try:
            candidate.validate()
        except ValueError as exc:
            messagebox.showerror("Asset", str(exc), parent=self)
            return
        PixelEditor(self, source, asset, new=True)

    def edit_asset(self):
        index = self.asset_index()
        if index is None:
            messagebox.showinfo("Asset", "Nejprve vyberte výstupní asset.", parent=self)
            return
        asset = self.project.assets[index]
        PixelEditor(self, self.project.sources[asset.source], asset)

    def move_asset(self, delta):
        index = self.asset_index()
        selection = self.output.curselection()
        if index is None or not selection or not 0 <= selection[0] + delta < len(self.visible_assets):
            return
        assets = self.project.assets
        target = self.visible_assets[selection[0] + delta]
        target_index = next(i for i, asset in enumerate(assets) if asset is target)
        selected = assets[index]
        assets[index], assets[target_index] = assets[target_index], assets[index]
        self.refresh()
        self.select_output_asset(selected)

    def rename_asset(self):
        index = self.asset_index()
        if index is None:
            return
        asset = self.project.assets[index]
        name = simpledialog.askstring("Název", "ca65 identifikátor:", initialvalue=asset.name, parent=self)
        if name is None:
            return
        old = asset.name
        asset.name = name
        affected = [(meta, i) for meta in self.project.metas
                    for i, cell in enumerate(meta.cells) if cell == old]
        for meta, i in affected:
            meta.cells[i] = name
        candidate = remap_refs(self.project, {old:name})
        try:
            candidate.validate()
            self.project = candidate
        except ValueError as exc:
            asset.name = old
            for meta, i in affected:
                meta.cells[i] = old
            messagebox.showerror("Název", str(exc), parent=self)
        self.refresh()

    def add_meta(self):
        source_index = self.source_index()
        if source_index is None:
            messagebox.showinfo("Metaobjekt", "Nejprve vyberte zdroj obrázku pro určení typu.", parent=self)
            return
        kind = self.project.sources[source_index].kind
        name = simpledialog.askstring("Metaobjekt", "Název metaobjektu:",
                                      initialvalue=next_asset_name(
                                          kind, {meta.name.lower() for meta in self.project.metas}),
                                      parent=self)
        if name is None:
            return
        width = simpledialog.askinteger("Metaobjekt", f"Šířka v buňkách (1–{MAX_META_SIZE}):",
                                        minvalue=1, maxvalue=MAX_META_SIZE, parent=self)
        if width is None:
            return
        height = simpledialog.askinteger("Metaobjekt", f"Výška v buňkách (1–{MAX_META_SIZE}):",
                                         minvalue=1, maxvalue=MAX_META_SIZE, parent=self)
        if height is None:
            return
        if width * height > MAX_META_CELLS:
            messagebox.showerror("Metaobjekt", f"Metaobjekt může mít nejvýše {MAX_META_CELLS} buněk.", parent=self)
            return
        MetaEditor(self, Meta(name, kind, width, height,
                              [None] * (width * height)))

    def edit_meta(self):
        selected = self.metas.curselection()
        if selected:
            index = selected[0]
            meta = self.project.metas[index]
            MetaEditor(self, Meta(meta.name, meta.kind, meta.width, meta.height, list(meta.cells)), index)

    def rename_meta(self):
        selected = self.metas.curselection()
        if not selected:
            messagebox.showinfo("Metaobjekt", "Nejprve vyberte metaobjekt.", parent=self)
            return
        meta = self.project.metas[selected[0]]
        name = simpledialog.askstring("Přejmenovat metaobjekt", "ca65 identifikátor:",
                                      initialvalue=meta.name, parent=self)
        if name is None or name == meta.name:
            return
        old = meta.name
        meta.name = name
        candidate = remap_refs(self.project, {old:name}, meta=True)
        try:
            candidate.validate()
            self.project = candidate
        except ValueError as exc:
            meta.name = old
            messagebox.showerror("Název metaobjektu", str(exc), parent=self)
            return
        self.refresh()
        self.status.set(f"Metaobjekt {old} přejmenován na {name}.")

    def rename_meta_parts(self):
        selected = self.metas.curselection()
        if not selected:
            messagebox.showinfo("Metaobjekt", "Nejprve vyberte metaobjekt.", parent=self)
            return
        index = selected[0]
        meta = self.project.metas[index]
        shared = {name for i, other in enumerate(self.project.metas) if i != index
                  for name in other.cells if name is not None}
        eligible = list(dict.fromkeys(name for name in meta.cells if name is not None and name not in shared))
        keep = [asset for asset in self.project.assets if asset.name not in eligible]
        names = meta_asset_names(meta.name, meta.kind,
                                 ((asset, self.project.sources[asset.source].kind) for asset in keep),
                                 len(eligible))
        mapping = {old: new for old, new in zip(eligible, names) if old != new}
        skipped = len({name for name in meta.cells if name is not None and name in shared})
        if not mapping:
            messagebox.showinfo("Části metaobjektu",
                                f"Žádné části není třeba přejmenovat. Sdílených částí ponecháno: {skipped}.",
                                parent=self)
            return
        assets = [replace(asset, name=mapping.get(asset.name, asset.name)) for asset in self.project.assets]
        metas = [replace(item, cells=[mapping.get(name, name) for name in item.cells])
                 for item in self.project.metas]
        candidate = remap_refs(replace(self.project, assets=assets, metas=metas), mapping)
        try:
            candidate.validate()
        except ValueError as exc:
            messagebox.showerror("Části metaobjektu", str(exc), parent=self)
            return
        if not messagebox.askyesno(
                "Přejmenovat části",
                f"Přejmenovat {len(mapping)} částí? Sdílených částí ponecháno: {skipped}.\n\n"
                "Změní se symboly v exportu; externí programy používající původní názvy "
                "bude nutné upravit.", parent=self):
            return
        for asset in self.project.assets:
            asset.name = mapping.get(asset.name, asset.name)
        for item in self.project.metas:
            item.cells = [mapping.get(name, name) for name in item.cells]
        self.project = remap_refs(self.project, mapping)
        self.refresh()
        self.status.set(f"Přejmenováno částí: {len(mapping)}; sdílených ponecháno: {skipped}.")

    def remove_meta(self):
        selected = self.metas.curselection()
        if selected:
            if self.project.metas[selected[0]].name in referenced_metas(self.project):
                messagebox.showerror("Metaobjekt", "Metaobjekt používá animace.", parent=self)
                return
            del self.project.metas[selected[0]]
            self.metas.selection_clear(0, "end")
            self.meta_preview_palette = None
            self.refresh()

    def select_meta(self):
        self.meta_preview_palette = None
        self.show_meta()

    def show_meta(self):
        selected = self.metas.curselection()
        if not selected:
            self.meta_preview_photo = None
            self.meta_preview_info.config(text="Náhled metaobjektu")
            self.meta_preview.config(image="", text="Náhled\nmetaobjektu")
            return
        meta = self.project.metas[selected[0]]
        image = self.project.render_meta(meta, self.meta_preview_palette)
        label = ("Přiřazené palety" if self.meta_preview_palette is None
                 else f"Náhled P{self.meta_preview_palette} (nepřiřazeno)")
        self.meta_preview_info.config(text=label)
        scale = min(128 / image.width, 128 / image.height)
        size = (max(1, round(image.width * scale)), max(1, round(image.height * scale)))
        image = image.resize(size, Image.Resampling.NEAREST)
        preview = Image.new("RGB", (128, 128), "#d4d4d4")
        draw = ImageDraw.Draw(preview)
        for y in range(0, 128, 8):
            for x in range(0, 128, 8):
                if (x // 8 + y // 8) % 2:
                    draw.rectangle((x, y, x + 7, y + 7), fill="#a8a8a8")
        preview.paste(image, ((128 - size[0]) // 2, (128 - size[1]) // 2), image)
        self.meta_preview_photo = ImageTk.PhotoImage(preview)
        self.meta_preview.config(image=self.meta_preview_photo, text="")

    def show_asset(self):
        index = self.asset_index()
        if index is not None:
            asset = self.project.assets[index]
            self.preview_asset = asset
            self.meta_preview_palette = None
            self.palette.set(asset.palette)
            self.update_palette()

    def assign_palette(self):
        index = self.asset_index()
        if index is not None:
            self.project.assets[index].palette = self.palette.get()
            self.refresh()
            self.show_asset()

    def assign_meta_palette(self):
        selected = self.metas.curselection()
        if not selected:
            messagebox.showinfo("Paleta", "Nejprve vyberte metaobjekt.", parent=self)
            return
        index = selected[0]
        names = {name for name in self.project.metas[index].cells if name is not None}
        if not names:
            messagebox.showinfo("Paleta", "Metaobjekt neobsahuje žádné assety.", parent=self)
            return
        shared = any(names.intersection(meta.cells) for i, meta in enumerate(self.project.metas) if i != index)
        if shared and not messagebox.askyesno(
                "Sdílené assety", "Některé assety používají i jiné metaobjekty. Změnit paletu i v nich?", parent=self):
            return
        for asset in self.project.assets:
            if asset.name in names:
                asset.palette = self.palette.get()
        self.meta_preview_palette = None
        self.refresh()
        self.update_palette()
        self.status.set(f"Paleta {self.palette.get()} přiřazena assetům metaobjektu.")

    def preview_palette(self):
        self.meta_preview_palette = self.palette.get() if self.metas.curselection() else None
        self.update_palette()

    def update_palette(self):
        palette = self.project.palettes[self.palette.get()]
        for index, (r, g, b) in enumerate(palette):
            color = rgb333_hex((r, g, b))
            self.color_buttons[index].config(bg=color, activebackground=color,
                                             fg="white" if r + g + b < 10 else "black",
                                             text=f"{index:X}")
        self.show_source()
        self.show_asset_preview()
        self.show_meta()

    def show_asset_preview(self):
        if self.preview_asset is not None and any(asset is self.preview_asset for asset in self.project.assets):
            source = self.project.sources[self.preview_asset.source]
            self.show_preview(source.cell(self.preview_asset.x, self.preview_asset.y), source.key, self.palette.get())
            self.preview_info.config(text=f"Asset: {self.preview_asset.name} · náhled P{self.palette.get()}")
        else:
            self.preview_info.config(text=f"Náhled zdroje · P{self.palette.get()}")

    def edit_color(self, index):
        palette = self.project.palettes[self.palette.get()]
        selected = choose_rgb333(self, palette[index])
        if selected is not None:
            palette[index] = selected
            self.preview_palette()

    def generate_palette(self):
        scope = self.palette_scope.get()
        if scope == "Výběr obrázku":
            index = self.source_index()
            if not self.selection or self.selection[0] != index:
                messagebox.showinfo("Paleta", "Nejprve označte oblast zdrojového obrázku.", parent=self)
                return
            _, x0, y0, x1, y1 = self.selection
            source = self.project.sources[index]
            size = source.size
            image = source.image.crop((x0 * size, y0 * size, (x1 + 1) * size, (y1 + 1) * size))
        elif scope == "Celý obrázek":
            index = self.source_index()
            if index is None:
                messagebox.showinfo("Paleta", "Nejprve vyberte zdrojový obrázek.", parent=self)
                return
            source = self.project.sources[index]
            image = source.image
        else:
            messagebox.showerror("Paleta", "Neplatný zdroj barev palety.", parent=self)
            return
        try:
            palette = auto_palette(image, source.key)
        except ValueError as exc:
            messagebox.showerror("Paleta", str(exc), parent=self)
            return
        uses = sum(asset.palette == self.palette.get() for asset in self.project.assets)
        warning = f"\nPaletu používá {uses} assetů; změna ovlivní jejich náhled i export." if uses else ""
        if messagebox.askyesno("Paleta", f"Přepsat paletu {self.palette.get()}? Zdroj: {scope}.{warning}", parent=self):
            self.project.palettes[self.palette.get()] = palette
            self.preview_palette()

    def show_preview(self, image, key, palette_id):
        palette = self.project.palettes[palette_id]
        packed = pack_image(image, palette, key)
        colors = []
        for byte in packed:
            for index in (byte >> 4, byte & 15):
                colors.append(tuple(v * 255 // 7 for v in palette[index]) if index else (70, 70, 70))
        preview = Image.new("RGB", image.size)
        preview.putdata(colors)
        self.preview_photo = ImageTk.PhotoImage(preview.resize((128, 128), Image.Resampling.NEAREST))
        self.preview.config(image=self.preview_photo, text="")

    def new_project(self):
        if self.confirm_discard():
            self.project, self.path, self.cell = Project(), None, None
            self.disk_digest = None
            self.title("P65 Asset Editor")
            self.selection = None
            self.drag_anchor = None
            self.preview_asset = None
            self.meta_preview_palette = None
            self.refresh()
            self.update_palette()
            self.saved_state = self.project.dumps()

    def confirm_discard(self):
        return (self.project.dumps() == self.saved_state
                or messagebox.askyesno("Neuložené změny", "Zahodit aktuální neuložené změny?", parent=self))

    def close(self):
        if self.confirm_discard():
            self.destroy()

    def open_project(self, name=None):
        name = name or filedialog.askopenfilename(filetypes=[("P65 projekt", "*.p65assets.json"), ("JSON", "*.json")])
        if not name or not self.confirm_discard():
            return
        try:
            path = Path(name)
            project, digest = load_project(path)
        except (OSError, UnicodeError, ValueError) as exc:
            messagebox.showerror("Otevření projektu", str(exc), parent=self)
            return
        self.project, self.path, self.cell = project, path, None
        self.disk_digest = digest
        self.title(f"P65 Asset Editor — {path.name}")
        self.selection = None
        self.drag_anchor = None
        self.preview_asset = None
        self.meta_preview_palette = None
        self.metas.selection_clear(0, "end")
        self.refresh()
        self.update_palette()
        self.saved_state = self.project.dumps()
        self.status.set(f"Otevřen projekt: {path.name}")

    def save_project(self, save_as=False):
        name = self.path if self.path and not save_as else filedialog.asksaveasfilename(
            defaultextension=".p65assets.json",
            initialfile=self.path.name if self.path else "project.p65assets.json",
            filetypes=[("P65 projekt", "*.p65assets.json")])
        if not name:
            return
        try:
            path = Path(name)
            same = self.path is not None and path.resolve() == self.path.resolve()
            digest = save_project(self.project, path, expected=self.disk_digest if same else None)
        except (OSError, ValueError) as exc:
            messagebox.showerror("Uložení projektu", str(exc), parent=self)
            return
        self.path = path
        self.disk_digest = digest
        self.saved_state = self.project.dumps()
        self.title(f"P65 Asset Editor — {path.name}")
        self.status.set(f"Projekt uložen: {name}")

    def game_editor(self):
        from game_editor import GameEditor
        GameEditor(self)

    def export_all(self):
        directory = filedialog.askdirectory(title="Výstupní adresář balíčku")
        if not directory:
            return
        force = False
        names = ("assets.inc65", "manifest.json", "tiles.bin", "sprites.bin",
                 "palettes.bin", "assets_tileset.bmp", "assets_sprites.bmp")
        if any((Path(directory) / name).exists() for name in names):
            force = messagebox.askyesno("Export", "Přepsat existující výstupní soubory?", parent=self)
            if not force:
                return
        try:
            files = export_bundle(self.project, directory, force=force, protected=self.path)
        except (OSError, ValueError) as exc:
            messagebox.showerror("Export", str(exc), parent=self)
            return
        self.status.set(f"Exportováno {len(files)} souborů: {directory}")

    def export(self):
        try:
            text = self.project.export()
            sheets = self.project.render_sheets()
        except ValueError as exc:
            messagebox.showerror("Export", str(exc), parent=self)
            return
        name = filedialog.asksaveasfilename(defaultextension=".inc65", initialfile="assets.inc65",
                                             filetypes=[("ca65 include", "*.inc65")])
        if name:
            path = Path(name)
            outputs = {kind: path.with_name(path.stem + ("_tileset.bmp" if kind == "tile" else "_sprites.bmp"))
                       for kind in sheets}
            existing = [str(p) for p in outputs.values() if p.exists()]
            if existing and not messagebox.askyesno("Export BMP", "Přepsat existující BMP?\n" + "\n".join(existing), parent=self):
                return
            try:
                atomic_write(path, text.encode("ascii"))
                for kind, sheet in sheets.items():
                    sheet.save(outputs[kind], format="BMP")
            except OSError as exc:
                messagebox.showerror("Export", f"Export mohl být dokončen pouze částečně: {exc}", parent=self)
                return
            self.status.set(f"Exportováno: {name} a {len(sheets)} BMP.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", nargs="?", type=Path)
    Editor(parser.parse_args().project).mainloop()
