"""Pixel-level repositioning and compaction of composite assets."""

import tkinter as tk
from tkinter import messagebox, ttk

from PIL import Image, ImageDraw, ImageTk

from assets import Asset, SIZES, Source, identifier_base, next_asset_name, rgb333


def split_meta_image(project, meta, image, source_index, *, original=None, preferred_palette=None, label="posun"):
    size = SIZES[meta.kind]
    width, height = image.width // size, image.height // size
    by_name = {asset.name: asset for asset in project.assets}
    preferred = list(dict.fromkeys(by_name[name].palette for name in meta.cells if name is not None))
    palette_colors = [{tuple(color) for color in palette[1:]} for palette in project.palettes]
    used = {asset.name.lower() for asset in project.assets}
    base = identifier_base(meta.name)
    assets, cells = [], []
    for y in range(height):
        for x in range(width):
            part = image.crop((x * size, y * size, (x + 1) * size, (y + 1) * size))
            old_name = meta.cells[y * width + x] if original is not None else None
            if original is not None and part.tobytes() == original.crop(
                    (x * size, y * size, (x + 1) * size, (y + 1) * size)).tobytes():
                cells.append(old_name)
                continue
            colors = {rgb333(pixel) for pixel in part.getdata() if pixel[3] >= 128}
            if not colors:
                cells.append(None)
                continue
            first = ([by_name[old_name].palette] if old_name is not None else [])
            if preferred_palette is not None:
                first.append(preferred_palette)
            palette_order = list(dict.fromkeys(first + preferred + list(range(16))))
            palette = next((index for index in palette_order if colors <= palette_colors[index]), None)
            if palette is None:
                raise ValueError(f"Buňka {x}, {y} obsahuje barvy z více palet, "
                                 "které nelze přesně vyjádřit žádnou jednou paletou.")
            name = next_asset_name(meta.kind, used)
            assets.append(Asset(name, source_index, x, y, palette))
            cells.append(name)
    source = Source(f"{base}_{label}.png", meta.kind, image.copy())
    return source, assets, cells


class MetaTransform(tk.Toplevel):
    def __init__(self, parent):
        super().__init__(parent)
        self.parent = parent
        self.project = parent.staged_project()
        self.original = self.project.render_meta(parent.meta)
        self.image = self.original.copy()
        self.offset_x = self.offset_y = 0
        self.step = tk.IntVar(value=1)
        self.title("Posun a zmenšení metaobjektu")
        self.transient(parent)
        self.resizable(False, False)
        ttk.Label(self, text="Posuňte obraz bez ztráty pixelů nebo ořízněte průhledné okraje.",
                  padding=8).pack()
        self.canvas = tk.Canvas(self, width=384, height=384, highlightthickness=0, bg="#777777")
        self.canvas.pack(padx=8)
        self.info = ttk.Label(self, padding=4)
        self.info.pack()
        controls = ttk.Frame(self, padding=4)
        controls.pack()
        ttk.Label(controls, text="Krok:").grid(row=0, column=0, padx=4)
        ttk.Combobox(controls, textvariable=self.step, values=(1, 8, 16),
                     width=3, state="readonly").grid(row=0, column=1)
        ttk.Button(controls, text="↑", width=4, command=lambda: self.shift(0, -1)).grid(row=0, column=3)
        ttk.Button(controls, text="←", width=4, command=lambda: self.shift(-1, 0)).grid(row=1, column=2)
        ttk.Button(controls, text="↓", width=4, command=lambda: self.shift(0, 1)).grid(row=1, column=3)
        ttk.Button(controls, text="→", width=4, command=lambda: self.shift(1, 0)).grid(row=1, column=4)
        ttk.Button(controls, text="Oříznout průhledné okraje", command=self.compact).grid(row=1, column=5, padx=8)
        footer = ttk.Frame(self, padding=8)
        footer.pack(fill="x")
        ttk.Button(footer, text="Použít", command=self.apply).pack(side="right")
        ttk.Button(footer, text="Zrušit", command=self.close).pack(side="right", padx=4)
        self.protocol("WM_DELETE_WINDOW", self.close)
        self.render()
        self.grab_set()

    def render(self):
        size = SIZES[self.parent.meta.kind]
        width, height = self.image.size
        scale = min(384 / width, 384 / height)
        dimensions = (max(1, round(width * scale)), max(1, round(height * scale)))
        preview = Image.new("RGB", dimensions, "#d4d4d4")
        draw = ImageDraw.Draw(preview)
        for y in range(0, dimensions[1], 8):
            for x in range(0, dimensions[0], 8):
                if (x // 8 + y // 8) % 2:
                    draw.rectangle((x, y, x + 7, y + 7), fill="#a8a8a8")
        image = self.image.resize(dimensions, Image.Resampling.NEAREST)
        preview.paste(image, mask=image.getchannel("A"))
        draw = ImageDraw.Draw(preview)
        for x in range(size, width, size):
            px = round(x * dimensions[0] / width)
            draw.line((px, 0, px, dimensions[1] - 1), fill="#666666")
        for y in range(size, height, size):
            py = round(y * dimensions[1] / height)
            draw.line((0, py, dimensions[0] - 1, py), fill="#666666")
        self.photo = ImageTk.PhotoImage(preview, master=self)
        self.canvas.delete("all")
        self.canvas.create_image(192, 192, image=self.photo)
        self.info.config(text=f"{width // size}×{height // size} buněk · "
                              f"posun obsahu: {self.offset_x:+}, {self.offset_y:+} px")

    def shift(self, dx, dy):
        dx, dy = dx * self.step.get(), dy * self.step.get()
        bbox = self.image.getchannel("A").getbbox()
        if bbox is None:
            messagebox.showinfo("Posun", "Metaobjekt neobsahuje neprůhledné pixely.", parent=self)
            return
        if (bbox[0] + dx < 0 or bbox[1] + dy < 0 or
                bbox[2] + dx > self.image.width or bbox[3] + dy > self.image.height):
            messagebox.showinfo("Posun", "Posun by ořízl neprůhledné pixely.", parent=self)
            return
        result = Image.new("RGBA", self.image.size)
        result.paste(self.image, (dx, dy))
        self.image = result
        self.offset_x += dx
        self.offset_y += dy
        self.render()

    def compact(self):
        bbox = self.image.getchannel("A").getbbox()
        if bbox is None:
            messagebox.showinfo("Oříznutí", "Metaobjekt neobsahuje neprůhledné pixely.", parent=self)
            return
        size = SIZES[self.parent.meta.kind]
        width = ((bbox[2] - bbox[0] + size - 1) // size) * size
        height = ((bbox[3] - bbox[1] + size - 1) // size) * size
        result = Image.new("RGBA", (width, height))
        result.paste(self.image.crop(bbox), (0, 0))
        self.image = result
        self.offset_x -= bbox[0]
        self.offset_y -= bbox[1]
        self.render()

    def apply(self):
        if self.image.size == self.original.size and self.image.tobytes() == self.original.tobytes():
            self.close()
            return
        try:
            source, assets, cells = split_meta_image(
                self.project, self.parent.meta, self.image, len(self.project.sources))
        except ValueError as exc:
            messagebox.showerror("Posun metaobjektu", str(exc), parent=self)
            return
        self.parent.apply_transform(source, assets, cells, self.offset_x, self.offset_y)
        self.close()

    def close(self):
        self.destroy()
        self.parent.grab_set()
