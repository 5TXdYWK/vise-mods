#!/usr/bin/env python3
"""Build the 128x128 achievement PNGs from the saved GTA 6 checklist page.

The page next to it keeps the WebP thumbnails in "<name>_files". Each id in
reference/catalog_en.json has a "slug" naming its "<slug>_T0xY.webp" source.

Usage:
  python tools/build_images.py [--source <html path>] [--check]
"""

import argparse
import json
import pathlib

from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "reference" / "catalog_en.json"
OUT = ROOT / "scripts" / "earnedit_icons"
DEFAULT_SOURCE = pathlib.Path(
    r"C:\Users\Desktop\Desktop\New folder\All Achievements & Trophies Checklist - GTA 6.htm"
)
SIZE = 128


def load_ids():
    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    return sorted(int(aid) for aid in catalog), catalog


def build(source: pathlib.Path) -> None:
    icon_dir = source.parent / (source.stem + "_files")
    ids, catalog = load_ids()
    OUT.mkdir(parents=True, exist_ok=True)
    for aid in ids:
        slug = catalog[str(aid)]["slug"]
        webp = icon_dir / (slug + "_T0xY.webp")
        if not webp.exists():
            raise SystemExit("missing source image: %s" % webp)
        im = Image.open(webp).convert("RGBA")
        if im.size != (SIZE, SIZE):
            im = im.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
        im.save(OUT / ("%d.png" % aid), format="PNG", optimize=True)
    files = [OUT / ("%d.png" % aid) for aid in ids]
    total = sum(p.stat().st_size for p in files)
    print("icons: %d, bytes: %d" % (len(files), total))


def check() -> None:
    ids, catalog = load_ids()
    pngs = sorted(OUT.glob("*.png"), key=lambda p: int(p.stem))
    if [int(p.stem) for p in pngs] != ids:
        raise SystemExit("expected PNG ids 1..%d, found %d files" % (ids[-1], len(pngs)))
    for png in pngs:
        with Image.open(png) as im:
            if im.size != (SIZE, SIZE):
                raise SystemExit("%s is %dx%d, expected %dx%d" % (png.name, *im.size, SIZE, SIZE))
            if im.mode != "RGBA":
                raise SystemExit("%s is %s, expected RGBA" % (png.name, im.mode))
    total = sum(p.stat().st_size for p in pngs)
    print("icons: %d, bytes: %d, all %dx%d RGBA" % (len(pngs), total, SIZE, SIZE))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=pathlib.Path, default=DEFAULT_SOURCE)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    if args.check:
        check()
    else:
        build(args.source)


if __name__ == "__main__":
    main()
