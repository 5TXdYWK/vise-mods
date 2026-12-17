"""Package the standalone VI Katana mod zip from the built plugin, script, clips and prop.

Output: dist/VI-Katana-v1.0.zip
Layout (extract into the VISE root folder: VODKA root, or bin/ on larp-more-better):
    plugins/vi-katana.asi
    plugins/texswap.asi
    plugins/texswap/{basecolor,normal,specular}.dgtex + LICENSE/NOTICE
    scripts/vi_katana.luau
    scripts/vi_katana/poses/*.vian
    mods/stream/prop_am_camera_action_01a.zdr
    README.md

The three textures are added at runtime to the stock weapons pool by texswap.asi; no game
file is modified.
"""
import os
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DIST = os.path.join(ROOT, "dist")
ZIP_PATH = os.path.join(DIST, "VI-Katana-v1.0.zip")


def add(zf, src, arc):
    if not os.path.isfile(src):
        raise SystemExit("missing build input: " + src)
    zf.write(src, arc)
    print("  +", arc, os.path.getsize(src))


def main():
    plugin = os.path.join(ROOT, "plugins", "vi-katana.asi")
    if not os.path.isfile(plugin):
        raise SystemExit("build the plugin first: build\\build.cmd")
    poses = os.path.join(ROOT, "scripts", "vi_katana", "poses")
    if not os.path.isfile(os.path.join(poses, "katana_attack_right.vian")):
        raise SystemExit("convert the clips first: python -I converter\\hkx_to_vian.py ...")
    os.makedirs(DIST, exist_ok=True)
    with zipfile.ZipFile(ZIP_PATH, "w", zipfile.ZIP_DEFLATED) as zf:
        add(zf, plugin, "plugins/vi-katana.asi")
        add(zf, os.path.join(ROOT, "scripts", "vi_katana.luau"), "scripts/vi_katana.luau")
        for fn in sorted(os.listdir(poses)):
            p = os.path.join(poses, fn)
            if fn.endswith(".vian") and os.path.isfile(p):
                add(zf, p, "scripts/vi_katana/poses/" + fn)
        # optional/ is kept for older builds that shipped the extra 1H directional clips (none now).
        opt = os.path.join(poses, "optional")
        if os.path.isdir(opt):
            for fn in sorted(os.listdir(opt)):
                p = os.path.join(opt, fn)
                if fn.endswith(".vian") and os.path.isfile(p):
                    add(zf, p, "scripts/vi_katana/poses/optional/" + fn)
        # Custom swing/impact WAVs (tools/import_katana_sfx.py), played in-world by the script via vise.audio.play_at.
        sounds = os.path.join(ROOT, "scripts", "vi_katana", "sounds")
        if os.path.isdir(sounds):
            for dp, _dn, files in os.walk(sounds):
                for fn in sorted(files):
                    if fn.endswith(".wav"):
                        p = os.path.join(dp, fn)
                        add(zf, p, "scripts/vi_katana/sounds/" + os.path.relpath(p, sounds).replace(os.sep, "/"))
        # Cloned prop model + stock archetype override built by tools/build_katana_pbr.py.
        add(zf, os.path.join(ROOT, "mods", "stream", "addon", "vi_katana_prop.zdr"), "mods/stream/addon/vi_katana_prop.zdr")
        add(zf, os.path.join(ROOT, "mods", "stream", "am_electronics.ztyp"), "mods/stream/am_electronics.ztyp")
        # Runtime texture add-on (texswap.asi, GPL-3.0) and its generated .dgtex files.
        ts = os.path.join(ROOT, "third_party", "texswap")
        add(zf, os.path.join(ts, "texswap.asi"), "plugins/texswap.asi")
        add(zf, os.path.join(ts, "LICENSE"), "plugins/texswap/LICENSE")
        add(zf, os.path.join(ts, "NOTICE.md"), "plugins/texswap/NOTICE.md")
        for name in ("basecolor.dgtex", "normal.dgtex", "specular.dgtex"):
            add(zf, os.path.join(ROOT, "plugins", "texswap", name), "plugins/texswap/" + name)
        add(zf, os.path.join(ROOT, "README.md"), "README.md")
        add(zf, os.path.join(ROOT, "LICENSE"), "LICENSE")
        pack_doc = os.path.join(ROOT, "docs", "MELEE_PACKS.md")
        if os.path.isfile(pack_doc):
            add(zf, pack_doc, "docs/MELEE_PACKS.md")
        stock_doc = os.path.join(ROOT, "docs", "STOCK_MELEE.md")
        if os.path.isfile(stock_doc):
            add(zf, stock_doc, "docs/STOCK_MELEE.md")
        template = os.path.join(ROOT, "examples", "melee_pack_template.luau")
        if os.path.isfile(template):
            add(zf, template, "examples/melee_pack_template.luau")
    print("wrote", ZIP_PATH, os.path.getsize(ZIP_PATH), "bytes")


if __name__ == "__main__":
    main()
