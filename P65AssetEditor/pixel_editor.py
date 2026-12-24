"""Pixel editor for a single source cell."""

import tkinter as tk
from tkinter import messagebox, ttk

from assets import Project, render_asset_rgba, rgb333_hex


def key_to_alpha(image, key):
    if key is None:
        return image.copy()
    result = image.convert("RGBA")
    result.putdata([(r, g, b, 0 if (r, g, b) == key else a)
                    for r, g, b, a in result.getdata()])
    return result


def line_points(start, end):
    x, y = start
    target_x, target_y = end
    dx, dy = abs(target_x - x), -abs(target_y - y)
    sx, sy = (1 if x < target_x else -1), (1 if y < target_y else -1)
    error = dx + dy
    while True:
        yield x, y
        if (x, y) == (target_x, target_y):
            return
        twice = 2 * error
        if twice >= dy:
            error += dy
            x += sx
        if twice <= dx:
            error += dx
            y += sy


class PixelEditor(tk.Toplevel):
    def __init__(self, parent, source, asset, new=False):
        super().__init__(parent)
        self.parent = parent
        self.source = source
        self.asset = asset
        self.new = new
        self.size = source.size
        self.scale = 24
        self.image = key_to_alpha(source.cell(asset.x, asset.y), source.key)
        self.initial_image = self.image.copy()
        self.undo_image = None
        self.previous = None
        self.color = 1
        self.palette = parent.project.palettes[asset.palette]

        self.title(f"{'Nový' if new else 'Upravit'} {'tile' if source.kind == 'tile' else 'sprite'}: {asset.name}")
        self.transient(parent)
        self.resizable(False, False)
        ttk.Label(self, text=f"Paleta P{asset.palette} · levé tlačítko kreslí, pravé maže", padding=8).pack()
        self.canvas = tk.Canvas(self, width=self.size * self.scale, height=self.size * self.scale,
                                highlightthickness=0)
        self.canvas.pack(padx=8)
        self.canvas.bind("<Button-1>", lambda event: self.start_stroke(event, False))
        self.canvas.bind("<B1-Motion>", lambda event: self.paint(event, False))
        self.canvas.bind("<Button-3>", lambda event: self.start_stroke(event, True))
        self.canvas.bind("<B3-Motion>", lambda event: self.paint(event, True))
        colors = ttk.Frame(self, padding=8)
        colors.pack()
        self.color_buttons = []
        for index, rgb in enumerate(self.palette):
            color = rgb333_hex(rgb)
            button = tk.Button(colors, width=3, text=f"{index:X}", bg=color, activebackground=color,
                               fg="white" if sum(rgb) < 10 else "black",
                               command=lambda i=index: self.select_color(i))
            button.grid(row=index // 8, column=index % 8, padx=2, pady=2)
            self.color_buttons.append(button)
        ttk.Label(self, text="0 = průhledná; stejné barvy používají nejnižší index.").pack()
        ttk.Label(self, text="Uložení změní zdrojovou buňku i její sdílené výskyty.").pack()
        controls = ttk.Frame(self, padding=8)
        controls.pack(fill="x")
        ttk.Button(controls, text="Zpět", command=self.undo).pack(side="left")
        ttk.Button(controls, text="Vymazat", command=self.clear).pack(side="left", padx=4)
        ttk.Button(controls, text="Uložit", command=self.save).pack(side="right")
        ttk.Button(controls, text="Zrušit", command=self.destroy).pack(side="right", padx=4)
        self.select_color(1)
        self.render()
        self.grab_set()

    def select_color(self, index):
        self.color = index
        for i, button in enumerate(self.color_buttons):
            button.config(relief="sunken" if i == index else "raised")

    def render(self):
        image = render_asset_rgba(self.image, self.palette)
        self.canvas.delete("all")
        for y in range(self.size):
            for x in range(self.size):
                r, g, b, a = image.getpixel((x, y))
                color = f"#{r:02x}{g:02x}{b:02x}" if a else (
                    "#d4d4d4" if (x + y) % 2 == 0 else "#a8a8a8")
                self.canvas.create_rectangle(x * self.scale, y * self.scale,
                                             (x + 1) * self.scale, (y + 1) * self.scale,
                                             fill=color, outline="#666666")

    def start_stroke(self, event, erase):
        self.undo_image = self.image.copy()
        self.previous = None
        self.paint(event, erase)

    def paint(self, event, erase=False):
        x, y = event.x // self.scale, event.y // self.scale
        if not (0 <= x < self.size and 0 <= y < self.size):
            self.previous = None
            return
        index = 0 if erase else self.color
        pixel = ((0, 0, 0, 0) if index == 0 else
                 tuple(value * 255 // 7 for value in self.palette[index]) + (255,))
        changed = False
        for x0, y0 in line_points(self.previous if self.previous is not None else (x, y), (x, y)):
            if self.image.getpixel((x0, y0)) != pixel:
                self.image.putpixel((x0, y0), pixel)
                changed = True
        self.previous = (x, y)
        if changed:
            self.render()

    def clear(self):
        self.undo_image = self.image.copy()
        self.image.paste((0, 0, 0, 0), (0, 0, self.size, self.size))
        self.render()

    def undo(self):
        if self.undo_image is not None:
            self.image, self.undo_image = self.undo_image, None
            self.render()

    def save(self):
        if not self.new and self.image.tobytes() == self.initial_image.tobytes():
            self.destroy()
            return
        image = key_to_alpha(self.source.image, self.source.key)
        image.paste(self.image, (self.asset.x * self.size, self.asset.y * self.size))
        if self.new:
            self.source.image = image
            candidate = Project(self.parent.project.sources + [self.source],
                                self.parent.project.assets + [self.asset],
                                self.parent.project.palettes, self.parent.project.metas)
            try:
                candidate.validate()
            except ValueError as exc:
                messagebox.showerror("Asset", str(exc), parent=self)
                return
            self.parent.project = candidate
            self.parent.sources.selection_clear(0, "end")
            self.parent.output.selection_clear(0, "end")
            self.parent.refresh()
            self.parent.sources.selection_set(len(candidate.sources) - 1)
            self.parent.select_output_asset(self.asset)
            self.parent.select_source()
            self.parent.show_asset()
        else:
            self.source.image = image
            self.source.transparent_key = False
            self.parent.refresh()
        self.parent.status.set(f"Asset {self.asset.name} uložen do projektu.")
        self.destroy()
