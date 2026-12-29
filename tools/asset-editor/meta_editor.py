"""Grid editor for composite tiles and sprites."""

import tkinter as tk
from dataclasses import replace
from tkinter import messagebox, ttk

from PIL import Image, ImageTk

from game_data import referenced_assets
from assets import name_new_meta_assets, rectangle_assets, render_asset
from meta_pixel_editor import MetaPixelEditor
from meta_transform import MetaTransform


class MetaEditor(tk.Toplevel):
    def __init__(self, parent, meta, index=None):
        super().__init__(parent)
        self.parent = parent
        self.meta = meta
        self.index = index
        self.pending = []
        self.pending_sources = []
        self.replaced_names = set()
        self.transform_offset = (0, 0)
        self.transformed = False
        self.photos = []
        self.title(f"{'Metatil' if meta.kind == 'tile' else 'Metasprite'}: {meta.name}")
        self.transient(parent)
        self.grab_set()
        ttk.Label(self, text="Vyberte asset a kliknutím jej vložte do buňky mřížky.", padding=8).pack(anchor="w")
        controls = ttk.Frame(self, padding=(8, 0))
        controls.pack(fill="x")
        self.choice = tk.StringVar(value="(prázdné)")
        self.selector = ttk.Combobox(controls, textvariable=self.choice, state="readonly", width=32)
        self.selector.pack(side="left")
        ttk.Button(controls, text="Naplnit obdélníkem ze zdroje", command=self.fill_rectangle).pack(side="left", padx=6)
        ttk.Label(self, text="Obdélník začíná vybranou buňkou zdroje v hlavním okně.", padding=8).pack(anchor="w")
        tools = ttk.Frame(self, padding=(8, 0))
        tools.pack(fill="x")
        ttk.Button(tools, text="Upravit pixely…", command=self.edit_pixels).pack(side="left")
        ttk.Button(tools, text="Posunout / zmenšit…", command=self.transform).pack(side="left", padx=6)
        self.transform_info = ttk.Label(self, text="")
        self.transform_info.pack(anchor="w", padx=8)
        container = ttk.Frame(self, padding=8)
        container.pack(fill="both", expand=True)
        canvas = tk.Canvas(container, width=min(meta.width * 74 + 16, 740),
                           height=min(meta.height * 74 + 16, 445), highlightthickness=0)
        sx = ttk.Scrollbar(container, orient="horizontal", command=canvas.xview)
        sy = ttk.Scrollbar(container, orient="vertical", command=canvas.yview)
        canvas.configure(xscrollcommand=sx.set, yscrollcommand=sy.set)
        canvas.grid(row=0, column=0, sticky="nsew")
        sy.grid(row=0, column=1, sticky="ns")
        sx.grid(row=1, column=0, sticky="ew")
        container.rowconfigure(0, weight=1)
        container.columnconfigure(0, weight=1)
        self.grid_frame = ttk.Frame(canvas, padding=8)
        canvas.create_window(0, 0, window=self.grid_frame, anchor="nw")
        self.grid_frame.bind("<Configure>", lambda _: canvas.configure(scrollregion=canvas.bbox("all")))
        self.buttons = []
        self.build_grid()
        footer = ttk.Frame(self, padding=8)
        footer.pack(fill="x")
        ttk.Button(footer, text="Uložit metaobjekt", command=self.save).pack(side="right")
        ttk.Button(footer, text="Zrušit", command=self.destroy).pack(side="right", padx=6)
        self.refresh()

    def build_grid(self):
        for child in self.grid_frame.winfo_children():
            child.destroy()
        self.buttons = []
        for y in range(self.meta.height):
            for x in range(self.meta.width):
                frame = tk.Frame(self.grid_frame, width=72, height=72)
                frame.grid(row=y, column=x, padx=1, pady=1)
                frame.grid_propagate(False)
                button = tk.Button(frame,
                                   command=lambda i=y * self.meta.width + x: self.set_cell(i))
                button.grid(row=0, column=0, sticky="nsew")
                frame.rowconfigure(0, weight=1)
                frame.columnconfigure(0, weight=1)
                self.buttons.append(button)

    def staged_project(self):
        return replace(self.parent.project, sources=self.parent.project.sources + self.pending_sources,
                       assets=self.parent.project.assets + self.pending)

    def refresh(self):
        project = self.staged_project()
        assets = project.assets
        choices = ["(prázdné)"] + [a.name for a in assets
                                      if project.sources[a.source].kind == self.meta.kind]
        self.selector.configure(values=choices)
        if self.choice.get() not in choices:
            self.choice.set("(prázdné)")
        by_name = {asset.name: asset for asset in assets}
        self.photos = []
        for button, name in zip(self.buttons, self.meta.cells):
            if name is None:
                button.configure(image="", text="—", compound="none", bg="#dddddd")
            else:
                asset = by_name[name]
                source = project.sources[asset.source]
                image = render_asset(source.cell(asset.x, asset.y),
                                     self.parent.project.palettes[asset.palette], source.key)
                photo = ImageTk.PhotoImage(image.resize((48, 48), Image.Resampling.NEAREST), master=self)
                self.photos.append(photo)
                button.configure(image=photo, text="", compound="none")

    def set_cell(self, index):
        name = self.choice.get()
        self.meta.cells[index] = None if name == "(prázdné)" else name
        self.refresh()

    def fill_rectangle(self):
        index = self.parent.source_index()
        cell = self.parent.cell
        if index is None or not cell or cell[0] != index:
            messagebox.showerror("Metaobjekt", "V hlavním okně nejprve vyberte zdroj a jeho počáteční buňku.", parent=self)
            return
        source = self.parent.project.sources[index]
        if source.kind != self.meta.kind:
            messagebox.showerror("Metaobjekt", "Zdroj musí mít stejný typ jako metaobjekt.", parent=self)
            return
        x0, y0 = cell[1:]
        try:
            additions, cells = rectangle_assets(
                self.parent.project.sources, self.parent.project.assets + self.pending,
                index, x0, y0, self.meta.width, self.meta.height, self.parent.palette.get())
        except ValueError as exc:
            messagebox.showerror("Metaobjekt", str(exc), parent=self)
            return
        cells = name_new_meta_assets(self.meta.name, self.meta.kind, additions, cells,
                                     self.parent.project.assets + self.pending,
                                     self.parent.project.sources + self.pending_sources)
        self.pending.extend(additions)
        self.meta.cells = cells
        self.refresh()

    def transform(self):
        MetaTransform(self)

    def edit_pixels(self):
        MetaPixelEditor(self)

    def apply_transform(self, source, assets, cells, dx, dy, show_offset=True):
        original_names = {asset.name for asset in self.parent.project.assets}
        self.replaced_names.update(name for name in self.meta.cells if name in original_names)
        cells = name_new_meta_assets(self.meta.name, self.meta.kind, assets, cells,
                                     self.parent.project.assets + self.pending,
                                     self.parent.project.sources + self.pending_sources)
        self.pending_sources.append(source)
        self.pending.extend(assets)
        self.meta.width = source.image.width // source.size
        self.meta.height = source.image.height // source.size
        self.meta.cells = cells
        if show_offset:
            self.transformed = True
            self.transform_offset = (self.transform_offset[0] + dx, self.transform_offset[1] + dy)
            self.transform_info.config(text=f"Provedený posun obsahu: "
                                            f"{self.transform_offset[0]:+}, {self.transform_offset[1]:+} px")
        self.build_grid()
        self.refresh()

    def save(self):
        used = set(self.meta.cells)
        pending = [asset for asset in self.pending if asset.name in used]
        base = len(self.parent.project.sources)
        source_indices = sorted({asset.source for asset in pending if asset.source >= base})
        remap = {old: base + i for i, old in enumerate(source_indices)}
        sources = self.parent.project.sources + [self.pending_sources[index - base] for index in source_indices]
        pending = [replace(asset, source=remap[asset.source]) if asset.source >= base else asset
                   for asset in pending]
        metas = list(self.parent.project.metas)
        if self.index is None:
            metas.append(self.meta)
        else:
            metas[self.index] = self.meta
        referenced = {name for meta in metas for name in meta.cells if name is not None}
        removable = self.replaced_names - referenced - referenced_assets(self.parent.project)
        if removable and messagebox.askyesno(
                "Původní assety",
                f"Odstranit {len(removable)} původních částí, které nepoužívají jiné metaobjekty?\n\n"
                "Zmenší se export, ale jejich symboly zmizí a ID dlaždic se mohou změnit. "
                "Externí programy mohou tyto assety stále používat.",
                parent=self):
            assets = [asset for asset in self.parent.project.assets if asset.name not in removable]
        else:
            assets = list(self.parent.project.assets)
        candidate = replace(self.parent.project, sources=sources, assets=assets + pending, metas=metas)
        try:
            candidate.validate()
        except ValueError as exc:
            messagebox.showerror("Metaobjekt", str(exc), parent=self)
            return
        selected_asset = self.parent.selected_output_asset()
        self.parent.output.selection_clear(0, "end")
        if self.parent.preview_asset is not None and not any(
                asset is self.parent.preview_asset for asset in candidate.assets):
            self.parent.preview_asset = None
        self.parent.project = candidate
        self.parent.refresh()
        if selected_asset is not None:
            self.parent.select_output_asset(selected_asset)
        self.parent.metas.selection_clear(0, "end")
        self.parent.metas.selection_set(len(metas) - 1 if self.index is None else self.index)
        self.parent.select_meta()
        if self.transformed:
            dx, dy = self.transform_offset
            self.parent.status.set(f"Metaobjekt uložen; posun obsahu: {dx:+}, {dy:+} px.")
        elif self.pending_sources:
            self.parent.status.set("Metaobjekt s upravenými pixely uložen.")
        self.destroy()
