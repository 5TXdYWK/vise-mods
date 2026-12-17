"""Package the standalone VI Katana mod zip from the built plugin, script, clips and prop.

Output: dist/VI-Katana-v1.0.zip
Layout (extract into the VISE root folder: VODKA root, or bin/ on larp-more-better):
    plugins/vi-katana.asi
    scripts/vi_katana.luau
    scripts/vi_katana/poses/*.vian
    mods/stream/prop_am_camera_action_01a.zdr
    game_patch/data/ttdb/ui/platform.ttpf   (copy into the GTA VI game folder, keeping a backup)
    README.md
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
        # Stock-model replacement built by tools/build_katana_pbr.py (or build_katana_prop.py).
        for name in ("prop_am_camera_action_01a.zdr",):
            add(zf, os.path.join(ROOT, "mods", "stream", name), "mods/stream/" + name)
        # Patched small GTA VI texture pool (stock platform texture preserved + 3 katana PBR textures).
        add(zf, os.path.join(ROOT, "mods", "ttdb", "platform.ttpf"), "game_patch/data/ttdb/ui/platform.ttpf")
        add(zf, os.path.join(ROOT, "README.md"), "README.md")
        add(zf, os.path.join(ROOT, "LICENSE"), "LICENSE")
    print("wrote", ZIP_PATH, os.path.getsize(ZIP_PATH), "bytes")


if __name__ == "__main__":
    main()
