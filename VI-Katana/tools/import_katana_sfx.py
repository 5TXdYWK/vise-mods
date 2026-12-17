"""Import the selected katana swing/impact WAVs into scripts/vi_katana/sounds/.

Source pack: D:\\Downloads\\SOUNDS_SOUNDS\\sound\\fx (Skyrim weapon sound mods:
Pentapox katana/rapier/spear, Immersive Sounds blade1hand/blade2hand).
Files are copied byte-for-byte; the SOUND_SETS table in scripts/vi_katana.luau
lists the same relative paths. Run:
    python -I tools\\import_katana_sfx.py [--source <sound\\fx dir>]
"""
import os
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DEST = os.path.join(ROOT, "scripts", "vi_katana", "sounds")
DEFAULT_SRC = r"D:\Downloads\SOUNDS_SOUNDS\sound\fx"

MAP = []


def add(src, dst):
    MAP.append((src, dst))


# Pentapox katana: large swings (heavy), small swings (normal), rapier, spear.
for i in range(1, 5):
    add(rf"wpn_pentapox\katana\swing\katana_swing_{i:02d}.wav", f"pentapox/katana_swing_{i:02d}.wav")
for i in range(1, 6):
    add(rf"wpn_pentapox\katana\swing\katana_swingsmall_{i:02d}.wav", f"pentapox/katana_small_{i:02d}.wav")
for i in range(1, 6):
    add(rf"wpn_pentapox\rapier\rapier_swingshort{i:02d}.wav", f"pentapox/rapier_{i:02d}.wav")
for i in range(1, 6):
    add(rf"wpn_pentapox\spear\swing\spear_swinglong_{i:02d}.wav", f"pentapox/spear_swing_{i:02d}.wav")
for i in range(1, 6):
    add(rf"wpn_pentapox\spear\impact\impactflesh\spear_impactflesh_{i:02d}.wav", f"pentapox/spear_flesh_{i:02d}.wav")

# Immersive Sounds blade1hand: swings, flesh impacts, non-flesh impacts.
for i in range(1, 7):
    add(rf"wpn_is\blade1hand\swing\blade1hand_swing_{i:03d}.wav", f"blade1h/swing_{i:02d}.wav")
for i in range(1, 12):
    add(rf"wpn_is\blade1hand\impacts\flesh\blade1hand_imp_flesh_{i:03d}.wav", f"blade1h/flesh_{i:02d}.wav")
world = 0
for kind in ("metal", "wood", "dirt"):
    for i in range(1, 4):
        world += 1
        # wood files are named ..._other_NNN.wav inside the wood folder.
        stem = "other" if kind == "wood" else kind
        add(rf"wpn_is\blade1hand\impacts\{kind}\blade1hand_imp_{stem}_{i:03d}.wav", f"blade1h/world_{world:02d}.wav")

# Immersive Sounds blade2hand: swings, flesh impacts, metal (non-flesh) impacts.
for i in range(1, 5):
    add(rf"wpn_is\blade2hand\swing\fx_swing_blade2hand_{i:03d}.wav", f"blade2h/swing_{i:02d}.wav")
for i in range(1, 7):
    add(rf"wpn_is\blade2hand\impacts\flesh\blade2hand_imp_flesh_{i:03d}.wav", f"blade2h/flesh_{i:02d}.wav")
for i in range(1, 4):
    add(rf"wpn_is\blade2hand\impacts\metal\blade2hand_imp_metal_{i:03d}.wav", f"blade2h/world_{i:02d}.wav")


def main():
    src_root = DEFAULT_SRC
    args = sys.argv[1:]
    if len(args) == 2 and args[0] == "--source":
        src_root = args[1]
    missing = [s for s, _ in MAP if not os.path.isfile(os.path.join(src_root, s))]
    if missing:
        raise SystemExit("missing source WAV(s):\n  " + "\n  ".join(missing))
    total = 0
    for src, dst in MAP:
        sp = os.path.join(src_root, src)
        dp = os.path.join(DEST, dst.replace("/", os.sep))
        os.makedirs(os.path.dirname(dp), exist_ok=True)
        if not os.path.isfile(dp) or os.path.getsize(dp) != os.path.getsize(sp):
            shutil.copyfile(sp, dp)
        total += os.path.getsize(dp)
    print(f"imported {len(MAP)} sounds into {DEST} ({total / 1e6:.2f} MB)")


if __name__ == "__main__":
    main()
