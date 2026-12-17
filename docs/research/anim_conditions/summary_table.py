"""Compact per-clip summary (metres, degrees) for REPORT.md."""
import os, sys, math
sys.path.insert(0, os.path.dirname(__file__))
import analyze_clips as A

def yaw_at(conv, d):
    fr = d["frames"]
    lua = A.I_LUA; rua = A.I_RUA
    def yaw(i):
        rx = fr[i][rua][0][0] - fr[i][lua][0][0]; ry = fr[i][rua][0][1] - fr[i][lua][0][1]
        n = math.hypot(rx, ry) or 1.0
        fx, fy = -ry / n, rx / n
        return math.degrees(math.atan2(fx, fy))
    y0 = yaw(0)
    out = []
    for i in range(len(fr)):
        a = yaw(i) - y0
        while a > 180: a -= 360
        while a < -180: a += 360
        out.append(a)
    return out

print("| clip (source) | frames / dur | COM range x,y,z (m) | COM peak lunge (m, dir deg: 0=fwd +90=right) | strike f/t | hand spd R/L m/s | body yaw min..max (strike) | foot relCOM span x / y (L; R) m |")
print("|---|---|---|---|---|---|---|---|")
for conv, src in A.CLIPS:
    d = A.analyze(conv, src, verbose=False)
    com, lf, rf, lh, rh, nf = d["com"], d["lf"], d["rf"], d["lh"], d["rh"], d["nf"]
    rng = [(max(p[k] for p in com) - min(p[k] for p in com)) / 100 for k in range(3)]
    disp = [math.hypot(com[i][0] - com[0][0], com[i][1] - com[0][1]) / 100 for i in range(nf)]
    im = max(range(nf), key=lambda i: disp[i])
    dx = com[im][0] - com[0][0]; dy = com[im][1] - com[0][1]
    ang = math.degrees(math.atan2(dx, dy)) if disp[im] > 0.02 else None
    yaws = yaw_at(conv, d)
    fr = d["fr"]; dt = 1 / 30
    rsp = d["rspd"][fr] / 100; lsp = d["lspd"][fr] / 100
    def span(foot):
        xs = [(foot[i][0] - com[i][0]) / 100 for i in range(nf)]
        ys = [(foot[i][1] - com[i][1]) / 100 for i in range(nf)]
        return (max(xs) - min(xs), max(ys) - min(ys))
    lx, ly = span(lf); rx, ry = span(rf)
    lung = f"{disp[im]:.2f} @f{im}" + (f" ({ang:+.0f}deg)" if ang is not None else "")
    print(f"| {conv} ({src}) | {nf}/{dt*(nf-1):.2f}s | {rng[0]:.2f}, {rng[1]:.2f}, {rng[2]:.2f} | {lung} | f{fr} ({fr*dt:.2f}s) | {rsp:.1f}/{lsp:.1f} | {min(yaws):+.0f}..{max(yaws):+.0f} ({yaws[fr]:+.0f}) | L {lx:.2f}/{ly:.2f}; R {rx:.2f}/{ry:.2f} |")
