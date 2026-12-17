"""Render before/after converted clips (FK stick figures + hand frame axes) for visual check."""
import os, sys, math
from PIL import Image, ImageDraw
sys.path.insert(0, os.path.dirname(__file__))
from vianlib import *

# Native RAGE T-pose synthetic skeleton (matches _work/retarget/diag_pose.cpp layout).
def build_layout():
    B = {}
    def add(n, p, pos, dirv):
        B[n] = dict(parent=p, pos=pos, dir=dirv)
    add("SKEL_ROOT", None, (0, 0, 1.0), (0, 0, 1))
    add("SKEL_Pelvis", "SKEL_ROOT", (0, 0, 1.0), (0, 0, -1))
    add("SKEL_Spine_Root", "SKEL_ROOT", (0, 0, 1.0), (0, 0, 1))
    prev = "SKEL_Spine_Root"; z = 1.05
    for i in range(4):
        n = f"SKEL_Spine{i}"; add(n, prev, (0, 0, z), (0, 0, 1)); prev = n; z += 0.14
    add("SKEL_Neck0", prev, (0, 0, z), (0, 0, 1))
    add("SKEL_Neck2", "SKEL_Neck0", (0, 0, z + 0.05), (0, 0, 1))
    add("SKEL_Head", "SKEL_Neck2", (0, 0, z + 0.10), (0, 0, 1))
    for side, sx in (("L", -1.0), ("R", 1.0)):
        sh = z - 0.05
        cl = f"SKEL_{side}_Clavicle"; add(cl, prev, (sx * 0.03, 0, sh), (sx, 0, 0))
        ua = f"SKEL_{side}_UpperArm"; add(ua, cl, (sx * 0.18, 0, sh), (sx, 0, 0))
        fa = f"SKEL_{side}_Forearm"; add(fa, ua, (sx * 0.46, 0, sh), (sx, 0, 0))
        ha = f"SKEL_{side}_Hand"; add(ha, fa, (sx * 0.71, 0, sh), (sx, 0, 0))
        for f in range(5):
            fp = ha
            for j in range(3):
                n = f"SKEL_{side}_Finger{f}{j}"
                add(n, fp, (sx * (0.79 + 0.04 * j), 0.0, sh), (sx, 0, 0)); fp = n
        th = f"SKEL_{side}_Thigh"; add(th, "SKEL_Pelvis", (sx * 0.1, 0, 0.95), (0, 0, -1))
        ca = f"SKEL_{side}_Calf"; add(ca, th, (sx * 0.1, 0, 0.5), (0, 0, -1))
        fo = f"SKEL_{side}_Foot"; add(fo, ca, (sx * 0.1, 0, 0.08), (0, 0.95, -0.3))
        add(f"SKEL_{side}_Toe0", fo, (sx * 0.1, 0.128, 0.05), (0, 1, 0))
    return B

def native_frame(name, dirv):
    X = norm(dirv)
    def col(Y):
        Z = cross(X, Y)
        return from_columns(X, Y, Z)
    if name == "SKEL_ROOT":
        return (0, 0, 0, 1)
    if name in ("SKEL_Pelvis",) or "_Thigh" in name or "_Calf" in name:
        return from_columns((0, 0, -1), (0, 1, 0), (1, 0, 0))
    if "_Foot" in name or "_Toe0" in name:
        Y = norm(sub((0, 0, 1), scale(X, dot((0, 0, 1), X))))
        return from_columns(X, Y, cross(X, Y))
    if "_Clavicle" in name:
        return col((0, 1, 0))
    if "_UpperArm" in name or "_Forearm" in name:
        return col((0, 1, 0))
    if "_Hand" in name:
        Z = (0, 0, -1) if "_L_" in name else (0, 0, 1)
        return from_columns(X, cross(Z, X), Z)
    if "_Finger" in name:
        p = (0, 0, -1)
        Z = norm(cross(p, X))
        return from_columns(X, cross(Z, X), Z)
    return col((0, 1, 0))

def sub(a, b): return (a[0] - b[0], a[1] - b[1], a[2] - b[2])
def dot(a, b): return sum(x * y for x, y in zip(a, b))
def cross(a, b): return (a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0])
def scale(a, s): return (a[0]*s, a[1]*s, a[2]*s)
def norm(a):
    l = math.sqrt(dot(a, a)) or 1.0
    return (a[0]/l, a[1]/l, a[2]/l)

LAYOUT = build_layout()
BIND_W = {n: native_frame(n, b["dir"]) for n, b in LAYOUT.items()}
LOCAL_OFF = {}
for n, b in LAYOUT.items():
    if b["parent"] is not None:
        p = b["parent"]
        LOCAL_OFF[n] = qrot(qconj(BIND_W[p]), sub(b["pos"], LAYOUT[p]["pos"]))
# layout name -> clip bone name (layout has 4 spines, clip has 7)
CLIP_NAME = {"SKEL_Spine0": "SKEL_Spine0", "SKEL_Spine1": "SKEL_Spine1",
             "SKEL_Spine2": "SKEL_Spine3", "SKEL_Spine3": "SKEL_Spine5"}

def draw_pose(im, clip, frame, ox, oy, sc, label):
    d = ImageDraw.Draw(im)
    cache = {}
    def qof(n):
        if n in cache: return cache[n]
        cn = CLIP_NAME.get(n, n)
        idx = clip.by_name(cn)
        if idx is None and cn.startswith("SKEL_Spine"):
            idx = clip.by_name("SKEL_Spine2")
        q = clip.data[frame][1][idx] if idx is not None else BIND_W[n]
        cache[n] = q; return q
    pos = {}; wq = {}
    for n, b in LAYOUT.items():
        if b["parent"] is None:
            pos[n] = (0, 0, 0); wq[n] = (0, 0, 0, 1)
        else:
            p = b["parent"]
            # root uses world q only; all posed bones rotate their local bind offsets by their world q
            qp = qof(p) if p != "SKEL_ROOT" else (0, 0, 0, 1)
            pos[n] = tuple(pos[p][k] + qrot(qp, LOCAL_OFF[n])[k] for k in range(3))
            wq[n] = qof(n) if n != "SKEL_ROOT" else (0, 0, 0, 1)
    def proj(p):
        return (ox + p[0] * sc, oy - (p[2] - 0.9) * sc)
    for n, b in LAYOUT.items():
        if b["parent"] is not None:
            col = (255, 130, 110) if n in ("SKEL_Spine_Root", "SKEL_Pelvis") else (215, 220, 235)
            d.line([proj(pos[b["parent"]]), proj(pos[n])], fill=col, width=2)
    for side in "LR":
        hn = f"SKEL_{side}_Hand"
        q = wq[hn]; p = pos[hn]; L = 0.28
        for col, ax in (((255, 70, 70), (1, 0, 0)), ((70, 255, 70), (0, 1, 0)), ((90, 150, 255), (0, 0, 1))):
            e = tuple(p[k] + qrot(q, ax)[k] * L for k in range(3))
            d.line([proj(p), proj(e)], fill=col, width=2)
    d.text((ox - 55, oy + 92), label, fill=(230, 230, 230))

def render(clipname, frames, out):
    before = Clip(os.path.join(ROOT, "_work", "retarget", "before", clipname + ".vian"))
    after = Clip(os.path.join(ROOT, "VI-Katana", "scripts", "vi_katana", "poses", clipname + ".vian"))
    W = 210 * len(frames) + 40; Hh = 500
    im = Image.new("RGB", (W, Hh), (16, 18, 26)); d = ImageDraw.Draw(im)
    for fi, fr in enumerate(frames):
        frb = min(fr, before.frames - 1); fra = min(fr, after.frames - 1)
        draw_pose(im, before, frb, 70 + fi * 210, 120, 85, f"BEFORE f{frb}")
        draw_pose(im, after, fra, 70 + fi * 210, 360, 85, f"AFTER f{fra}")
    d.text((6, 4), f"{clipname}: top=BEFORE bottom=AFTER; hand axes X=red fingers, Y=green, Z=blue (palm normal in corrected frames)",
           fill=(255, 255, 170))
    im.save(out)

if __name__ == "__main__":
    render("katana_attack_right", [0, 16, 24, 32, 48], os.path.join(ROOT, "_work", "retarget", "compare_before_after_right_v2.png"))
    render("katana_attack_power_forward", [0, 15, 25, 35, 45], os.path.join(ROOT, "_work", "retarget", "compare_before_after_powerforward_v2.png"))
    print("wrote compare_before_after_*.png")


