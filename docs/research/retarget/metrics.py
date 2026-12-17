"""Compare a directory of converted .vian clips against RAGE native roll conventions."""
import os, sys, math, glob, statistics
sys.path.insert(0, os.path.dirname(__file__))
from vianlib import *

RDR = sorted(glob.glob(os.path.join(ROOT, "_work", "release_update", "scripts", "vi_emotes", "poses", "*.vian")))


def ra(q):
    q = qnorm(q)
    if q[3] < 0: q = tuple(-x for x in q)
    ang = 2*math.degrees(math.acos(max(-1, min(1, q[3]))))
    s = math.sqrt(max(0.0, 1 - q[3]*q[3]))
    ax = (0, 0, 1) if s < 1e-6 else (q[0]/s, q[1]/s, q[2]/s)
    return ax, ang


def local_axis_stats(clips, par, ch):
    acc = [0.0, 0.0, 0.0]; wsum = 0.0; angs = []
    for c in clips:
        for f in range(0, c.frames, max(1, c.frames//12)):
            q = qnorm(qmul(qconj(c.q(f, par)), c.q(f, ch)))
            ax, ang = ra(q)
            if ang < 0.5: continue
            for k in range(3): acc[k] += abs(ax[k]) * ang
            wsum += ang; angs.append(ang)
    if wsum == 0: return None
    angs.sort()
    return [x/wsum for x in acc], angs[len(angs)//2], max(angs)


def report(dirpath, label):
    clips = [Clip(p) for p in sorted(glob.glob(os.path.join(dirpath, "*.vian")))]
    rdr = [Clip(p) for p in RDR]
    print(f"\n===== {label}: {len(clips)} clips =====")
    print("joint local-rotation axes (mean |x y z|, median/max angle deg):")
    pairs = [("L_UpperArm","L_Forearm"),("R_UpperArm","R_Forearm"),
             ("L_Thigh","L_Calf"),("R_Thigh","R_Calf"),
             ("L_Calf","L_Foot"),("R_Calf","R_Foot"),
             ("L_Foot","L_Toe0"),("R_Foot","R_Toe0"),
             ("L_Forearm","L_Hand"),("R_Forearm","R_Hand"),
             ("L_Hand","L_Finger10"),("R_Hand","R_Finger10"),
             ("L_Hand","L_Finger20"),("R_Hand","R_Finger20"),
             ("L_Hand","L_Finger30"),("R_Hand","R_Finger30"),
             ("L_Hand","L_Finger40"),("R_Hand","R_Finger40"),
             ("L_Finger10","L_Finger11"),("R_Finger10","R_Finger11"),
             ("L_Finger20","L_Finger21"),("R_Finger20","R_Finger21")]
    for a, b in pairs:
        na = local_axis_stats(rdr, "SKEL_"+a, "SKEL_"+b)
        ca = local_axis_stats(clips, "SKEL_"+a, "SKEL_"+b)
        if ca is None or na is None: continue
        print(f"  {a:12s}->{b:10s} clip |{ca[0][0]:.2f} {ca[0][1]:.2f} {ca[0][2]:.2f}| med {ca[1]:6.1f} max {ca[2]:6.1f}   native |{na[0][0]:.2f} {na[0][1]:.2f} {na[0][2]:.2f}| med {na[1]:6.1f} max {na[2]:6.1f}")

    # spine root X direction relative body (pelvis up) and angle vs spine0 X
    def body(c, f):
        qp = c.q(f, "SKEL_Pelvis")
        return qrot(qp, (0, 1, 0)), qrot(qp, (-1, 0, 0)), qrot(qp, (0, 0, 1))  # fwd right
    sr_errs = []; sr_up = []
    for c in clips:
        for f in range(0, c.frames, max(1, c.frames//10)):
            fwd, right, down = body(c, f)
            up = (-down[0], -down[1], -down[2])
            x_sr = qrot(c.q(f, "SKEL_Spine_Root"), (1, 0, 0))
            x_sp0 = qrot(c.q(f, "SKEL_Spine0"), (1, 0, 0))
            ang = math.degrees(math.acos(max(-1, min(1, sum(a*b for a, b in zip(x_sr, x_sp0))))))
            sr_errs.append(ang)
            sr_up.append(math.degrees(math.acos(max(-1, min(1, sum(a*b for a, b in zip(x_sr, up)))))))
    print(f"Spine_Root X vs Spine0 X: median {statistics.median(sr_errs):.1f} deg, max {max(sr_errs):.1f} deg; vs body up: median {statistics.median(sr_up):.1f}")
    # same for native
    rerrs = []; rup = []
    for c in rdr:
        for f in range(0, c.frames, max(1, c.frames//10)):
            qp = c.q(f, "SKEL_Pelvis")
            up = qrot(qp, (1, 0, 0)); up = (-up[0], -up[1], -up[2])
            x_sr = qrot(c.q(f, "SKEL_Spine_Root"), (1, 0, 0))
            x_sp0 = qrot(c.q(f, "SKEL_Spine0"), (1, 0, 0))
            rerrs.append(math.degrees(math.acos(max(-1, min(1, sum(a*b for a, b in zip(x_sr, x_sp0)))))))
            rup.append(math.degrees(math.acos(max(-1, min(1, sum(a*b for a, b in zip(x_sr, up)))))))
    print(f"  native RDR2: Spine_Root X vs Spine0 X: median {statistics.median(rerrs):.1f} deg; vs body up median {statistics.median(rup):.1f}")

    # wrist local rotation angles (Forearm^-1 Hand) and elbow twist (axis x component)
    for side in "LR":
        wa = []
        for c in clips:
            for f in range(0, c.frames, max(1, c.frames//12)):
                ax, ang = ra(qnorm(qmul(qconj(c.q(f, f"SKEL_{side}_Forearm")), c.q(f, f"SKEL_{side}_Hand"))))
                wa.append(ang)
        wa.sort()
        print(f"{side} wrist local angle: median {wa[len(wa)//2]:.1f} deg, p90 {wa[int(len(wa)*0.9)]:.1f}, max {wa[-1]:.1f}")
    # elbow local twist about forearm axis: decompose local rotation UpperArm^-1 Forearm into twist about X vs bend about Z
    for side in "LR":
        offs = []
        for c in clips:
            for f in range(0, c.frames, max(1, c.frames//12)):
                q = qnorm(qmul(qconj(c.q(f, f"SKEL_{side}_UpperArm")), c.q(f, f"SKEL_{side}_Forearm")))
                ax, ang = ra(q)
                # angle off pure Z: asin(|ax.x|) + asin(|ax.y|) approx
                off = math.degrees(math.asin(min(1, math.hypot(ax[0], ax[1])))) * ang / 57.2958
                offs.append(off)
        offs.sort()
        print(f"{side} elbow off-Z-axis rotation component: median {offs[len(offs)//2]:.1f} deg, p90 {offs[int(len(offs)*0.9)]:.1f}, max {offs[-1]:.1f}")

    # hand palm normal local check: compute from hand/finger rest? Can't from clip alone.
    # Check finger local rotations Hand^-1 Finger10: twist angle about X (should be near +-83..113 native)
    for side in "LR":
        angs = []; dev = []
        for c in clips:
            for f in range(0, c.frames, max(1, c.frames//12)):
                q = qnorm(qmul(qconj(c.q(f, f"SKEL_{side}_Hand")), c.q(f, f"SKEL_{side}_Finger10")))
                ax, ang = ra(q); angs.append(ang); dev.append(math.degrees(math.asin(min(1, math.hypot(ax[1], ax[2])))))
        print(f"{side} Hand->Finger10: angle median {statistics.median(angs):.1f} deg, axis off-X median {statistics.median(dev):.1f} deg")


if __name__ == "__main__":
    report(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else sys.argv[1])
