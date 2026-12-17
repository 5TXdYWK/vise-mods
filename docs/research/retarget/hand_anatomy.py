import os, sys, math, glob
sys.path.insert(0, os.path.dirname(__file__))
from vianlib import *

RDR = sorted(glob.glob(os.path.join(ROOT, "_work", "release_update", "scripts", "vi_emotes", "poses", "*.vian")))
KAT = os.path.join(ROOT, "VI-Katana", "scripts", "vi_katana", "poses")
RDR = [Clip(p) for p in RDR if os.path.basename(p) in ("takethel.vian", "bestmates.vian", "6foot7foot.vian", "jump.vian", "redred.vian", "pinkyup.vian", "pekorap.vian", "mikumiku.vian")]
KATS = [Clip(os.path.join(KAT, f)) for f in sorted(os.listdir(KAT)) if f.endswith(".vian")]

def avg_dirs(clips, hand, fingers, step=5):
    res = {}
    for fn in fingers:
        acc = [0.0, 0.0, 0.0]; n = 0
        for c in clips:
            for f in range(0, c.frames, step):
                qh = c.q(f, hand); qf = c.q(f, "SKEL_" + fn)
                d = qrot(qnorm(qmul(qconj(qh), qf)), (1, 0, 0))
                for k in range(3): acc[k] += d[k]
                n += 1
        res[fn] = tuple(x/n for x in acc)
    return res

print("Native RDR2: finger direction (bone +X) expressed in Hand local frame (mean over frames):")
for side in "LR":
    hand = f"SKEL_{side}_Hand"
    r = avg_dirs(RDR, hand, [f"{side}_Finger10", f"{side}_Finger20", f"{side}_Finger30", f"{side}_Finger40", f"{side}_Finger01"])
    print(f"  {hand}: " + "  ".join(f"{k.split('_')[-1]}={tuple(round(x,2) for x in v)}" for k, v in r.items()))

# Skyrim rest hand: finger dirs in hand local, and after Q_c mapping (X->Z, Y->Y, Z->-X)
sys.path.insert(0, os.path.join(ROOT, "VI-Katana", "converter"))
import hkx_to_vian as H
names, parents, rest, rpos = H.load_skeleton(os.path.join(ROOT, "VI-Katana", "converter", "skyrimse_skeleton.json"))
W = H.world_rotations(parents, rest)
gta_to_src = H.build_map(names)
idx = {n: i for i, n in enumerate(names)}
print("\nSkyrim rest: finger direction in Hand local frame, raw and after Q_c (X->Z,Y->Y,Z->-X):")
# Qc mapping from source local to our q local: q = W * Qc, so vector in q-local = Qc^-1 * (v in src-local). Qc: X->Z, Y->Y, Z->-X. Qc^-1: X->-Z? q-local of src-local vector (x,y,z) = (x along? ) compute: Qc maps e_x->e_z, e_y->e_y, e_z->-e_x => Qc^-1 maps e_x-> -e_z, e_y->e_y, e_z->e_x.
def qc_inv(v):
    return (v[2], v[1], -v[0])
for side in "LR":
    hand = f"SKEL_{side}_Hand"; hi = gta_to_src[hand]; Wh = W[hi]
    print(f"  {hand}:")
    for fn in [f"SKEL_{side}_Finger10", f"SKEL_{side}_Finger20", f"SKEL_{side}_Finger30", f"SKEL_{side}_Finger40", f"SKEL_{side}_Finger01"]:
        fi = idx.get(fn)
        if fi is None: continue
        d = [rpos[fi][k] - rpos[hi][k] for k in range(3)]
        ln = math.sqrt(sum(x*x for x in d)); d = [x/ln for x in d]
        l = H.qrot(H.qconj(Wh), tuple(d))
        print(f"    {fn.split('_')[-1]}: raw=({l[0]:+.2f},{l[1]:+.2f},{l[2]:+.2f})  qlocal=({qc_inv(l)[0]:+.2f},{qc_inv(l)[1]:+.2f},{qc_inv(l)[2]:+.2f})")
