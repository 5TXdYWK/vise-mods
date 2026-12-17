"""Per-frame foot/COM trace + stance-slide direction estimate for the directional clips."""
import os, sys, math
sys.path.insert(0, os.path.dirname(__file__))
import analyze_clips as A

def trace(conv, src, stride=4):
    d = A.analyze(conv, src, verbose=False)
    com, lf, rf, lh, rh, nf = d["com"], d["lf"], d["rf"], d["lh"], d["rh"], d["nf"]
    print("=" * 100)
    print(conv, "<-", src, f"frames={nf}")
    # world ground z per foot
    gz_l = min(p[2] for p in lf); gz_r = min(p[2] for p in rf)
    print("  f  | COM xy (m)   | Lfoot relCOM xyz     z-ground | Rfoot relCOM xyz     z-ground | body yaw")
    for i in list(range(0, nf, stride)) + [nf - 1]:
        lx = (lf[i][0] - com[i][0]) / 100; ly = (lf[i][1] - com[i][1]) / 100; lz = (lf[i][2] - gz_l) / 100
        rx = (rf[i][0] - com[i][0]) / 100; ry = (rf[i][1] - com[i][1]) / 100; rz = (rf[i][2] - gz_r) / 100
        cx = (com[i][0] - com[0][0]) / 100; cy = (com[i][1] - com[0][1]) / 100
        print(f"  {i:2d} | ({cx:+.2f},{cy:+.2f}) | ({lx:+.2f},{ly:+.2f},{lz:+.2f}) {lz:+.3f} | ({rx:+.2f},{ry:+.2f},{rz:+.2f}) {rz:+.3f}")
    # Stance slide estimate: for each foot, frames where height above its ground minimum < 0.035m;
    # compute relative-to-COM xy displacement over those frames (start->end of each stance run)
    def stance_slide(foot, gz):
        stance = [i for i in range(nf) if (foot[i][2] - gz) / 100 < 0.035]
        segs = []
        for i in stance:
            if segs and i == segs[-1][-1] + 1: segs[-1].append(i)
            else: segs.append([i])
        res = []
        for s in segs:
            if len(s) >= 3:
                a, b = s[0], s[-1]
                dx = ((foot[b][0] - com[b][0]) - (foot[a][0] - com[a][0])) / 100
                dy = ((foot[b][1] - com[b][1]) - (foot[a][1] - com[a][1])) / 100
                res.append((a, b, dx, dy))
        return res
    print("  low-foot (contact) relative slides (start,end,dx,dy):")
    for name, foot, gz in (("L", lf, gz_l), ("R", rf, gz_r)):
        ss = stance_slide(foot, gz)
        print(f"    {name}: " + "  ".join(f"[f{a}-{b}: {dx:+.2f},{dy:+.2f}]" for a, b, dx, dy in ss))
    # overall foot xy ranges relative COM
    for name, foot in (("L", lf), ("R", rf)):
        xs = [(foot[i][0] - com[i][0]) / 100 for i in range(nf)]
        ys = [(foot[i][1] - com[i][1]) / 100 for i in range(nf)]
        print(f"    {name} relCOM range: x [{min(xs):+.2f},{max(xs):+.2f}] span {max(xs)-min(xs):.2f}   y [{min(ys):+.2f},{max(ys):+.2f}] span {max(ys)-min(ys):.2f}")

if __name__ == "__main__":
    only = sys.argv[1] if len(sys.argv) > 1 else None
    for conv, src in A.CLIPS:
        if only and only not in conv: continue
        trace(conv, src, stride=int(sys.argv[2]) if len(sys.argv) > 2 else 4)
