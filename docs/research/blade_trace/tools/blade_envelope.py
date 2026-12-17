"""Summarize the blade envelope of the katana prop OBJ by Y (blade axis) to derive trace capsules.

OBJ groups/objects carry material names (frost_spirit_blade etc.). We collect faces whose
material/group mentions 'blade' and bin vertex coords by Y.
"""
import sys, math, os

obj = sys.argv[1] if len(sys.argv) > 1 else r"VI-Katana/assets/katana/frost_spirit.obj"
verts = []
faces_by_mat = {}
mat = None
cur = None
for line in open(obj, "r", encoding="utf-8", errors="replace"):
    p = line.strip().split()
    if not p:
        continue
    if p[0] == "v":
        verts.append(tuple(float(x) for x in p[1:4]))
    elif p[0] in ("g", "o"):
        cur = p[1] if len(p) > 1 else ""
    elif p[0] == "usemtl":
        mat = p[1] if len(p) > 1 else ""
    elif p[0] == "f":
        key = mat or cur or "?"
        idx = []
        for tok in p[1:]:
            i = int(tok.split("/")[0])
            idx.append(i - 1 if i > 0 else len(verts) + i)
        faces_by_mat.setdefault(key, []).append(idx)

print("materials:", {k: len(v) for k, v in faces_by_mat.items()})
for k, fl in faces_by_mat.items():
    used = sorted({i for f in fl for i in f})
    ys = [verts[i][1] for i in used]
    print(f"{k}: verts={len(used)} y=[{min(ys):.4f},{max(ys):.4f}]")


def bin_report(key_sub, step=0.1):
    used = set()
    for k, fl in faces_by_mat.items():
        if key_sub in k:
            for f in fl:
                used.update(f)
    bins = {}
    for i in used:
        x, y, z = verts[i]
        b = math.floor(y / step)
        bins.setdefault(b, []).append((x, y, z))
    print(f"\n{key_sub} bins (step {step} m): y-range  n  x[min,max]  z[min,max]  halfwidth_x halfthick_z")
    for b in sorted(bins):
        pts = bins[b]
        ys = [p[1] for p in pts]
        xs = [p[0] for p in pts]
        zs = [p[2] for p in pts]
        print(f"  [{min(ys):+.3f},{max(ys):+.3f}] n={len(pts):3d} x[{min(xs):+.4f},{max(xs):+.4f}] z[{min(zs):+.4f},{max(zs):+.4f}]")


bin_report("blade", 0.1)
bin_report("guard", 0.05)
bin_report("grip", 0.1)

# Blade-only: for each Y band list the farthest +X (edge) and -X (spine) point.
used = set()
for k, fl in faces_by_mat.items():
    if "blade" in k:
        for f in fl:
            used.update(f)
pts = sorted((verts[i] for i in used), key=lambda p: p[1])
print("\nblade vertices sorted by y (y, x, z):")
for x, y, z in pts:
    print(f"  y={y:+.4f} x={x:+.4f} z={z:+.4f}")
