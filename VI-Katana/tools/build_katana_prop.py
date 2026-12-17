"""Build the streamed hand prop (prop_am_camera_action_01a.zdr) with VISE's stream_prop.py.

VISE's converter needs a decoded stock GTA VI prop (the donor) from your own copy
of the game; no game files are shipped here. See VISE docs/custom-props.md and
https://github.com/Two-Play/openrage for extracting the default donor:

    openrage --game <GTA VI folder> extract "levels.rpf/levels/americas/props/electronics/am_electronics.rpf/Prop_Am_Camera_Action_01a.#dr" -o donor
    openrage --game <GTA VI folder> extract "levels.rpf/levels/americas/props/electronics/am_electronics_metadata.rpf/am_electronics.#typ" -o donor

Then:
    python -I tools/build_katana_prop.py --donor-dr donor/Prop_Am_Camera_Action_01a.#dr \
        --donor-typ donor/am_electronics.#typ --out mods/stream

The model uses VISE stream_prop.py's 5x5 donor colour palette (no custom texture
dictionary yet): steel blade, gold guard, charcoal grip.

By default the prop is written with --replace as mods/stream/<donor>.zdr
(prop_am_camera_action_01a.zdr): VISE 0.7.1's add-on .ztyp request fails on VODKA,
so the stock default action-camera prop is replaced instead. Every action camera
object in the world therefore shows the katana mesh. Pass --addon to try a new
add-on model name instead (requires script PROP_MODELS = { "frost_spirit" }; the
add-on MapTypesStore request failed in the live VODKA test).
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DEFAULT_VISE = os.path.normpath(os.path.join(ROOT, "..", "VISE"))
DEFAULT_OBJ = os.path.join(ROOT, "assets", "katana", "frost_spirit.obj")
PALETTE = [
    "frost_spirit_grip=0,3",   # charcoal
    "frost_spirit_guard=2,3",  # gold
    "frost_spirit_blade=0,0",  # light grey
]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--donor-dr", required=True, help="decoded stock prop drawable (default Prop_Am_Camera_Action_01a.#dr)")
    ap.add_argument("--donor-typ", required=True, help="decoded archetype file the donor lives in (am_electronics.#typ)")
    ap.add_argument("--out", default=os.path.join(ROOT, "mods", "stream"),
                    help="stream folder (<runner>/mods/stream)")
    ap.add_argument("--vise", default=DEFAULT_VISE, help="VISE repository root (contains scripts/stream-prop/stream_prop.py)")
    ap.add_argument("--obj", default=DEFAULT_OBJ, help="katana OBJ (default assets/katana/frost_spirit.obj)")
    ap.add_argument("--name", default="frost_spirit")
    ap.add_argument("--donor-model", default="prop_am_camera_action_01a")
    ap.add_argument("--addon", action="store_true", help="write a new add-on model + .ztyp instead of replacing the donor model")
    ap.add_argument("--blue-print", action="store_true", help="print the stream_prop.py command and exit")
    a = ap.parse_args()

    conv = os.path.join(a.vise, "scripts", "stream-prop", "stream_prop.py")
    if not os.path.isfile(conv):
        raise SystemExit("stream_prop.py not found at " + conv + " (pass --vise <VISE checkout>)")
    for label, path in (("donor drawable", a.donor_dr), ("donor archetype", a.donor_typ), ("katana OBJ", a.obj)):
        if not os.path.isfile(path):
            raise SystemExit(f"{label} not found: {path}")
    cmd = [
        sys.executable, "-I", conv,
        "--obj", a.obj,
        "--out", a.out,
        "--donor-dr", a.donor_dr,
        "--donor-typ", a.donor_typ,
        "--donor-model", a.donor_model,
        "--palette", *PALETTE,
    ]
    if a.addon:
        cmd += ["--name", a.name]
    else:
        cmd += ["--replace"]
    print(" ".join('"' + c + '"' if " " in c else c for c in cmd))
    if a.blue_print:
        return
    # stream_prop.py imports its siblings from its own folder; run it as a script.
    r = subprocess.run(cmd)
    if r.returncode != 0:
        raise SystemExit(r.returncode)
    if a.addon:
        addon = os.path.join(a.out, "addon")
        if os.path.isdir(addon):
            print("built:", ", ".join(os.path.join(addon, f) for f in os.listdir(addon) if f.startswith(a.name)))
        print("add-on mode: set PROP_MODELS = { \"" + a.name + "\" } in scripts/vi_katana.luau")
    else:
        print("replacement written:", os.path.join(a.out, a.donor_model + ".zdr"))


if __name__ == "__main__":
    main()
