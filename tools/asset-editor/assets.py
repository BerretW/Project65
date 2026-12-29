"""PicoVGA asset conversion and portable project format."""

import base64
import binascii
from collections import Counter
from dataclasses import dataclass, field
from io import BytesIO
import json
import re

from PIL import Image, UnidentifiedImageError
from game_data import (TileMap, Animation, CollisionMask, validate_game, game_fields, game_exports)


MAX_IMAGE_BYTES = 16 * 1024 * 1024
MAX_PROJECT_BYTES = 64 * 1024 * 1024
MAX_PIXELS = 1024 * 1024
MAX_ASSETS = 4096
MAX_METAS = 256
MAX_META_SIZE = 255
MAX_META_CELLS = 256
SIZES = {"tile": 8, "sprite": 16}
DEFAULT_PALETTE = [
    (0, 0, 0), (7, 0, 0), (0, 7, 0), (7, 7, 0),
    (0, 0, 7), (7, 0, 7), (0, 7, 7), (7, 7, 7),
    (0, 0, 0), (1, 1, 1), (2, 2, 2), (3, 3, 3),
    (4, 4, 4), (5, 5, 5), (6, 6, 6), (7, 7, 7),
]
LABEL = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\Z", re.ASCII)


def decode_image(data):
    if len(data) > MAX_IMAGE_BYTES:
        raise ValueError("Obrázek je příliš velký (maximum 16 MB).")
    try:
        with Image.open(BytesIO(data), formats=("PNG", "BMP")) as image:
            if image.width * image.height > MAX_PIXELS:
                raise ValueError("Obrázek má více než 1 048 576 pixelů.")
            image.load()
            return image.convert("RGBA")
    except (UnidentifiedImageError, OSError, Image.DecompressionBombError) as exc:
        raise ValueError("Neplatný nebo nepodporovaný obrázek PNG/BMP.") from exc


def rgb333(pixel):
    return tuple((channel * 7 + 127) // 255 for channel in pixel[:3])


def rgb333_hex(color):
    return "#" + "".join(f"{channel * 255 // 7:02x}" for channel in color)


def auto_palette(image, key=None):
    counts = Counter(rgb333(p) for p in image.getdata()
                     if p[3] >= 128 and (key is None or p[:3] != key))
    if not counts:
        raise ValueError("Vybraná oblast neobsahuje neprůhledné pixely.")
    colors = [color for color, _ in counts.most_common(15)]
    return [(0, 0, 0)] + colors + [(0, 0, 0)] * (15 - len(colors))


def pack_image(image, palette, key=None):
    """Pack pixels left-to-right, high nibble first; index 0 is transparent."""
    pixels = []
    for pixel in image.getdata():
        if pixel[3] < 128 or (key is not None and pixel[:3] == key):
            pixels.append(0)
        else:
            color = rgb333(pixel)
            pixels.append(min(range(1, 16), key=lambda i: sum(
                (color[c] - palette[i][c]) ** 2 for c in range(3)
            )))
    return bytes((pixels[i] << 4) | pixels[i + 1] for i in range(0, len(pixels), 2))


def render_asset_rgba(image, palette, key=None):
    packed = pack_image(image, palette, key)
    colors = []
    for byte in packed:
        for index in (byte >> 4, byte & 15):
            colors.append(tuple(v * 255 // 7 for v in palette[index]) + (255,) if index else (0, 0, 0, 0))
    result = Image.new("RGBA", image.size)
    result.putdata(colors)
    return result


def render_asset(image, palette, key=None):
    rgba = render_asset_rgba(image, palette, key)
    result = Image.new("RGB", image.size, (255, 0, 255))
    result.paste(rgba, mask=rgba.getchannel("A"))
    return result


@dataclass
class Source:
    name: str
    kind: str
    image: Image.Image
    transparent_key: bool = False

    @property
    def size(self):
        return SIZES[self.kind]

    @property
    def key(self):
        return self.image.getpixel((0, 0))[:3] if self.transparent_key else None

    def cell(self, x, y):
        size = self.size
        if not (0 <= x < self.image.width // size and 0 <= y < self.image.height // size):
            raise ValueError("Buňka leží mimo obrázek.")
        return self.image.crop((x * size, y * size, (x + 1) * size, (y + 1) * size))


@dataclass
class Asset:
    name: str
    source: int
    x: int
    y: int
    palette: int


def identifier_base(name):
    base = re.sub(r"[^A-Za-z0-9_]", "_", name)[:40].strip("_") or "asset"
    return "asset_" + base if base[0].isdigit() else base


def unique_name(base, used):
    name = base
    suffix = 2
    while name.lower() in used:
        name = f"{base}_{suffix}"
        suffix += 1
    used.add(name.lower())
    return name


def next_asset_name(kind, used):
    prefix = "S" if kind == "sprite" else "T"
    number = 1
    while f"{prefix}{number}".lower() in used:
        number += 1
    name = f"{prefix}{number}"
    used.add(name.lower())
    return name


def meta_asset_names(meta_name, kind, existing_assets, count):
    base = meta_name if LABEL.fullmatch(meta_name) else identifier_base(meta_name)
    symbols = set()
    for asset, asset_kind in existing_assets:
        symbol = f"p65_asset_{asset.name.lower()}"
        symbols.update((symbol, f"{symbol}_palette"))
        if asset_kind == "tile":
            symbols.add(f"{symbol}_id")
    result = []
    number = 1
    while len(result) < count:
        suffix = f"_{number}"
        name = base[:64 - len(suffix)] + suffix
        symbol = f"p65_asset_{name.lower()}"
        proposed = {symbol, f"{symbol}_palette"}
        if kind == "tile":
            proposed.add(f"{symbol}_id")
        if not proposed.intersection(symbols):
            result.append(name)
            symbols.update(proposed)
        number += 1
    return result


def name_new_meta_assets(meta_name, kind, additions, cells, existing_assets, sources):
    names = meta_asset_names(meta_name, kind,
                             ((asset, sources[asset.source].kind) for asset in existing_assets),
                             len(additions))
    mapping = {asset.name: name for asset, name in zip(additions, names)}
    for asset in additions:
        asset.name = mapping[asset.name]
    return [mapping.get(name, name) for name in cells]


def rectangle_assets(sources, assets, source_index, x0, y0, width, height, palette):
    source = sources[source_index]
    if (width < 1 or height < 1 or x0 < 0 or y0 < 0
            or x0 + width > source.image.width // source.size
            or y0 + height > source.image.height // source.size):
        raise ValueError("Obdélník přesahuje zdrojový obrázek.")
    used = {asset.name.lower() for asset in assets}
    existing = {(a.x, a.y): a for a in assets if a.source == source_index and a.palette == palette}
    additions, cells = [], []
    for y in range(y0, y0 + height):
        for x in range(x0, x0 + width):
            asset = existing.get((x, y))
            if asset is None:
                asset = Asset(next_asset_name(source.kind, used), source_index, x, y, palette)
                additions.append(asset)
            cells.append(asset.name)
    return additions, cells


@dataclass
class Meta:
    name: str
    kind: str
    width: int
    height: int
    cells: list


@dataclass
class Project:
    sources: list = field(default_factory=list)
    assets: list = field(default_factory=list)
    palettes: list = field(default_factory=lambda: [list(DEFAULT_PALETTE) for _ in range(16)])
    metas: list = field(default_factory=list)
    tilemaps: list = field(default_factory=list)
    animations: list = field(default_factory=list)
    masks: list = field(default_factory=list)

    def render_meta(self, meta, palette_override=None):
        size = SIZES[meta.kind]
        result = Image.new("RGBA", (meta.width * size, meta.height * size))
        assets = {asset.name: asset for asset in self.assets}
        for index, name in enumerate(meta.cells):
            if name is None:
                continue
            asset = assets[name]
            source = self.sources[asset.source]
            palette = asset.palette if palette_override is None else palette_override
            image = render_asset_rgba(source.cell(asset.x, asset.y),
                                      self.palettes[palette], source.key)
            result.paste(image, ((index % meta.width) * size, (index // meta.width) * size))
        return result

    def validate(self):
        if len(self.sources) > 256 or len(self.assets) > MAX_ASSETS or len(self.metas) > MAX_METAS:
            raise ValueError("Projekt obsahuje příliš mnoho položek.")
        if len(self.palettes) != 16:
            raise ValueError("Projekt musí obsahovat 16 palet.")
        for palette in self.palettes:
            if len(palette) != 16 or any(
                len(c) != 3 or any(type(v) is not int or not 0 <= v <= 7 for v in c)
                for c in palette
            ):
                raise ValueError("Neplatná paleta RGB333.")
        for source in self.sources:
            if (not isinstance(source.name, str) or not 1 <= len(source.name) <= 256
                    or source.kind not in SIZES or type(source.transparent_key) is not bool):
                raise ValueError("Neplatný zdroj obrázku.")
            if (source.image.width * source.image.height > MAX_PIXELS
                    or source.image.width < source.size or source.image.height < source.size
                    or source.image.width % source.size or source.image.height % source.size):
                raise ValueError(f"{source.name}: rozměry musí být násobkem {source.size}.")
        names = set()
        tile_count = 0
        for asset in self.assets:
            if not isinstance(asset.name, str) or not LABEL.fullmatch(asset.name) or len(asset.name) > 64:
                raise ValueError("Název assetu musí být platný ca65 identifikátor (max. 64 znaků).")
            if asset.name.lower() in names:
                raise ValueError(f"Duplicitní název: {asset.name}")
            names.add(asset.name.lower())
            if (type(asset.source) is not int or not 0 <= asset.source < len(self.sources)
                    or type(asset.palette) is not int or not 0 <= asset.palette < 16
                    or type(asset.x) is not int or type(asset.y) is not int):
                raise ValueError(f"{asset.name}: neplatné údaje.")
            source = self.sources[asset.source]
            source.cell(asset.x, asset.y)
            tile_count += source.kind == "tile"
        if tile_count > 256:
            raise ValueError("Tileset může obsahovat nejvýše 256 dlaždic.")
        generated = {"p65_tileset", "p65_tileset_end", "p65_tile_count"}
        generated.update(f"p65_palette_{i}" for i in range(16))
        for asset in self.assets:
            symbol = f"p65_asset_{asset.name.lower()}"
            symbols = (symbol, f"{symbol}_palette")
            if self.sources[asset.source].kind == "tile":
                symbols += (f"{symbol}_id",)
            for symbol in symbols:
                if symbol in generated:
                    raise ValueError(f"Kolize symbolů ca65: {symbol}")
                generated.add(symbol)
        assets_by_name = {asset.name: asset for asset in self.assets}
        for meta in self.metas:
            if (not isinstance(meta.name, str) or not LABEL.fullmatch(meta.name)
                    or len(meta.name) > 64 or meta.kind not in SIZES
                    or type(meta.width) is not int or type(meta.height) is not int
                    or not 1 <= meta.width <= MAX_META_SIZE or not 1 <= meta.height <= MAX_META_SIZE
                    or meta.width * meta.height > MAX_META_CELLS
                    or not isinstance(meta.cells, list) or len(meta.cells) != meta.width * meta.height):
                raise ValueError("Neplatná definice metaobjektu.")
            for name in meta.cells:
                if name is None:
                    continue
                if not isinstance(name, str) or name not in assets_by_name:
                    raise ValueError(f"{meta.name}: odkaz na neexistující asset.")
                asset = assets_by_name[name]
                if self.sources[asset.source].kind != meta.kind:
                    raise ValueError(f"{meta.name}: nesprávný typ assetu {name}.")
            symbol = f"p65_meta_{meta.name.lower()}"
            if symbol in generated:
                raise ValueError(f"Kolize symbolů ca65: {symbol}")
            generated.add(symbol)
        validate_game(self)

    def dumps(self):
        self.validate()
        sources = []
        for source in self.sources:
            out = BytesIO()
            source.image.save(out, format="PNG")
            sources.append({"name": source.name, "kind": source.kind,
                            "transparent_key": source.transparent_key,
                            "png": base64.b64encode(out.getvalue()).decode("ascii")})
        obj = {"version": 1, "sources": sources,
                           "assets": [vars(a) for a in self.assets],
                           "palettes": self.palettes,
                           "metas": [vars(meta) for meta in self.metas]}
        if self.tilemaps or self.animations or self.masks:
            obj.update(game_fields(self))
            obj["version"] = 2
        text = json.dumps(obj, ensure_ascii=False, indent=2)
        if len(text.encode("utf-8")) > MAX_PROJECT_BYTES:
            raise ValueError("Projekt je příliš velký (maximum 64 MB).")
        return text

    @classmethod
    def loads(cls, text):
        if len(text.encode("utf-8")) > MAX_PROJECT_BYTES:
            raise ValueError("Projekt je příliš velký (maximum 64 MB).")
        try:
            obj = json.loads(text)
            if obj["version"] not in (1, 2) or len(obj["sources"]) > 256 or len(obj["assets"]) > MAX_ASSETS:
                raise ValueError("Nepodporovaný nebo příliš velký projekt.")
            sources = [
                Source(s["name"], s["kind"], decode_image(base64.b64decode(s["png"], validate=True)),
                       s["transparent_key"]) for s in obj["sources"]
            ]
            if len(obj.get("metas", [])) > MAX_METAS:
                raise ValueError("Příliš mnoho metaobjektů.")
            project = cls(sources, [Asset(**a) for a in obj["assets"]], obj["palettes"],
                          [Meta(**m) for m in obj.get("metas", [])],
                          [TileMap(**m) for m in obj.get("tilemaps", [])],
                          [Animation(**m) for m in obj.get("animations", [])],
                          [CollisionMask(**m) for m in obj.get("masks", [])])
            project.validate()
            return project
        except (KeyError, TypeError, IndexError, AttributeError, binascii.Error, json.JSONDecodeError) as exc:
            raise ValueError("Neplatný soubor projektu.") from exc

    def export(self):
        self.validate()
        if not self.assets:
            raise ValueError("Projekt neobsahuje žádné assety.")
        lines = ["; Generated by P65AssetEditor. PicoVGA PGA2350 API A4+.",
                 "; Palette entries are RGB333: LO = G*16+B, HI = R.", ""]
        for index in sorted({asset.palette for asset in self.assets} |
                            {pal for m in self.tilemaps for pal in m.palettes if pal is not None}):
            data = []
            for r, g, b in self.palettes[index]:
                data.extend((g * 16 + b, r))
            lines.extend(_bytes(f"p65_palette_{index}", data))
        tiles = [a for a in self.assets if self.sources[a.source].kind == "tile"]
        lines.append(f"p65_tile_count = {len(tiles)}")
        lines.append("p65_tileset:")
        for index, asset in enumerate(tiles):
            source = self.sources[asset.source]
            symbol = f"p65_asset_{asset.name}"
            lines.extend((f"{symbol}_id = {index}", f"{symbol}_palette = {asset.palette}"))
            lines.extend(_bytes(symbol, pack_image(source.cell(asset.x, asset.y),
                                                   self.palettes[asset.palette], source.key)))
        lines.extend(("p65_tileset_end:", ""))
        for asset in self.assets:
            source = self.sources[asset.source]
            if source.kind == "sprite":
                symbol = f"p65_asset_{asset.name}"
                lines.append(f"{symbol}_palette = {asset.palette}")
                lines.extend(_bytes(symbol, pack_image(source.cell(asset.x, asset.y),
                                                       self.palettes[asset.palette], source.key)))
        for meta in self.metas:
            if not any(meta.cells):
                raise ValueError(f"{meta.name}: metaobjekt neobsahuje žádné assety.")
            lines.extend(_meta_export(meta))
        if any(a.kind == "sprite" for a in self.animations):
            lines.append("p65_game_sprite_ptrs:")
            lines.extend(f"    .word p65_asset_{a.name}" for a in self.assets
                         if self.sources[a.source].kind == "sprite")
            lines.append("")
        if any(a.kind.startswith("meta") for a in self.animations):
            lines.append("p65_game_meta_ptrs:")
            lines.extend(f"    .word p65_meta_{m.name}" for m in self.metas)
            lines.append("")
        for _, symbol, data, _ in game_exports(self):
            lines.extend(_bytes(symbol, data))
        return "\n".join(lines) + "\n"

    def render_sheets(self):
        self.validate()
        sheets = {}
        for kind, size in SIZES.items():
            assets = [a for a in self.assets if self.sources[a.source].kind == kind]
            if not assets:
                continue
            width = min(len(assets), 16)
            height = (len(assets) + width - 1) // width
            sheet = Image.new("RGB", (width * size, height * size), (255, 0, 255))
            for index, asset in enumerate(assets):
                source = self.sources[asset.source]
                image = render_asset(source.cell(asset.x, asset.y), self.palettes[asset.palette], source.key)
                sheet.paste(image, ((index % width) * size, (index // width) * size))
            sheets[kind] = sheet
        return sheets


def _bytes(name, data):
    return [f"{name}:"] + [
        "    .byte " + ", ".join(f"${b:02X}" for b in data[i:i + 16])
        for i in range(0, len(data), 16)
    ] + [""]


def _meta_export(meta):
    symbol = f"p65_meta_{meta.name}"
    lines = [f"{symbol}:", f"    .byte {meta.width}, {meta.height}"]
    for name in meta.cells:
        if meta.kind == "tile":
            lines.append(f"    .byte p65_asset_{name}_id, p65_asset_{name}_palette" if name
                         else "    .byte $00, $FF")
        else:
            lines.extend((f"    .word p65_asset_{name}" if name else "    .word $0000",
                          f"    .byte p65_asset_{name}_palette" if name else "    .byte $FF"))
    lines.append("")
    return lines
