"""Validate the katana sound pack against the controller's SOUND_SETS lists.

Every `folder/name.wav` string in scripts/vi_katana.luau must exist under
scripts/vi_katana/sounds, have a 16-bit PCM 1-2 channel header, and be unique
(byte hash) inside each folder so no set carries duplicate audio by accident.
Run from VI-Katana: python -I tools\\test_katana_sfx.py
"""
import hashlib
import os
import re
import struct
import sys
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SOUNDS = os.path.join(ROOT, "scripts", "vi_katana", "sounds")
SCRIPT = os.path.join(ROOT, "scripts", "vi_katana.luau")


def main():
    src = open(SCRIPT, encoding="utf-8").read()
    block = src[src.index("local SFX_BLADE1H_SWING"):src.index("local DEFAULT_SOUND_SET")]
    refs = re.findall(r'"([a-z0-9_]+/[a-z0-9_]+\.wav)"', block)
    if not refs:
        raise SystemExit("no sound paths found in SOUND_SETS block")
    bad = 0
    for rel in sorted(set(refs)):
        p = os.path.join(SOUNDS, rel.replace("/", os.sep))
        if not os.path.isfile(p):
            print("MISSING", rel)
            bad += 1
            continue
        with open(p, "rb") as f:
            raw = f.read()
        tag = struct.unpack_from("<H", raw, 20)[0]
        with wave.open(p, "rb") as w:
            ok = tag == 1 and w.getsampwidth() == 2 and w.getnchannels() in (1, 2) and w.getnframes() > 0
        if not ok:
            print("BAD WAV", rel)
            bad += 1
    on_disk = set()
    seen = {}
    for dp, _dn, files in os.walk(SOUNDS):
        for fn in files:
            if not fn.endswith(".wav"):
                continue
            p = os.path.join(dp, fn)
            rel = os.path.relpath(p, SOUNDS).replace(os.sep, "/")
            on_disk.add(rel)
            h = hashlib.md5(open(p, "rb").read()).hexdigest()
            if h in seen:
                print("DUPLICATE AUDIO", seen[h], "==", rel)
                bad += 1
            seen[h] = rel
    for rel in sorted(on_disk - set(refs)):
        print("UNREFERENCED", rel)
        bad += 1
    print(f"sound sets: {len(set(refs))} referenced files, {len(on_disk)} on disk, {bad} problem(s)")
    if bad or len(on_disk) != 57:
        return 1
    print("test_katana_sfx: ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
