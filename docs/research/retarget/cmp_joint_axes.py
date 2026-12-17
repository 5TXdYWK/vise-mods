import os, sys, math, glob
sys.path.insert(0, os.path.dirname(__file__))
from vianlib import *

KAT = r"VI-Katana/scripts/vi_katana/poses"
RDR = os.path.join(ROOT, "_work", "release_update", "scripts", "vi_emotes", "poses")

def rot_axis_angle(q):
    q = qnorm(q)
    if q[3] < 0: q = tuple(-x for x in q)
    ang = 2*math.degrees(math.acos(max(-1.0, min(1.0, q[3]))))
    s = math.sqrt(max(0.0, 1 - q[3]*q[3]))
    if s < 1e-6: return (0, 0, 1), 0.0
    return (q[0]/s, q[1]/s, q[2]/s), ang

def jstats(clips, label):
    print(f"\n== {label} ==")
    pairs = [("L_UpperArm","L_Forearm"),("R_UpperArm","R_Forearm"),
             ("L_Thigh","L_Calf"),("R_Thigh","R_Calf"),
             ("L_Calf","L_Foot"),("R_Calf","R_Foot"),
             ("L_Foot","L_Toe0"),("R_Foot","R_Toe0"),
             ("L_Forearm","L_Hand"),("R_Forearm","R_Hand"),
             ("L_Hand","L_Finger10"),("R_Hand","R_Finger10"),
             ("Spine_Root","Spine0"),("Spine0","Spine1"),("Spine1","Spine2"),("Spine2","Spine6"),
             ("Spine6","Neck0"),("Neck0","Neck2"),("Neck2","Head"),
             ("L_Clavicle","L_UpperArm"),("R_Clavicle","R_UpperArm")]
    for a, b in pairs:
        acc = [0.0, 0.0, 0.0]; wsum = 0.0; n = 0; angs = []
        for c in clips:
            for f in range(0, c.frames, max(1, c.frames//12)):
                qa = c.q(f, "SKEL_" + a); qb = c.q(f, "SKEL_" + b)
                ax, ang = rot_axis_angle(qnorm(qmul(qconj(qa), qb)))
                if ang < 2: continue
                w = ang
                for k in range(3): acc[k] += abs(ax[k]) * w
                wsum += w; n += 1; angs.append(ang)
        if wsum == 0: continue
        comp = [x/wsum for x in acc]
        print(f"  {a:12s}->{b:10s} n={n:4d} mean|axis|=({comp[0]:.2f},{comp[1]:.2f},{comp[2]:.2f}) med_ang={sorted(angs)[len(angs)//2]:5.1f}")

if __name__ == "__main__":
    kclips = [Clip(os.path.join(KAT, f)) for f in sorted(os.listdir(KAT)) if f.endswith(".vian")]
    rclips = [Clip(os.path.join(RDR, f)) for f in sorted(os.listdir(RDR)) if f.endswith(".vian")][:6]
    jstats(rclips, "RDR2 native (6 clips)")
    jstats(kclips, "converted 2H katana (14 clips)")
