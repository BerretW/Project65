"""RGB333 color picker for PicoVGA palettes."""

import tkinter as tk
from tkinter import ttk

from assets import rgb333_hex


class RGB333Picker(tk.Toplevel):
    def __init__(self, parent, color):
        super().__init__(parent)
        self.title("Barva PicoVGA · RGB333")
        self.transient(parent)
        self.resizable(False, False)
        self.result = None
        self.red, self.green, blue = color
        self.blue = tk.IntVar(value=blue)

        content = ttk.Frame(self, padding=10)
        content.pack(fill="both", expand=True)
        row = ttk.Frame(content)
        row.pack(fill="x")
        ttk.Label(row, text="Modrá (B)").pack(side="left")
        selector = ttk.Combobox(row, textvariable=self.blue, state="readonly",
                                values=tuple(range(8)), width=3)
        selector.pack(side="left", padx=6)
        ttk.Label(row, text="0–7").pack(side="left")
        ttk.Label(content, text="Červená (R) →   ·   Zelená (G) ↓").pack(anchor="w", pady=(8, 2))
        grid = ttk.Frame(content)
        grid.pack()
        ttk.Label(grid, text="G / R").grid(row=0, column=0, padx=2)
        for r in range(8):
            ttk.Label(grid, text=str(r), anchor="center").grid(row=0, column=r + 1, sticky="ew")
        self.buttons = []
        for g in range(8):
            ttk.Label(grid, text=str(g)).grid(row=g + 1, column=0, padx=2)
            row_buttons = []
            for r in range(8):
                button = tk.Button(grid, width=3, height=1, borderwidth=2,
                                   command=lambda red=r, green=g: self.select(red, green))
                button.grid(row=g + 1, column=r + 1, padx=1, pady=1)
                row_buttons.append(button)
            self.buttons.append(row_buttons)

        self.selected_label = tk.Label(content, anchor="center", padx=8, pady=6)
        self.selected_label.pack(fill="x", pady=(10, 4))
        footer = ttk.Frame(content)
        footer.pack(fill="x")
        ttk.Button(footer, text="Zrušit", command=self.cancel).pack(side="right")
        ttk.Button(footer, text="Použít", command=self.accept).pack(side="right", padx=6)
        self.blue.trace_add("write", lambda *_: self.update_colors())
        self.update_colors()
        self.protocol("WM_DELETE_WINDOW", self.cancel)
        self.bind("<Escape>", lambda _: self.cancel())
        self.grab_set()

    def select(self, red, green):
        self.red, self.green = red, green
        self.update_colors()

    def update_colors(self):
        blue = self.blue.get()
        for green, row in enumerate(self.buttons):
            for red, button in enumerate(row):
                color = rgb333_hex((red, green, blue))
                selected = (red, green) == (self.red, self.green)
                button.config(bg=color, activebackground=color,
                              fg="white" if red + green + blue < 10 else "black",
                              text="X" if selected else "", relief="sunken" if selected else "raised")
        color = rgb333_hex((self.red, self.green, blue))
        self.selected_label.config(bg=color, fg="white" if self.red + self.green + blue < 10 else "black",
                                   text=f"R {self.red}   G {self.green}   B {blue}   {color.upper()}")

    def accept(self):
        self.result = (self.red, self.green, self.blue.get())
        self.destroy()

    def cancel(self):
        self.destroy()


def choose_rgb333(parent, color):
    picker = RGB333Picker(parent, color)
    parent.wait_window(picker)
    return picker.result
