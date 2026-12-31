#!/usr/bin/env python3
"""Generate offline interactive BOMs from the repository's EAGLE boards."""
import argparse
import html
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from urllib.parse import quote
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
TITLE = 'Project65'
ACTIVE_ROOTS = ['hardware']
ARCHIVED_BOARDS = ['archive/P65 Ver/V11/ExRam_v1.brd', 'archive/P65 Ver/V9/SBC_FD_v1.brd','archive/11_1_1/Eagle/SBC_65C02_IRQ_BigBoard_v11-1-1.brd']


def discover(root=ROOT):
    active = sorted({p.relative_to(root) for directory in ACTIVE_ROOTS
                     for p in (root / directory).rglob("*.brd") if p.is_file()})
    archive = [Path(p) for p in ARCHIVED_BOARDS]
    return [(p, False) for p in active] + [(p, True) for p in archive]


def resolve_libraries(tree):
    """Disambiguate EAGLE libraries sharing a name using their library URN.

    iBOM 2.8.1 otherwise picks the first matching package. Only the temporary
    export copy is changed, not the board, footprint name, or geometry.
    """
    board = tree.find("./drawing/board")
    libraries = board.findall("./libraries/library")
    names = {lib.get("name") for lib in libraries}
    changed = False
    for name in sorted(names):
        matches = [lib for lib in libraries if lib.get("name") == name]
        if len(matches) < 2:
            continue
        elements = [el for el in board.findall("./elements/element")
                    if el.get("library") == name]
        for el in elements:
            candidates = [lib for lib in matches if lib.get("urn") == el.get("library_urn")
                          and any(pkg.get("name") == el.get("package")
                                  for pkg in lib.findall("./packages/package"))]
            if len(candidates) != 1:
                raise ValueError(f"Ambiguous EAGLE library/package for {el.get('name')}: {name}")
            el.set("library", f"{name}__ibom_{matches.index(candidates[0])}")
        for i, lib in enumerate(matches):
            renamed = f"{name}__ibom_{i}"
            if renamed in names:
                raise ValueError(f"EAGLE library name collision: {renamed}")
            lib.set("name", renamed)
        changed = True
    return changed


def generate(board, out, root=ROOT):
    source = root / board
    # Old binary EAGLE boards must first be saved as XML in EAGLE 6+.
    tree = ET.parse(source)
    if tree.find("./drawing/board") is None:
        raise ValueError(f"Not an EAGLE XML board: {board}")
    destination = out / board.with_suffix(".html")
    destination.parent.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, INTERACTIVE_HTML_BOM_CLI_MODE="1",
               INTERACTIVE_HTML_BOM_NO_DISPLAY="1")
    with tempfile.TemporaryDirectory() as temporary:
        target = Path(temporary)
        input_board = source
        if resolve_libraries(tree):
            input_board = target / source.name
            tree.write(input_board, encoding="utf-8", xml_declaration=True)
            print(f"Resolved duplicate EAGLE library names in temporary copy: {board}", flush=True)
        subprocess.run([sys.executable, "-m", "InteractiveHtmlBom.generate_interactive_bom",
                        str(input_board), "--no-browser", "--include-tracks", "--include-nets",
                        "--highlight-pin1", "selected", "--dest-dir", str(target),
                        "--name-format", "%f"], env=env, check=True)
        rendered = target / (source.stem + ".html")
        data = rendered.read_bytes()
        if len(data) < 1000 or b"<html" not in data.lower():
            raise RuntimeError(f"Incomplete iBOM output for {board}")
        destination.write_bytes(data)
    return destination.relative_to(out)


def index(out, results):
    sections = []
    for archived, heading in [(False, "Active hardware"), (True, "Archived reference boards")]:
        rows = []
        for board, is_archive, rendered in results:
            if is_archive == archived:
                url = quote(rendered.as_posix(), safe="/")
                rows.append(f'<li><a href="{url}">{html.escape(board.as_posix())}</a> '
                            f'<a download href="{url}">Download HTML</a></li>')
        if rows:
            sections.append(f"<h2>{heading}</h2><ul>{''.join(rows)}</ul>")
    (out / "index.html").write_text(f'''<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{TITLE} – Interactive BOM</title>
<style>body{{font:16px/1.6 system-ui,sans-serif;max-width:900px;margin:40px auto;padding:0 20px}}li{{margin:12px 0;overflow-wrap:anywhere}}li a+ a{{margin-left:12px;font-size:.85em}}@media(prefers-color-scheme:dark){{body{{background:#171717;color:#eee}}a{{color:#8fbcff}}}}</style>
<h1>{TITLE} – Interactive BOM</h1><p>Choose an EAGLE board to inspect its components, pads and nets. Each HTML file works offline.</p>
<p>Verify the board revision and unpopulated/alternative parts against the schematic before ordering or assembly. Archived boards are references, not current production revisions.</p>
{''.join(sections)}<p>Generated with <a href="https://github.com/openscopeproject/InteractiveHtmlBom">InteractiveHtmlBom</a> (MIT).</p></html>
''', encoding="utf-8")
    (out / ".nojekyll").touch()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "output" / "ibom")
    parser.add_argument("--active-only", action="store_true", help="Omit archived reference boards")
    parser.add_argument("--list", action="store_true", help="List board paths without generating")
    args = parser.parse_args()
    boards = [(p, a) for p, a in discover() if not (args.active_only and a)]
    if not boards:
        parser.error("No boards found")
    if args.list:
        for board, archived in boards:
            print(f"{'archive' if archived else 'active'}: {board.as_posix()}")
        return
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    results = [(board, archived, generate(board, out)) for board, archived in boards]
    index(out, results)
    print(f"Generated {len(results)} boards: {out / 'index.html'}")


if __name__ == "__main__":
    main()
