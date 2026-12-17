"""Turn the Weapons of the Third-Era katana NIF into a clean hand/prop OBJ.

Input:  extracted Skyrim SE mod folder (meshes/74_w/katanas/katana_*.nif and
        textures/74_w/nodachis/*.dds) from "Weapons of the Third-Era".
Output: <out>/<name>.obj, <name>.mtl, <name>_info.json, textures/<name>_d.png,
        textures/<name>_n.png

The blade shape only is kept (the *_Scb scabbard and additive blood overlay are
dropped). Coordinates become metres with +Y along the blade, +Z through the flat
and the origin at the grip centre. Faces are split into three materials
(<name>_grip, <name>_guard, <name>_blade) so VISE stream_prop.py can colour them
with the donor palette while the original UVs and textures stay in the MTL for
textured viewers / future texture-dictionary use.

Usage:
    python -I converter/katana_obj.py --nif <katana_steel.nif> --textures <archive textures root> \
        --out assets/katana --name frost_spirit [--target-length 1.05]
"""
import argparse
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import nif_skyrim as N  # noqa: E402


def png_safe(src, dst_png):
    os.makedirs(os.path.dirname(dst_png), exist_ok=True)
    N.Image.open(src).save(dst_png)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--nif", required=True)
    ap.add_argument("--textures", required=True, help="archive root containing textures/74_w/...")
    ap.add_argument("--out", required=True)
    ap.add_argument("--name", default="frost_spirit")
    ap.add_argument("--target-length", type=float, default=1.05, help="pommel-to-tip length in metres")
    ap.add_argument("--no-flip-uv", action="store_true")
    a = ap.parse_args()

    _nif, shapes, _ts, _sh, _ef = N.parse_all(a.nif)
    chosen = None
    for s in shapes:
        if not s["triangles"] or s.get("shader") is None:
            continue
        if "scb" in (s["name"] or "").lower():
            continue
        diff = ((s["textures"][0] if s["textures"] else "") or "").lower()
        if "blood" in diff:
            continue
        chosen = s
        break
    if chosen is None:
        raise SystemExit("no blade BSTriShape found in " + a.nif)

    # local -> NIF model space exactly as the reference OBJ converter does
    pts = []
    for v in chosen["vertices"]:
        p = N.xform(v[0], chosen["translation"], chosen["rotation"], chosen["scale"])
        n = N.rot_dir(v[2], chosen["rotation"])
        pts.append((p, v[1], n))
    xs = [p[0][0] for p in pts]; ys = [p[0][1] for p in pts]; zs = [p[0][2] for p in pts]
    ymin, ymax = min(ys), max(ys)
    length_units = ymax - ymin
    scale = a.target_length / length_units
    # grip/guard/blade split from face-centre Y gaps measured across the archive's katana variants
    grip_max = ymin + 0.227 * length_units
    blade_min = ymin + 0.357 * length_units
    origin_y = ymin + 0.15 * length_units

    def mat_for(fy):
        if fy < grip_max:
            return a.name + "_grip"
        if fy < blade_min:
            return a.name + "_guard"
        return a.name + "_blade"

    mats = [a.name + "_grip", a.name + "_guard", a.name + "_blade"]

    def tf(p):
        return (p[0] * scale, (p[1] - origin_y) * scale, p[2] * scale)

    # texture PNGs from the two slots the OBJ needs
    os.makedirs(os.path.join(a.out, "textures"), exist_ok=True)
    tex = {}
    for ti, slot in enumerate(("d", "n")):
        rel = chosen["textures"][ti] if ti < len(chosen["textures"]) else ""
        src = N.find_texture(a.textures, rel) if rel else None
        if not src:
            raise SystemExit(f"missing referenced texture slot {ti}: {rel!r}")
        png = f"textures/{a.name}_{slot}.png"
        png_safe(src, os.path.join(a.out, png))
        tex[ti] = (png, rel)

    # split triangles by material
    tri_by_mat = {m: [] for m in mats}
    for tri in chosen["triangles"]:
        fy = sum(pts[i][0][1] for i in tri) / 3.0
        tri_by_mat[mat_for(fy)].append(tri)

    lines = [f"# {os.path.basename(a.nif)} -> {a.name}.obj (metres; +Y blade tip, origin at grip, {a.target_length:.2f} m overall)",
             f"mtllib {a.name}.mtl"]
    for p, _uv, n in pts:
        q = tf(p)
        lines.append("v %.6f %.6f %.6f" % q)
    for _p, uv, _n in pts:
        lines.append("vt %.6f %.6f" % (uv[0], 1.0 - uv[1] if not a.no_flip_uv else uv[1]))
    for _p, _uv, n in pts:
        lines.append("vn %.6f %.6f %.6f" % n)
    counts = {}
    for m in mats:
        tris = tri_by_mat[m]
        counts[m] = len(tris)
        if not tris:
            continue
        lines.append("g " + m)
        lines.append("usemtl " + m)
        lines.append("s 1")
        for tri in tris:
            lines.append("f " + " ".join(f"{i + 1}/{i + 1}/{i + 1}" for i in tri))
    with open(os.path.join(a.out, a.name + ".obj"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")

    mtl = [f"# {a.name} materials (shared UV atlas; palette groups for stream_prop.py)"]
    spec = chosen["shader"]["specularColor"] if chosen.get("shader") else [0.0, 0.0, 0.0]
    for m in mats:
        mtl += [f"newmtl {m}", "Kd 1.000 1.000 1.000", "Ka 0.000 0.000 0.000",
                "Ks %.4f %.4f %.4f" % tuple(spec), "d 1.0", "illum 2",
                f"map_Kd {tex[0][0]}", f"map_Bump -bm 1.0 {tex[1][0]}", ""]
    with open(os.path.join(a.out, a.name + ".mtl"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(mtl) + "\n")

    world = [tf(p[0]) for p in pts]
    bb_min = [min(p[i] for p in world) for i in range(3)]
    bb_max = [max(p[i] for p in world) for i in range(3)]
    info = {
        "name": a.name,
        "source_nif": os.path.basename(a.nif),
        "source_shape": chosen["name"],
        "vertices": len(pts),
        "triangles": sum(len(v) for v in tri_by_mat.values()),
        "triangles_by_material": counts,
        "units_to_metres": scale,
        "grip_origin_source_y": origin_y,
        "bounds_min_m": [round(v, 4) for v in bb_min],
        "bounds_max_m": [round(v, 4) for v in bb_max],
        "size_m": [round(bb_max[i] - bb_min[i], 4) for i in range(3)],
        "textures": {"diffuse": tex[0][0], "normal": tex[1][0],
                     "referenced_diffuse": tex[0][1], "referenced_normal": tex[1][1]},
        "palette_hint": "blade=1,1; guard=2,3; grip=0,3 (material names: <name>_blade etc.)",
    }
    with open(os.path.join(a.out, a.name + "_info.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(info, f, indent=2)
    print(json.dumps(info, indent=2))


if __name__ == "__main__":
    main()
