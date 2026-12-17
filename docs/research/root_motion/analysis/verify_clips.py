"""Verify regenerated .vian clips: header/root block summary for the report."""
import glob
import os
import struct
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
OUT = os.path.join(ROOT, "_work", "root_motion", "out")
PROD = os.path.join(ROOT, "VI-Katana", "scripts", "vi_katana", "poses")

for path in sorted(glob.glob(os.path.join(OUT, "*.vian"))):
    name = os.path.basename(path)
    d = open(path, "rb").read()
    magic = d[:4]
    ver, fps, frames, nb, loopv, ls, flags = struct.unpack_from("<IfIIIII", d, 4)
    footer = None
    if ver == 4:
        # header 4 + 28 + body9f(36) + nb*(5*4+12) + frames*(12+16*nb) floats? compute by total size
        entry = 32
        body = 36
        frame_bytes = 12 + 16 * nb
        start = 4 + 28 + body + nb * entry + frames * frame_bytes
        assert len(d) - start == frames * 8, (name, len(d), start, frames)
        root = struct.unpack_from("<%df" % (frames * 2), d, start)
        xs = root[0::2]
        ys = root[1::2]
        footer = (len(d) - start) // 8
        # sample x at selected frames
        samples = " ".join("%.3f" % ys[f] for f in range(0, frames, max(1, frames // 8)))
        print(f"{name}: v{ver} frames={frames} root_floats={len(root)} x_range=({min(xs):+.4f},{max(xs):+.4f}) "
              f"y_total={ys[-1]:.3f} y_samples=[{samples}]")
    else:
        same = open(os.path.join(PROD, name), "rb").read() == d if os.path.exists(os.path.join(PROD, name)) else None
        print(f"{name}: v{ver} frames={frames} no root block, byte-identical to production: {same}")
