"""Portable game-content model and PicoVGA-compatible binary encodings."""
from dataclasses import dataclass, replace, asdict

from PIL import Image, ImageDraw

MAP_SIZE = 64
MAX_OBJECTS = 64
KINDS = ("tile", "sprite", "metatile", "metasprite")


@dataclass
class TileMap:
    name: str
    width: int
    height: int
    cells: list  # asset name or None, row-major
    palettes: list  # None = asset default; otherwise 0..15
    collision: list  # application-defined 8-bit flags per logical cell


@dataclass
class Animation:
    name: str
    kind: str
    loop: bool
    frames: list  # [asset or meta name, duration in game ticks]


@dataclass
class CollisionMask:
    name: str
    asset: str
    pixels: list  # row-major 0/1; dimensions implied by asset type


def new_map(name, width, height):
    if not all(type(v) is int and 1 <= v <= MAP_SIZE for v in (width, height)):
        raise ValueError("Map dimensions must be 1..64.")
    n = width * height
    return TileMap(name, width, height, [None]*n, [None]*n, [0]*n)


def asset_by_name(project):
    return {a.name: a for a in project.assets}


def asset_kind(project, asset):
    return project.sources[asset.source].kind


def asset_image(project, asset, palette=None):
    from assets import pack_image, render_asset_rgba
    source = project.sources[asset.source]
    image = source.cell(asset.x, asset.y)
    default = project.palettes[asset.palette]
    if palette is None or palette == asset.palette:
        return render_asset_rgba(image, default, source.key)
    # Hardware stores indices packed with the asset's default palette. A map
    # palette override recolors those indices, it does not quantize again.
    colors = project.palettes[palette]
    packed = pack_image(image, default, source.key)
    result = Image.new("RGBA", image.size)
    result.putdata([tuple(v*255//7 for v in colors[index])+(255,) if index else (0,0,0,0)
                    for byte in packed for index in (byte>>4,byte&15)])
    return result


def make_mask(project, name, asset, mode="alpha"):
    image = asset_image(project, asset)
    if mode == "alpha":
        pixels = [int(p[3] >= 128) for p in image.getdata()]
    elif mode in ("full", "empty"):
        pixels = [int(mode == "full")] * (image.width * image.height)
    else:
        raise ValueError("Unknown mask mode")
    return CollisionMask(name, asset.name, pixels)


def check_name(name):
    from assets import LABEL
    if not isinstance(name, str) or not LABEL.fullmatch(name) or len(name) > 64:
        raise ValueError("Invalid game object name (ca65 identifier, max. 64).")


def validate_game(project):
    assets = asset_by_name(project)
    metas = {m.name: m for m in project.metas}
    symbols = set()
    for collection in (project.tilemaps, project.animations, project.masks):
        if not isinstance(collection, list) or len(collection) > MAX_OBJECTS:
            raise ValueError("Too many game objects (max. 64 of each type).")
        names = set()
        for item in collection:
            check_name(item.name)
            if item.name.casefold() in names:
                raise ValueError(f"Duplicate game object: {item.name}")
            names.add(item.name.casefold())
    for m in project.tilemaps:
        if not all(type(v) is int and 1 <= v <= MAP_SIZE for v in (m.width, m.height)):
            raise ValueError("Map dimensions must be 1..64.")
        if any(not isinstance(v, list) or len(v) != m.width*m.height for v in (m.cells, m.palettes, m.collision)):
            raise ValueError(f"{m.name}: invalid map cell count.")
        for name, palette, flags in zip(m.cells, m.palettes, m.collision):
            if name is not None and (not isinstance(name, str) or name not in assets or asset_kind(project, assets[name]) != "tile"):
                raise ValueError(f"{m.name}: map cells must refer to tiles.")
            if palette is not None and (name is None or type(palette) is not int or not 0 <= palette <= 15):
                raise ValueError(f"{m.name}: invalid palette override.")
            if type(flags) is not int or not 0 <= flags <= 255:
                raise ValueError(f"{m.name}: collision flags must be 0..255.")
    for anim in project.animations:
        if anim.kind not in KINDS or type(anim.loop) is not bool or not isinstance(anim.frames, list) or not 1 <= len(anim.frames) <= 255:
            raise ValueError(f"{anim.name}: invalid animation.")
        for frame in anim.frames:
            if not isinstance(frame, list) or len(frame) != 2:
                raise ValueError("Frame must contain name and duration.")
            name, duration = frame
            if not isinstance(name, str) or type(duration) is not int or not 1 <= duration <= 65535:
                raise ValueError("Frame duration must be 1..65535 ticks.")
            if anim.kind.startswith("meta"):
                valid = name in metas and "meta"+metas[name].kind == anim.kind
            else:
                valid = name in assets and asset_kind(project, assets[name]) == anim.kind
            if not valid:
                raise ValueError(f"{anim.name}: invalid {anim.kind} frame {name}.")
    for mask in project.masks:
        if not isinstance(mask.asset, str) or mask.asset not in assets:
            raise ValueError(f"{mask.name}: missing mask asset.")
        size = project.sources[assets[mask.asset].source].size
        if not isinstance(mask.pixels, list) or len(mask.pixels) != size*size or any(type(v) is not int or v not in (0, 1) for v in mask.pixels):
            raise ValueError(f"{mask.name}: invalid collision mask.")
    for prefix, collection in (("p65_map_", project.tilemaps), ("p65_map_collision_", project.tilemaps),
                               ("p65_anim_", project.animations), ("p65_mask_", project.masks)):
        for item in collection:
            symbol = prefix + item.name.lower()
            if symbol in symbols:
                raise ValueError(f"Game export symbol collision: {symbol}")
            symbols.add(symbol)


def game_fields(project):
    return {key: [asdict(item) for item in getattr(project, key)]
            for key in ("tilemaps", "animations", "masks")}


def referenced_assets(project):
    return ({n for m in project.tilemaps for n in m.cells if n is not None}
            | {f[0] for a in project.animations if not a.kind.startswith("meta") for f in a.frames}
            | {m.asset for m in project.masks})


def referenced_metas(project):
    return {f[0] for a in project.animations if a.kind.startswith("meta") for f in a.frames}


def remap_refs(project, mapping, *, meta=False):
    """Update references simultaneously (supports swaps). Return a staged project."""
    if meta:
        return replace(project, animations=[replace(a, frames=[[mapping.get(n, n), d] for n, d in a.frames])
                                           if a.kind.startswith("meta") else a for a in project.animations])
    return replace(project,
                   tilemaps=[replace(m, cells=[mapping.get(n, n) for n in m.cells]) for m in project.tilemaps],
                   animations=[replace(a, frames=[[mapping.get(n, n), d] for n, d in a.frames])
                               if not a.kind.startswith("meta") else a for a in project.animations],
                   masks=[replace(m, asset=mapping.get(m.asset, m.asset)) for m in project.masks])


def map_set(m, x, y, name, palette=None):
    i = cell_index(m, x, y)
    m.cells[i], m.palettes[i] = name, palette


def cell_index(m, x, y):
    if not (0 <= x < m.width and 0 <= y < m.height):
        raise ValueError("Cell outside map.")
    return y*m.width+x


def stamp_meta(project, m, meta, x, y):
    if meta.kind != "tile" or x < 0 or y < 0 or x+meta.width > m.width or y+meta.height > m.height:
        raise ValueError("Metatile does not fit the map.")
    # Empty cells of the stamp leave the destination unchanged.
    for i, name in enumerate(meta.cells):
        if name is not None:
            map_set(m, x+i%meta.width, y+i//meta.width, name)


def render_map(project, m, collision=False):
    result = Image.new("RGBA", (m.width*8, m.height*8))
    assets = asset_by_name(project)
    cache = {}
    for i, (name, pal) in enumerate(zip(m.cells, m.palettes)):
        if name is not None:
            key = (name, pal)
            if key not in cache:
                cache[key] = asset_image(project, assets[name], pal)
            result.paste(cache[key], ((i%m.width)*8, (i//m.width)*8))
    if collision:
        overlay = Image.new("RGBA", result.size)
        draw = ImageDraw.Draw(overlay)
        for i, flags in enumerate(m.collision):
            if flags:
                x, y = (i%m.width)*8, (i//m.width)*8
                draw.rectangle((x,y,x+7,y+7), fill=(255,50,45,105), outline=(255,60,30,255))
        result = Image.alpha_composite(result, overlay)
    return result


def frame_image(project, anim, i):
    name = anim.frames[i][0]
    if anim.kind.startswith("meta"):
        return project.render_meta(next(m for m in project.metas if m.name == name))
    return asset_image(project, asset_by_name(project)[name])


def render_mask(project, mask):
    result = asset_image(project, asset_by_name(project)[mask.asset])
    overlay = Image.new("RGBA", result.size)
    overlay.putdata([(255, 50, 45, 160) if v else (0,0,0,0) for v in mask.pixels])
    return Image.alpha_composite(result, overlay)


def mask_bytes(mask):
    return bytes(sum(mask.pixels[i+b] << (7-b) for b in range(8)) for i in range(0,len(mask.pixels),8))


def game_exports(project):
    """Return records (filename, symbol, data, metadata). Native maps are 64x64."""
    assets = asset_by_name(project)
    tiles = [a for a in project.assets if asset_kind(project,a) == "tile"]
    sprites = [a for a in project.assets if asset_kind(project,a) == "sprite"]
    ids = {a.name:i for i,a in enumerate(tiles)}
    sprite_ids = {a.name:i for i,a in enumerate(sprites)}
    meta_ids = {m.name:i for i,m in enumerate(project.metas)}
    blank = None
    if project.tilemaps:
        # Empty map entries must really be transparent, not arbitrary tile ID zero.
        blank = next((a for a in tiles if not asset_image(project,a).getchannel("A").getbbox()), None)
    records = []
    for m in project.tilemaps:
        data, flags = bytearray(), bytearray()
        for y in range(MAP_SIZE):
            for x in range(MAP_SIZE):
                i = y*m.width+x if x<m.width and y<m.height else None
                name = m.cells[i] if i is not None else None
                palette = m.palettes[i] if i is not None else None
                if name is None:
                    if blank is None:
                        raise ValueError(f"{m.name}: add a fully transparent tile for empty/padding cells.")
                    asset = blank
                else:
                    asset = assets[name]
                data.extend((ids[asset.name], asset.palette if palette is None else palette))
                flags.append(m.collision[i] if i is not None else 0)
        records.extend(((f"map_{m.name}.bin", f"p65_map_{m.name}", bytes(data),
                         {"kind":"map", "name":m.name, "width":m.width, "height":m.height, "stride":64}),
                        (f"map_collision_{m.name}.bin", f"p65_map_collision_{m.name}", bytes(flags),
                         {"kind":"map_collision", "name":m.name, "stride":64})))
    for anim in project.animations:
        data = bytearray((KINDS.index(anim.kind), int(anim.loop), len(anim.frames)))
        indexes = meta_ids if anim.kind.startswith("meta") else ids if anim.kind == "tile" else sprite_ids
        for name, duration in anim.frames:
            data.extend(indexes[name].to_bytes(2,"little"))
            data.append(255 if anim.kind.startswith("meta") else assets[name].palette)
            data.extend(duration.to_bytes(2,"little"))
        records.append((f"anim_{anim.name}.bin", f"p65_anim_{anim.name}", bytes(data),
                        {"kind":"animation", "name":anim.name, "frame_kind":anim.kind}))
    for mask in project.masks:
        size = project.sources[assets[mask.asset].source].size
        records.append((f"mask_{mask.name}.bin", f"p65_mask_{mask.name}", mask_bytes(mask),
                        {"kind":"mask", "name":mask.name, "asset":mask.asset, "width":size, "height":size}))
    return records
