"""Pixel editor for a complete composite tile or sprite."""

import tkinter as tk
from tkinter import messagebox, ttk

from assets import SIZES, rgb333_hex
from meta_transform import split_meta_image
from pixel_editor import line_points


class MetaPixelEditor(tk.Toplevel):
    def __init__(self, parent):
        super().__init__(parent)
        self.parent = parent
        self.project = parent.staged_project()
        self.original = self.project.render_meta(parent.meta)
        self.image = self.original.copy()
        self.undo_image = None
        self.previous = None
        self.color = 1
        self.scale = 12
        by_name = {asset.name: asset for asset in self.project.assets}
        first = next((by_name[name] for name in parent.meta.cells if name is not None), None)
        self.palette = tk.IntVar(value=first.palette if first else parent.parent.palette.get())
        self.zoom = tk.IntVar(value=self.scale)

        self.title(f"Pixel editor: {parent.meta.name}")
        self.transient(parent)
        self.resizable(False, False)
        ttk.Label(self, text="Kreslete přes hranice buněk. Levé tlačítko kreslí, pravé maže.",
                  padding=8).pack(anchor="w")
        controls = ttk.Frame(self, padding=(8, 0))
        controls.pack(fill="x")
        ttk.Label(controls, text="Paleta").pack(side="left")
        palette_selector = ttk.Combobox(controls, textvariable=self.palette, values=tuple(range(16)),
                                        width=3, state="readonly")
        palette_selector.pack(side="left", padx=4)
        palette_selector.bind("<<ComboboxSelected>>", lambda _: self.update_palette())
        ttk.Label(controls, text="Zvětšení").pack(side="left", padx=(12, 0))
        zoom_selector = ttk.Combobox(controls, textvariable=self.zoom, values=(8, 12, 16, 24),
                                     width=3, state="readonly")
        zoom_selector.pack(side="left", padx=4)
        zoom_selector.bind("<<ComboboxSelected>>", lambda _: self.change_zoom())
        colors = ttk.Frame(self, padding=8)
        colors.pack(anchor="w")
        self.color_buttons = []
        for index in range(16):
            button = tk.Button(colors, width=3, text=f"{index:X}",
                               command=lambda i=index: self.select_color(i))
            button.grid(row=index // 8, column=index % 8, padx=2, pady=2)
            self.color_buttons.append(button)
        ttk.Label(self, text="0 = průhledná; každá výsledná buňka používá jednu paletu.").pack(anchor="w", padx=8)
        container = ttk.Frame(self, padding=8)
        container.pack()
        self.canvas = tk.Canvas(container, width=512, height=384, bg="#777777",
                                borderwidth=0, highlightthickness=0)
        sx = ttk.Scrollbar(container, orient="horizontal", command=self.scroll_x)
        sy = ttk.Scrollbar(container, orient="vertical", command=self.scroll_y)
        self.canvas.configure(xscrollcommand=sx.set, yscrollcommand=sy.set)
        self.canvas.grid(row=0, column=0)
        sy.grid(row=0, column=1, sticky="ns")
        sx.grid(row=1, column=0, sticky="ew")
        self.canvas.bind("<Configure>", lambda _: self.render())
        self.canvas.bind("<Button-1>", lambda event: self.start_stroke(event, False))
        self.canvas.bind("<B1-Motion>", lambda event: self.paint(event, False))
        self.canvas.bind("<Button-3>", lambda event: self.start_stroke(event, True))
        self.canvas.bind("<B3-Motion>", lambda event: self.paint(event, True))
        self.canvas.bind("<MouseWheel>", self.mouse_wheel)
        footer = ttk.Frame(self, padding=8)
        footer.pack(fill="x")
        ttk.Button(footer, text="Zpět", command=self.undo).pack(side="left")
        ttk.Button(footer, text="Vymazat", command=self.clear).pack(side="left", padx=4)
        ttk.Button(footer, text="Použít", command=self.apply).pack(side="right")
        ttk.Button(footer, text="Zrušit", command=self.close).pack(side="right", padx=4)
        self.protocol("WM_DELETE_WINDOW", self.close)
        self.update_palette()
        self.update_scrollregion()
        self.render()
        self.grab_set()

    def update_palette(self):
        for index, rgb in enumerate(self.project.palettes[self.palette.get()]):
            color = rgb333_hex(rgb)
            self.color_buttons[index].config(bg=color, activebackground=color,
                                             fg="white" if sum(rgb) < 10 else "black")
        self.select_color(self.color)

    def select_color(self, index):
        self.color = index
        for i, button in enumerate(self.color_buttons):
            button.config(relief="sunken" if i == index else "raised")

    def update_scrollregion(self):
        self.canvas.configure(scrollregion=(0, 0, self.image.width * self.scale,
                                             self.image.height * self.scale))

    def scroll_x(self, *args):
        self.canvas.xview(*args)
        self.previous = None
        self.render()

    def scroll_y(self, *args):
        self.canvas.yview(*args)
        self.previous = None
        self.render()

    def mouse_wheel(self, event):
        self.scroll_y("scroll", -int(event.delta / 120), "units")
        return "break"

    def change_zoom(self):
        x = self.canvas.canvasx(0) / self.scale
        y = self.canvas.canvasy(0) / self.scale
        self.scale = self.zoom.get()
        self.update_scrollregion()
        self.canvas.xview_moveto(max(0, x) / self.image.width)
        self.canvas.yview_moveto(max(0, y) / self.image.height)
        self.previous = None
        self.render()

    def render_pixel(self, x, y):
        tag = f"pixel_{x}_{y}"
        self.canvas.delete(tag)
        r, g, b, a = self.image.getpixel((x, y))
        color = f"#{r:02x}{g:02x}{b:02x}" if a else (
            "#d4d4d4" if (x + y) % 2 == 0 else "#a8a8a8")
        self.canvas.create_rectangle(x * self.scale, y * self.scale, (x + 1) * self.scale,
                                     (y + 1) * self.scale, fill=color, outline="#666666",
                                     tags=("pixels", tag))

    def render(self):
        self.canvas.delete("all")
        left, top = self.canvas.canvasx(0), self.canvas.canvasy(0)
        width = self.canvas.winfo_width() if self.canvas.winfo_width() > 1 else int(self.canvas.cget("width"))
        height = self.canvas.winfo_height() if self.canvas.winfo_height() > 1 else int(self.canvas.cget("height"))
        x0, y0 = max(0, int(left // self.scale)), max(0, int(top // self.scale))
        x1 = min(self.image.width, int((left + width) // self.scale) + 1)
        y1 = min(self.image.height, int((top + height) // self.scale) + 1)
        for y in range(y0, y1):
            for x in range(x0, x1):
                self.render_pixel(x, y)
        size = SIZES[self.parent.meta.kind]
        for x in range(((x0 + size - 1) // size) * size, x1, size):
            self.canvas.create_line(x * self.scale, y0 * self.scale, x * self.scale, y1 * self.scale,
                                    fill="#ffcc33", width=2, tags="cell_grid")
        for y in range(((y0 + size - 1) // size) * size, y1, size):
            self.canvas.create_line(x0 * self.scale, y * self.scale, x1 * self.scale, y * self.scale,
                                    fill="#ffcc33", width=2, tags="cell_grid")

    def start_stroke(self, event, erase):
        self.undo_image = self.image.copy()
        self.previous = None
        self.paint(event, erase)

    def paint(self, event, erase=False):
        x = int(self.canvas.canvasx(event.x) // self.scale)
        y = int(self.canvas.canvasy(event.y) // self.scale)
        if not (0 <= x < self.image.width and 0 <= y < self.image.height):
            self.previous = None
            return
        index = 0 if erase else self.color
        pixel = ((0, 0, 0, 0) if index == 0 else
                 tuple(value * 255 // 7 for value in self.project.palettes[self.palette.get()][index]) + (255,))
        for px, py in line_points(self.previous if self.previous is not None else (x, y), (x, y)):
            if self.image.getpixel((px, py)) != pixel:
                self.image.putpixel((px, py), pixel)
                self.render_pixel(px, py)
        self.previous = (x, y)
        self.canvas.tag_raise("cell_grid")

    def clear(self):
        self.undo_image = self.image.copy()
        self.image.paste((0, 0, 0, 0), (0, 0, self.image.width, self.image.height))
        self.previous = None
        self.render()

    def undo(self):
        if self.undo_image is not None:
            self.image, self.undo_image = self.undo_image, None
            self.previous = None
            self.render()

    def apply(self):
        if self.image.tobytes() == self.original.tobytes():
            self.close()
            return
        try:
            source, assets, cells = split_meta_image(
                self.project, self.parent.meta, self.image, len(self.project.sources),
                original=self.original, preferred_palette=self.palette.get(), label="uprava")
        except ValueError as exc:
            messagebox.showerror("Pixel editor", str(exc), parent=self)
            return
        self.parent.apply_transform(source, assets, cells, 0, 0, show_offset=False)
        self.close()

    def close(self):
        self.destroy()
        self.parent.grab_set()
