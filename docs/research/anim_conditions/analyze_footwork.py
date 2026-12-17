"""Footwork + hand-path metrics for each 2H clip (metres, model space x right/y fwd/z up)."""
import os, sys, math
sys.path.insert(0, os.path.dirname(__file__))
import analyze_clips as A

nf_of = lambda c: 61 if c not in ("katana_attack_power", "katana_attack_power_forward", "katana_attack_power_left", "katana_attack_power_right") else None

def metrics(conv, src):
    d = A.analyze(conv, src, verbose=False)
    com, lf, rf, lh, rh, nf = d["com"], d["lf"], d["rf"], d["lh"], d["rh"], d["nf"]
    out = {}
    for name, foot in [("Lfoot", lf), ("Rfoot", rf)]:
        # foot relative to COM (m)
        rel = [tuple((foot[i][k] - com[i][k]) / 100.0 for k in range(3)) for i in range(nf)]
        world = [tuple(foot[i][k] / 100.0 for k in range(3)) for i in range(nf)]
        zmin = min(p[2] for p in rel)
        # planted frames: within 3cm of foot's lowest point (relative height)
        planted = [i for i in range(nf) if rel[i][2] <= zmin + 0.03]
        # contiguous planted segments
        segs = []
        for i in planted:
            if segs and i == segs[-1][-1] + 1:
                segs[-1].append(i)
            else:
                segs.append([i])
        segs = [s for s in segs if len(s) >= 3]
        # during the longest planted segment: slide velocity relative to COM
        slide = None
        if segs:
            s = max(segs, key=len)
            a, b = s[0], s[-1]
            dx = rel[b][0] - rel[a][0]; dy = rel[b][1] - rel[a][1]
            slide = (a, b, dx, dy)
        # xy extents relative COM (for whole clip)
        xmin = min(p[0] for p in rel); xmax = max(p[0] for p in rel)
        ymin = min(p[1] for p in rel); ymax = max(p[1] for p in rel)
        # world foot displacement (relative to frame 0) net, amplitude
        out[name] = dict(rel=rel, slide=slide, x=(xmin, xmax), y=(ymin, ymax), zmin=zmin, segs=segs)
    return d, out

def hand_az(hand, com, nf):
    rows = []
    for i in range(nf):
        x = (hand[i][0] - com[i][0]) / 100.0; y = (hand[i][1] - com[i][1]) / 100.0; z = (hand[i][2] - com[i][2]) / 100.0
        rows.append((x, y, z, math.degrees(math.atan2(x, y))))
    return rows

if __name__ == "__main__":
    which = sys.argv[1] if len(sys.argv) > 1 else "all"
    for conv, src in A.CLIPS:
        if which == "run" and "run_" not in conv and "sprint" not in conv:
            continue
        if which == "neutral" and ("run_" in conv or "sprint" in conv):
            continue
        d, m = metrics(conv, src); nf = d["nf"]; com, lh, rh = d["com"], d["lh"], d["rh"]
        print("=" * 96)
        print(f"{conv}  ({src})  frames={nf}")
        for name in ("Lfoot", "Rfoot"):
            f = m[name]
            s = f["slide"]
            st = f"planted f{s[0]}-f{s[1]} slide_rel_xy=({s[2]:+.3f},{s[3]:+.3f}) m" if s else "no planted segment"
            print(f"  {name}: relCOM x=[{f['x'][0]:+.2f},{f['x'][1]:+.2f}] y=[{f['y'][0]:+.2f},{f['y'][1]:+.2f}] lowest_z={f['zmin']:+.2f}  {st}")
            # world foot net displacement and mid-flight frames (highest z)
            rel = f["rel"]
            hi = max(range(nf), key=lambda i: rel[i][2])
            print(f"          high point relCOM=({rel[hi][0]:+.2f},{rel[hi][1]:+.2f},{rel[hi][2]:+.2f}) @f{hi}")
        # feet vs COM world: ratio of stride amplitude along x vs y per foot (world x/y)
        print("  footplants(world x,y m): L=" + ",".join(f"f{seg[0]}..{seg[-1]} ({sum(m['Lfoot']['rel'][i][0] for i in seg)/len(seg):+.2f},{sum(m['Lfoot']['rel'][i][1] for i in seg)/len(seg):+.2f})" for seg in m["Lfoot"]["segs"]) if False else "")
        # torso lean: head relative to COM compared to frame 0 (y forward)
        fr = d["frames"]
    # Detailed hand trace for selected clips
    if which in ("hands", "all"):
        for conv, src in A.CLIPS:
            if conv not in ("katana_attack_right", "katana_attack_left", "katana_attack_power", "katana_attack_power_forward", "katana_attack_power_left", "katana_attack_power_right", "katana_attack_sprint"):
                continue
            d = A.analyze(conv, src, verbose=False); nf = d["nf"]
            for label, hand in (("R", d["rh"]), ("L", d["lh"])):
                rows = hand_az(hand, d["com"], nf)
                spd = []
                for i in range(nf):
                    a = rows[max(0, i - 1)]; b = rows[min(nf - 1, i + 1)]
                    vx = (b[0] - a[0]) * 15; vy = (b[1] - a[1]) * 15; vz = (b[2] - a[2]) * 15
                    spd.append((math.sqrt(vx * vx + vy * vy + vz * vz), vx, vy, vz))
                sp = max(range(nf), key=lambda i: spd[i][0])
                # windup = farthest behind COM before strike, follow = 6 frames after
                pre = range(0, max(1, sp))
                wu = max(pre, key=lambda i: -rows[i][1] + 0.3 * rows[i][2]) if pre else sp
                fol = min(nf - 1, sp + 5)
                print(f"{conv:28s} {label}hand strike f{sp} ({sp/30:.2f}s) speed={spd[sp][0]:.1f}m/s v=({spd[sp][1]:+.1f},{spd[sp][2]:+.1f},{spd[sp][3]:+.1f}) "
                      f"path x: windup f{wu} x={rows[wu][0]:+.2f} -> strike x={rows[sp][0]:+.2f} -> f{fol} x={rows[fol][0]:+.2f}   y: {rows[wu][1]:+.2f}->{rows[sp][1]:+.2f}->{rows[fol][1]:+.2f}  z: {rows[wu][2]:+.2f}->{rows[sp][2]:+.2f}->{rows[fol][2]:+.2f}")
