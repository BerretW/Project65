"""Shared, display-independent project persistence and export."""
import hashlib
from io import BytesIO
import json
import os
from pathlib import Path
import tempfile

from assets import MAX_PROJECT_BYTES, Project, pack_image
from game_data import game_fields, game_exports


def read_limited(path, limit):
    with Path(path).open("rb") as stream:
        data = stream.read(limit + 1)
    if len(data) > limit:
        raise ValueError(f"{path}: file exceeds {limit} bytes")
    return data


def load_project(path):
    data = read_limited(path, MAX_PROJECT_BYTES)
    return Project.loads(data.decode("utf-8")), hashlib.sha256(data).hexdigest()


def atomic_write(path, data, *, overwrite=True):
    path = Path(path)
    fd, temp = tempfile.mkstemp(prefix=".p65-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        if overwrite:
            os.replace(temp, path)
        else:
            # Atomically refuse an existing destination, including a symlink.
            os.link(temp, path)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


def save_project(project, path, *, expected=None, create=False):
    data = project.dumps().encode("utf-8")
    if expected is not None:
        actual = hashlib.sha256(read_limited(path, MAX_PROJECT_BYTES)).hexdigest()
        if actual != expected:
            raise ValueError("Project changed on disk; reopen it before saving.")
    atomic_write(path, data, overwrite=not create)
    return hashlib.sha256(data).hexdigest()


def manifest(project):
    project.validate()
    groups = {"tile": 0, "sprite": 0}
    assets = []
    for asset in project.assets:
        source = project.sources[asset.source]
        index = groups[source.kind]
        size = source.size ** 2 // 2
        assets.append({**vars(asset), "kind": source.kind, "index": index,
                       "offset": index * size, "bytes": size,
                       "file": "tiles.bin" if source.kind == "tile" else "sprites.bin",
                       "symbol": f"p65_asset_{asset.name}"})
        groups[source.kind] += 1
    result = {"version": 1, "sources": [
        {"index": i, "name": s.name, "kind": s.kind, "width": s.image.width,
         "height": s.image.height, "transparent_key": s.transparent_key}
        for i, s in enumerate(project.sources)], "assets": assets,
        "palettes": project.palettes, "metas": [vars(m) for m in project.metas],
        "counts": groups}
    if project.tilemaps or project.animations or project.masks:
        result.update(game_fields(project))
        result["version"] = 2
    return result


def export_bundle(project, directory, *, force=False, protected=None):
    """Export legacy assembly plus raw buffers and a versioned JSON index."""
    directory = Path(directory)
    buffers = {"tile": bytearray(), "sprite": bytearray()}
    data = {"assets.inc65": project.export().encode("ascii"),
            "palettes.bin": bytes(v for p in project.palettes for r, g, b in p for v in (g * 16 + b, r))}
    for asset in project.assets:
        source = project.sources[asset.source]
        buffers[source.kind].extend(pack_image(source.cell(asset.x, asset.y),
                                               project.palettes[asset.palette], source.key))
    data.update({"tiles.bin": bytes(buffers["tile"]), "sprites.bin": bytes(buffers["sprite"])})
    for kind, sheet in project.render_sheets().items():
        stream = BytesIO()
        sheet.save(stream, format="BMP")
        data["assets_tileset.bmp" if kind == "tile" else "assets_sprites.bmp"] = stream.getvalue()
    index = manifest(project)
    game_files = []
    for filename, symbol, content, metadata in game_exports(project):
        data[filename] = content
        game_files.append({**metadata, "file": filename, "symbol": symbol, "bytes": len(content)})
    if game_files:
        index["game_files"] = game_files
    data["manifest.json"] = (json.dumps(index, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    paths = [directory / name for name in data]
    if protected is not None and any(p.resolve() == Path(protected).resolve() for p in paths):
        raise ValueError("Export would overwrite the project.")
    for path in paths:
        if path.is_symlink() or (path.exists() and (not force or not path.is_file())):
            raise ValueError(f"Destination already exists: {path}")
    directory.mkdir(parents=True, exist_ok=True)
    for path, content in zip(paths, data.values()):
        atomic_write(path, content, overwrite=force)
    return [str(p) for p in paths]
