"""Headless P65 Asset Editor. Run with --help; output is JSON."""
import argparse
from io import BytesIO
import json
from pathlib import Path
import sys

from PIL import Image

from assets import (Asset, Meta, Project, Source, SIZES, MAX_IMAGE_BYTES, MAX_META_CELLS,
                    MAX_ASSETS, auto_palette, decode_image, name_new_meta_assets,
                    rectangle_assets, render_asset_rgba)
from game_data import (Animation, KINDS, new_map, map_set, cell_index, stamp_meta, make_mask,
                       render_map, render_mask, frame_image, referenced_assets, referenced_metas, remap_refs)
from project_io import atomic_write, export_bundle, load_project, manifest, read_limited, save_project


def number(low, high):
    def parse(value):
        try:
            n = int(value)
        except ValueError:
            raise argparse.ArgumentTypeError("expected integer") from None
        if not low <= n <= high:
            raise argparse.ArgumentTypeError(f"expected {low}..{high}")
        return n
    return parse


def named(items, name):
    matches = [item for item in items if item.name.casefold() == name.casefold()]
    if len(matches) != 1:
        raise ValueError(f"Unknown or ambiguous name: {name}")
    return matches[0]


def source_index(project, value):
    if value.isdecimal() and int(value) < len(project.sources):
        return int(value)
    return project.sources.index(named(project.sources, value))


def add_rectangle(project, index, x, y, width, height, palette, name=None, meta=None):
    if width * height > MAX_ASSETS or (meta and width * height > MAX_META_CELLS):
        raise ValueError("Too many cells")
    additions, cells = rectangle_assets(project.sources, project.assets, index, x, y, width, height, palette)
    if name:
        if width * height != 1 or len(additions) != 1:
            raise ValueError("--name requires one new cell; use rename for existing assets")
        additions[0].name = name
        cells = [name]
    if meta:
        kind = project.sources[index].kind
        cells = name_new_meta_assets(meta, kind, additions, cells, project.assets, project.sources)
        project.metas.append(Meta(meta, kind, width, height, cells))
    project.assets.extend(additions)
    return cells


def update_refs(project, mapping, *, meta=False):
    changed = remap_refs(project, mapping, meta=meta)
    project.tilemaps, project.animations, project.masks = changed.tilemaps, changed.animations, changed.masks


def game_edit(project, a):
    cmd = a.command
    if cmd == "map-create":
        project.tilemaps.append(new_map(a.name, a.width, a.height))
    elif cmd.startswith("map-"):
        m = named(project.tilemaps, a.map)
        if cmd == "map-remove":
            project.tilemaps.remove(m)
        elif cmd == "map-rename":
            m.name = a.name
        elif cmd == "map-stamp":
            stamp_meta(project, m, named(project.metas, a.meta), a.x, a.y)
        elif cmd == "map-collision":
            m.collision[cell_index(m,a.x,a.y)] = a.flags
        elif cmd in ("map-set", "map-fill"):
            name = None if a.asset == "-" else named(project.assets, a.asset).name
            if cmd == "map-set":
                map_set(m,a.x,a.y,name,a.palette)
            else:
                m.cells = [name]*len(m.cells)
                m.palettes = [a.palette]*len(m.cells)
    elif cmd == "anim-create":
        items = project.metas if a.kind.startswith("meta") else project.assets
        project.animations.append(Animation(a.name,a.kind,not a.once,[[named(items,a.frame).name,a.ticks]]))
    elif cmd.startswith("anim-"):
        anim = named(project.animations,a.anim)
        if cmd == "anim-remove":
            project.animations.remove(anim)
        elif cmd == "anim-rename":
            anim.name = a.name
        elif cmd == "anim-loop":
            anim.loop = a.mode == "loop"
        elif cmd == "anim-drop":
            if a.index >= len(anim.frames):
                raise ValueError("Frame index outside animation")
            anim.frames.pop(a.index)
        elif cmd in ("anim-add","anim-set"):
            items = project.metas if anim.kind.startswith("meta") else project.assets
            frame = [named(items,a.frame).name,a.ticks]
            if cmd == "anim-add":
                anim.frames.append(frame)
            else:
                if a.index >= len(anim.frames):
                    raise ValueError("Frame index outside animation")
                anim.frames[a.index] = frame
    elif cmd == "mask-create":
        project.masks.append(make_mask(project,a.name,named(project.assets,a.asset),a.mode))
    elif cmd.startswith("mask-"):
        mask = named(project.masks,a.mask)
        if cmd == "mask-remove":
            project.masks.remove(mask)
        elif cmd == "mask-rename":
            mask.name = a.name
        elif cmd == "mask-set":
            asset = named(project.assets,mask.asset)
            size = project.sources[asset.source].size
            if a.x >= size or a.y >= size:
                raise ValueError("Pixel outside mask")
            mask.pixels[a.y*size+a.x] = a.value
        elif cmd == "mask-reset":
            mask.pixels = make_mask(project, mask.name, named(project.assets,mask.asset),a.mode).pixels
    else:
        raise ValueError(f"Unknown game command: {cmd}")
    return {}


def edit(project, a):
    cmd = a.command
    if cmd.startswith(("map-", "anim-", "mask-")):
        return game_edit(project,a)
    if cmd == "import":
        image = decode_image(read_limited(a.image, MAX_IMAGE_BYTES))
        source = Source(a.name or Path(a.image).stem, a.kind, image, a.key)
        project.sources.append(source)
        project.validate()
        if a.auto_palette:
            project.palettes[a.palette] = auto_palette(image, source.key)
        index = len(project.sources) - 1
        if a.all:
            add_rectangle(project, index, 0, 0, image.width // source.size,
                          image.height // source.size, a.palette)
        return {"source": index}
    if cmd == "add":
        return {"cells": add_rectangle(project, source_index(project, a.source), a.x, a.y,
                                       a.width, a.height, a.palette, a.name, a.meta)}
    if cmd == "new-asset":
        size = SIZES[a.kind]
        project.sources.append(Source(a.name, a.kind, Image.new("RGBA", (size, size))))
        project.assets.append(Asset(a.name, len(project.sources)-1, 0, 0, a.palette))
    elif cmd in ("rename", "remove", "assign", "paint", "move", "replace"):
        asset = named(project.assets, a.asset)
        if cmd == "rename":
            for meta in project.metas:
                meta.cells = [a.name if n == asset.name else n for n in meta.cells]
            update_refs(project, {asset.name:a.name})
            asset.name = a.name
        elif cmd == "remove":
            if asset.name in referenced_assets(project):
                raise ValueError("Asset used by map, animation or mask; remove those references first")
            if any(asset.name in m.cells for m in project.metas) and not a.detach:
                raise ValueError("Asset is referenced by a meta; use --detach to clear those cells")
            for meta in project.metas:
                meta.cells = [None if n == asset.name else n for n in meta.cells]
            project.assets.remove(asset)
        elif cmd == "assign":
            asset.palette = a.palette
        elif cmd == "move":
            if a.index >= len(project.assets):
                raise ValueError("Index outside asset list")
            project.assets.remove(asset)
            project.assets.insert(a.index, asset)
        else:
            source = project.sources[asset.source]
            if cmd == "replace":
                image = decode_image(read_limited(a.image, MAX_IMAGE_BYTES))
                if image.size != (source.size, source.size):
                    raise ValueError(f"Replacement must be {source.size}x{source.size}")
            elif a.x >= source.size or a.y >= source.size:
                raise ValueError("Pixel outside asset")
            if source.key is not None:
                key = source.key
                source.image.putdata([(0, 0, 0, 0) if px[:3] == key else px
                                      for px in source.image.getdata()])
                source.transparent_key = False
            if cmd == "replace":
                source.image.paste(image, (asset.x * source.size, asset.y * source.size))
            else:
                rgb = project.palettes[asset.palette][a.color]
                pixel = tuple(v * 255 // 7 for v in rgb) + (255,) if a.color else (0, 0, 0, 0)
                source.image.putpixel((asset.x * source.size + a.x, asset.y * source.size + a.y), pixel)
            return {"affected": [b.name for b in project.assets
                                 if (b.source, b.x, b.y) == (asset.source, asset.x, asset.y)]}
    elif cmd == "source-remove":
        index = source_index(project, a.source)
        if any(b.source == index for b in project.assets):
            raise ValueError("Source still has assets")
        project.sources.pop(index)
        for asset in project.assets:
            if asset.source > index:
                asset.source -= 1
    elif cmd == "palette-set":
        project.palettes[a.palette][a.color] = [a.r, a.g, a.b]
    elif cmd == "palette-auto":
        source = project.sources[source_index(project, a.source)]
        image = source.image
        if a.rect:
            x, y, w, h = a.rect
            if x < 0 or y < 0 or w < 1 or h < 1 or x+w > image.width//source.size or y+h > image.height//source.size:
                raise ValueError("Rectangle outside source")
            image = image.crop(tuple(v * source.size for v in (x, y, x+w, y+h)))
        project.palettes[a.palette] = auto_palette(image, source.key)
    elif cmd == "meta-create":
        if a.width*a.height > MAX_META_CELLS:
            raise ValueError("Too many meta cells")
        cells = [None if n == "-" else named(project.assets, n).name for n in a.cells]
        project.metas.append(Meta(a.name, a.kind, a.width, a.height, cells or [None]*(a.width*a.height)))
    elif cmd in ("meta-set", "meta-rename", "meta-remove"):
        meta = named(project.metas, a.meta)
        if cmd == "meta-set":
            if a.x >= meta.width or a.y >= meta.height:
                raise ValueError("Cell outside meta")
            meta.cells[a.y*meta.width + a.x] = None if a.asset == "-" else named(project.assets, a.asset).name
        elif cmd == "meta-rename":
            update_refs(project, {meta.name:a.name}, meta=True)
            meta.name = a.name
        else:
            if meta.name in referenced_metas(project):
                raise ValueError("Meta used by animation")
            project.metas.remove(meta)
    else:
        raise ValueError(f"Not a mutation: {cmd}")
    return {}


def parser():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("-p", "--project", required=True, type=Path)
    sub = p.add_subparsers(dest="command", required=True)
    def command(name, help):
        return sub.add_parser(name, help=help)
    def kind(c):
        c.add_argument("--kind", choices=SIZES, default="tile")
    pal = number(0, 15)
    coord = number(0, 1048575)
    positive = number(1, 1048576)
    def palette(c):
        c.add_argument("--palette", type=pal, default=0)
    for n, h in [("init", "Create empty project"), ("info", "List assets, palettes, sources and metas"),
                 ("list", "Alias for info"), ("validate", "Validate project")]:
        command(n, h)
    c = command("import", "Import PNG/BMP; optionally add every cell")
    c.add_argument("image"); c.add_argument("--name"); kind(c); palette(c)
    for flag in ("key", "all", "auto-palette"):
        c.add_argument("--"+flag, action="store_true")
    c = command("add", "Add source cells (source index or name)")
    c.add_argument("source"); c.add_argument("x", type=coord); c.add_argument("y", type=coord)
    c.add_argument("--width", type=positive, default=1); c.add_argument("--height", type=positive, default=1)
    g = c.add_mutually_exclusive_group(); g.add_argument("--name"); g.add_argument("--meta"); palette(c)
    c = command("new-asset", "Create blank tile/sprite"); c.add_argument("name"); kind(c); palette(c)
    c = command("rename", "Rename asset and its references"); c.add_argument("asset"); c.add_argument("name")
    c = command("remove", "Remove asset"); c.add_argument("asset"); c.add_argument("--detach", action="store_true")
    c = command("assign", "Assign palette to asset"); c.add_argument("asset"); c.add_argument("palette", type=pal)
    c = command("move", "Move asset to absolute zero-based list index (changes tile IDs)")
    c.add_argument("asset"); c.add_argument("index", type=coord)
    c = command("paint", "Paint source pixel; shared cells are updated")
    c.add_argument("asset"); c.add_argument("x", type=coord); c.add_argument("y", type=coord); c.add_argument("color", type=pal)
    c = command("replace", "Replace source cell with same-size PNG/BMP"); c.add_argument("asset"); c.add_argument("image")
    c = command("source-remove", "Remove unused source"); c.add_argument("source")
    c = command("palette-set", "Set RGB333 palette entry"); c.add_argument("palette", type=pal); c.add_argument("color", type=pal)
    for ch in "rgb": c.add_argument(ch, type=number(0,7))
    c = command("palette-auto", "Generate palette from source or cell rectangle")
    c.add_argument("palette", type=pal); c.add_argument("source"); c.add_argument("--rect", type=int, nargs=4)
    c = command("meta-create", "Create meta from row-major asset names (- for empty)")
    c.add_argument("name"); c.add_argument("width", type=number(1,255)); c.add_argument("height", type=number(1,255))
    c.add_argument("cells", nargs="*"); kind(c)
    c = command("meta-set", "Set meta cell (- clears)"); c.add_argument("meta")
    c.add_argument("x", type=coord); c.add_argument("y", type=coord); c.add_argument("asset")
    c = command("meta-rename", "Rename meta"); c.add_argument("meta"); c.add_argument("name")
    c = command("meta-remove", "Remove meta, retain its assets"); c.add_argument("meta")
    c = command("map-create", "Create map (1..64 cells per axis)")
    c.add_argument("name"); c.add_argument("width",type=number(1,64)); c.add_argument("height",type=number(1,64))
    for n in ("map-set","map-fill"):
        c = command(n,"Paint tile or - for empty; optional palette override")
        c.add_argument("map")
        if n == "map-set":
            c.add_argument("x",type=coord); c.add_argument("y",type=coord)
        c.add_argument("asset"); c.add_argument("--palette",type=pal)
    c = command("map-stamp","Stamp a metatile"); c.add_argument("map")
    c.add_argument("x",type=coord); c.add_argument("y",type=coord); c.add_argument("meta")
    c = command("map-collision","Set byte-sized flags on a map cell")
    c.add_argument("map"); c.add_argument("x",type=coord); c.add_argument("y",type=coord); c.add_argument("flags",type=number(0,255))
    c = command("anim-create","Create animation with first frame")
    c.add_argument("name"); c.add_argument("kind",choices=KINDS); c.add_argument("frame")
    c.add_argument("ticks",type=number(1,65535)); c.add_argument("--once",action="store_true")
    for n in ("anim-add","anim-set"):
        c = command(n,"Append or replace animation frame")
        c.add_argument("anim")
        if n == "anim-set":
            c.add_argument("index",type=coord)
        c.add_argument("frame"); c.add_argument("ticks",type=number(1,65535))
    c = command("anim-drop","Delete frame"); c.add_argument("anim"); c.add_argument("index",type=coord)
    c = command("anim-loop","Change loop mode"); c.add_argument("anim"); c.add_argument("mode",choices=("loop","once"))
    c = command("mask-create","Create pixel collision mask")
    c.add_argument("name"); c.add_argument("asset"); c.add_argument("--mode",choices=("alpha","full","empty"),default="alpha")
    c = command("mask-reset","Regenerate collision mask"); c.add_argument("mask")
    c.add_argument("mode",choices=("alpha","full","empty"))
    c = command("mask-set","Set a collision pixel")
    c.add_argument("mask"); c.add_argument("x",type=coord); c.add_argument("y",type=coord); c.add_argument("value",type=number(0,1))
    for prefix in ("map","anim","mask"):
        c = command(prefix+"-remove","Delete game object"); c.add_argument(prefix)
        c = command(prefix+"-rename","Rename game object"); c.add_argument(prefix); c.add_argument("name")
    c = command("export", "Export assembly, binary buffers, BMP sheets and manifest")
    c.add_argument("directory"); c.add_argument("--force", action="store_true")
    c = command("render", "Render asset or meta as PNG")
    c.add_argument("name"); c.add_argument("output")
    mode = c.add_mutually_exclusive_group()
    for flag in ("meta","map","mask","anim"):
        mode.add_argument("--"+flag,action="store_true")
    c.add_argument("--frame",type=coord,default=0); c.add_argument("--collision",action="store_true")
    c.add_argument("--scale", type=number(1,16), default=1); c.add_argument("--force", action="store_true")
    c = command("batch", "Apply JSON arrays of mutation arguments in one save"); c.add_argument("file")
    return p


def run(a, p):
    if a.command == "init":
        save_project(Project(), a.project, create=True)
        return {}
    project, digest = load_project(a.project)
    if a.command in ("info", "list"):
        return manifest(project)
    if a.command == "validate":
        return {"valid": True}
    if a.command == "export":
        return {"files": export_bundle(project, a.directory, force=a.force, protected=a.project)}
    if a.command == "render":
        if a.map:
            image = render_map(project,named(project.tilemaps,a.name),collision=a.collision)
        elif a.mask:
            image = render_mask(project,named(project.masks,a.name))
        elif a.anim:
            anim = named(project.animations,a.name)
            if a.frame >= len(anim.frames):
                raise ValueError("Frame index outside animation")
            image = frame_image(project,anim,a.frame)
        elif a.meta:
            image = project.render_meta(named(project.metas, a.name))
        else:
            asset = named(project.assets, a.name)
            source = project.sources[asset.source]
            image = render_asset_rgba(source.cell(asset.x, asset.y), project.palettes[asset.palette], source.key)
        if image.width * image.height * a.scale**2 > 16777216:
            raise ValueError("Scaled preview too large")
        if Path(a.output).resolve() == a.project.resolve():
            raise ValueError("Render would overwrite project")
        stream = BytesIO()
        image.resize((image.width*a.scale, image.height*a.scale), Image.Resampling.NEAREST).save(stream, format="PNG")
        atomic_write(a.output, stream.getvalue(), overwrite=a.force)
        return {"file": a.output}
    if a.command == "batch":
        commands = json.loads(read_limited(a.file, 16*1024*1024))
        if not isinstance(commands, list) or not all(isinstance(c, list) and c and all(isinstance(v, str) for v in c) for c in commands):
            raise ValueError("Batch must be a JSON array of nonempty arrays of strings")
        results = []
        for args in commands:
            parsed = p.parse_args(["-p", str(a.project), *args])
            results.append(edit(project, parsed))
            project.validate()
        result = {"results": results}
    else:
        result = edit(project, a)
    save_project(project, a.project, expected=digest)
    return result


def main():
    p = parser()
    a = p.parse_args()
    try:
        result = run(a, p)
        print(json.dumps({"ok": True, **result}, ensure_ascii=True))
    except (OSError, ValueError, UnicodeError) as exc:
        print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=True), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
