"""Analyze the 14 2H katana source clips (Skyrim HKX -> XML) for movement intent.

Read-only scratch analysis: prints body COM offsets, body facing, hand slash path
and footwork per clip, and checks which clips share rotation tracks.
"""
import os, sys, math, json, glob
sys.stdout.reconfigure(encoding="utf-8", errors="replace")
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "VI-Katana", "converter"))
import hkx_to_vian as H

XML = os.path.join(ROOT, "_work", "anim2h", "xml")

CLIPS = [
    ("katana_attack_right", "2hm_attackright"),
    ("katana_attack_left", "2hm_attackLeft"),
    ("katana_attack_power", "2hm_attackpower"),
    ("katana_attack_power_forward", "2hm_attackpowerforward"),
    ("katana_attack_power_left", "2hm_attackpowerleft"),
    ("katana_attack_power_right", "2hm_attackpowerright"),
    ("katana_attack_sprint", "2hm_runfwdattackright"),
    ("katana_attack_run_forward_left", "2hm_runfwdattackleft"),
    ("katana_attack_run_back_left", "2hm_runbwdattackleft"),
    ("katana_attack_run_back_right", "2hm_runbwdattackright"),
    ("katana_attack_run_left_left", "2hm_runleftattackleft"),
    ("katana_attack_run_left_right", "2hm_runleftattackright"),
    ("katana_attack_run_right_left", "2hm_runrightattackleft"),
    ("katana_attack_run_right_right", "2hm_runrightattackrt"),
]

doc = json.load(open(os.path.join(ROOT, "VI-Katana", "converter", "skyrimse_skeleton.json"), encoding="utf-8"))
SN, SP, SR, SSP = H.load_skeleton(os.path.join(ROOT, "VI-Katana", "converter", "skyrimse_skeleton.json"))
SPAR = list(SP)
LOCAL_T = [tuple(bb["reference"]["t"]) for bb in doc["bones"]]
IDX = {n: i for i, n in enumerate(SN)}
I_COM = IDX["NPC COM [COM ]"]
I_PEL = IDX["NPC Pelvis [Pelv]"]
I_LUA = IDX["NPC L UpperArm [LUar]"]
I_RUA = IDX["NPC R UpperArm [RUar]"]
I_LH = IDX["NPC L Hand [LHnd]"]
I_RH = IDX["NPC R Hand [RHnd]"]
I_LF = IDX["NPC L Foot [Lft ]"]
I_RF = IDX["NPC R Foot [Rft ]"]
I_HEAD = IDX["NPC Head [Head]"]
I_LTH = IDX["NPC L Thigh [LThg]"]
I_RTH = IDX["NPC R Thigh [RThg]"]


def qrot(q, v):
    x, y, z, w = q
    vx, vy, vz = v
    tx = 2 * (y * vz - z * vy)
    ty = 2 * (z * vx - x * vz)
    tz = 2 * (x * vy - y * vx)
    return (vx + w * tx + y * tz - z * ty, vy + w * ty + z * tx - x * tz, vz + w * tz + x * ty - y * tx)


def all_pos(anim):
    data = anim["data"]; start = anim["block_off"][0]; ntr = anim["ntracks"]; r = H.Reader(data, start); masks = []
    for _ in range(ntr):
        q = r.u8(); pf = r.u8(); rf = r.u8(); sf = r.u8(); masks.append((q & 3, (q >> 2) & 0xF, q >> 6, pf, rf, sf))
    r.pad(4); poss = []
    for t in range(ntr):
        pq, rq, sq, pf, rf, sf = masks[t]
        comps, kn = H.block_read_vec(r, pf, pq); r.pad(4); H.block_skip_rot(r, rf, rq); r.pad(4)
        sc, skn = H.block_read_vec(r, sf, sq); r.pad(4); poss.append((comps, kn, pq))
    return poss


def svec(comps, kn, qcode, x):
    out = []
    for c in comps:
        if c is None:
            out.append(0.0)
        elif c[0] == "static":
            out.append(c[1])
        else:
            _, mn, mx, qs = c; top = 255.0 if qcode == 0 else 65535.0
            out.append(H.bspline([mn + (mx - mn) * q / top for q in qs], kn[1], kn[0], x))
    return out


def skeleton_at(anim, poses, frame, cache={}):
    blk = anim["blocks"][0]; t2b = anim["track_to_bone"]
    loc = [(0, 0, 0, 1)] * len(SN); pos = [(0, 0, 0)] * len(SN)
    for ti, bi in enumerate(t2b):
        if bi < 0 or bi >= len(SN):
            continue
        loc[bi] = blk.rot[ti].sample(frame)
        p = svec(poses[ti][0], poses[ti][1], poses[ti][2], frame)
        pos[bi] = tuple(p[:3])
    W = H.world_rotations(SP, loc); WP = [None] * len(SN)

    def get(i):
        if WP[i] is not None:
            return WP[i]
        p = SP[i]
        if p < 0:
            WP[i] = (pos[i], W[i])
        else:
            pp, pr = get(p); w = qrot(pr, pos[i]); WP[i] = ((pp[0] + w[0], pp[1] + w[1], pp[2] + w[2]), W[i])
        return WP[i]

    for i in range(len(SN)):
        get(i)
    return WP


def yaw_from_dir(dx, dy):
    # 0 = +Y forward, +90 = +X right
    return math.degrees(math.atan2(dx, dy))


def fmt(v):
    return "(%+.3f,%+.3f,%+.3f)" % tuple(v)


def analyze(conv, src, verbose=True):
    anim = H.parse_anim_xml(os.path.join(XML, src + ".xml"))
    poses = all_pos(anim); nf = anim["nframes"]
    frames = [skeleton_at(anim, poses, float(f)) for f in range(nf)]
    com = [fr[I_COM][0] for fr in frames]
    pel = [fr[I_PEL][0] for fr in frames]
    lh = [fr[I_LH][0] for fr in frames]
    rh = [fr[I_RH][0] for fr in frames]
    lf = [fr[I_LF][0] for fr in frames]
    rf = [fr[I_RF][0] for fr in frames]
    lua = [fr[I_LUA][0] for fr in frames]
    rua = [fr[I_RUA][0] for fr in frames]
    head = [fr[I_HEAD][0] for fr in frames]

    # body facing from shoulder line (L->R vector rotated 90deg): facing = right x up? use perpendicular
    def face(f):
        d = (rua[f][0] - lua[f][0], rua[f][1] - lua[f][1])
        n = math.hypot(*d) or 1.0
        # right shoulder vector (toward ped right); forward = rotate -90deg: (dy, -dx)? check: right=(1,0) -> forward=(0,1)
        rx, ry = d[0] / n, d[1] / n
        return (ry, -rx)  # if right = +X (1,0) -> forward = (0,-1) wrong; flip below
    
    def face_yaw(f):
        # facing = up x right? want right=(1,0) -> fwd=(0,1): fwd = (-ry, rx)
        d = (rua[f][0] - lua[f][0], rua[f][1] - lua[f][1])
        n = math.hypot(*d) or 1.0
        rx, ry = d[0] / n, d[1] / n
        fx, fy = -ry, rx
        return yaw_from_dir(fx, fy)

    y0 = face_yaw(0)
    def dyaw(f):
        a = face_yaw(f) - y0
        while a > 180: a -= 360
        while a < -180: a += 360
        return a

    # hand speeds (world, m/s at 30fps)
    dt = 1.0 / 30.0
    def speed(pts, f):
        a = pts[max(0, f - 1)]; b = pts[min(nf - 1, f + 1)]
        return math.sqrt(sum((b[k] - a[k]) ** 2 for k in range(3))) / (2 * dt)

    rspd = [speed(rh, f) for f in range(nf)]
    lspd = [speed(lh, f) for f in range(nf)]
    fr = max(range(nf), key=lambda f: rspd[f] + lspd[f])
    frhand = "R" if rspd[fr] >= lspd[fr] else "L"

    # COM relative to frame 0
    def rel(pt, i):
        return (pt[i][0] - pt[0][0], pt[i][1] - pt[0][1], pt[i][2] - pt[0][2])

    # displacement of COM from frame 0, max horizontal
    comdisp = [math.hypot(com[i][0] - com[0][0], com[i][1] - com[0][1]) for i in range(nf)]
    imax = max(range(nf), key=lambda i: comdisp[i])
    # range of COM over clip (max-min each axis)
    rng = [(max(p[k] for p in com) - min(p[k] for p in com)) for k in range(3)]
    net = (com[-1][0] - com[0][0], com[-1][1] - com[0][1], com[-1][2] - com[0][2])
    peak_from0 = (com[imax][0] - com[0][0], com[imax][1] - com[0][1], com[imax][2] - com[0][2])

    # hand relative to COM
    def relc(pts, i):
        return (pts[i][0] - com[i][0], pts[i][1] - com[i][1], pts[i][2] - com[i][2])

    # feet relative to frame 0 (world)
    lfd = [math.hypot(lf[i][0] - lf[0][0], lf[i][1] - lf[0][1]) for i in range(nf)]
    rfd = [math.hypot(rf[i][0] - rf[0][0], rf[i][1] - rf[0][1]) for i in range(nf)]
    # foot relative to COM: start and end of separation (step detection)
    lfc = [relc(lf, i) for i in range(nf)]; rfc = [relc(rf, i) for i in range(nf)]

    if verbose:
        print("=" * 100)
        print(f"{conv}  <-  {src}   frames={nf} dur={anim['duration']:.3f}s  strike_frame={fr} ({fr*dt:.2f}s) via {frhand} hand  handspd R={rspd[fr]:.1f} L={lspd[fr]:.1f} m/s")
        print(f"  COM range x={rng[0]:.3f} y={rng[1]:.3f} z={rng[2]:.3f} (z start={com[0][2]:.3f} min={min(p[2] for p in com):.3f})  net={fmt(net)}  maxdisp={comdisp[imax]:.3f} at f{imax} dir={yaw_from_dir(peak_from0[0], peak_from0[1]):+.0f}deg")
        key = sorted(set([0, fr // 2, fr, min(nf - 1, fr + 6), nf // 2, (nf * 3) // 4, nf - 1]))
        print("  frame:  " + "  ".join(f"f{f:<3d}({f*dt:.2f}s)" for f in key))
        print("  COMrel: " + "  ".join(fmt(rel(com, i)) for i in key))
        print("  dyaw:   " + "  ".join(f"{dyaw(i):+6.1f}deg" for i in key))
        print("  Rhand/COM:" + "  ".join(fmt(relc(rh, i)) for i in key))
        print("  Lhand/COM:" + "  ".join(fmt(relc(lh, i)) for i in key))
        print("  Rfoot/COM:" + "  ".join(fmt(relc(rf, i)) for i in key))
        print("  Lfoot/COM:" + "  ".join(fmt(relc(lf, i)) for i in key))
        # hand extremes relative COM
        for label, pts in [("Rhand", rh), ("Lhand", lh)]:
            rc = [relc(pts, i) for i in range(nf)]
            iyf = max(range(nf), key=lambda i: rc[i][1]); iyb = min(range(nf), key=lambda i: rc[i][1])
            ixr = max(range(nf), key=lambda i: rc[i][0]); ixl = min(range(nf), key=lambda i: rc[i][0])
            ih = max(range(nf), key=lambda i: rc[i][2]); il = min(range(nf), key=lambda i: rc[i][2])
            print(f"  {label}: maxfwd y={rc[iyf][1]:+.3f}@f{iyf}  maxback y={rc[iyb][1]:+.3f}@f{iyb}  maxright x={rc[ixr][0]:+.3f}@f{ixr}  maxleft x={rc[ixl][0]:+.3f}@f{ixl}  top z={rc[ih][2]:+.3f}@f{ih} low z={rc[il][2]:+.3f}@f{il}")
        # feet world displacement (step)
        print(f"  foot drift from f0: L net=({lf[-1][0]-lf[0][0]:+.3f},{lf[-1][1]-lf[0][1]:+.3f}) max={max(lfd):.3f}@f{max(range(nf),key=lambda i:lfd[i])}   R net=({rf[-1][0]-rf[0][0]:+.3f},{rf[-1][1]-rf[0][1]:+.3f}) max={max(rfd):.3f}@f{max(range(nf),key=lambda i:rfd[i])}")
    return dict(anim=anim, frames=frames, com=com, rh=rh, lh=lh, rf=rf, lf=lf, nf=nf, rspd=rspd, lspd=lspd, fr=fr)


def track_sig(anim):
    blk = anim["blocks"][0]
    out = []
    for i in range(anim["ntracks"]):
        r = blk.rot[i]
        if r.kind == "static":
            out.append(("s", tuple(round(x, 4) for x in r.sample(0.0))))
        else:
            # sample at a few fractions for a content hash
            n = anim["nframes"] - 1
            out.append(("d", tuple(tuple(round(x, 3) for x in r.sample(float(f))) for f in (0, n // 4, n // 2, n * 3 // 4, n))))
    return out


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "diff":
        sigs = {}
        anims = {}
        for conv, src in CLIPS:
            a = H.parse_anim_xml(os.path.join(XML, src + ".xml")); anims[conv] = a; sigs[conv] = track_sig(a)
        names = [c for c, _ in CLIPS]
        print("Pairwise differing rotation tracks (count, track indices):")
        for i in range(len(names)):
            for j in range(i + 1, len(names)):
                a, b = sigs[names[i]], sigs[names[j]]
                n = min(len(a), len(b))
                diff = [k for k in range(n) if a[k] != b[k]]
                if len(diff) <= 40:
                    print(f"  {names[i]:32s} vs {names[j]:32s}: {len(diff):2d} diff  {diff[:40]}")
        # compare walk duplicates byte-for-byte with run
        for run, walk in [("2hm_runfwdattackleft", "2hm_walkfwdattackleft"), ("2hm_runfwdattackright", "2hm_walkfwdattackright"),
                          ("2hm_runbwdattackleft", "2hm_walkbwdattackleft"), ("2hm_runbwdattackright", "2hm_walkbwdattackright"),
                          ("2hm_runleftattackleft", "2hm_walkleftattackleft"), ("2hm_runleftattackright", "2hm_walkleftattackright"),
                          ("2hm_runrightattackleft", "2hm_walkrightattackleft"), ("2hm_runrightattackrt", "2hm_walkrtattackright")]:
            p1 = os.path.join(ROOT, "_work/anim2h/data/meshes/actors/character/animations", run + ".hkx")
            p2 = os.path.join(ROOT, "_work/anim2h/data/meshes/actors/character/animations", walk + ".hkx")
            print(f"  {run} == {walk}: {open(p1,'rb').read() == open(p2,'rb').read()}")
    else:
        for conv, src in CLIPS:
            analyze(conv, src)
