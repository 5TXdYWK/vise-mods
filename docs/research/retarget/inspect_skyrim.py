import os, sys, math, json
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "VI-Katana", "converter"))
import hkx_to_vian as H
import rdr_to_vian as V

skel = H.load_skeleton(os.path.join(ROOT, "VI-Katana", "converter", "skyrimse_skeleton.json"))
names, parents, rest, rest_pos = skel
gta_to_src = H.build_map(names)
world_rot = H.world_rotations(parents, rest)

def fmt(v):
    return "(%+.2f,%+.2f,%+.2f)" % tuple(round(x, 3) for x in v)

print("bone                 srcidx local_child_dir            local_dir_world          WrefX(world)             WrefY                    WrefZ")
for name, alt, child in V.BONES:
    si = gta_to_src.get(name)
    if si is None:
        print(name, "UNMAPPED"); continue
    # find mapped child
    idx = V.INDEX[name]
    ci = None
    cur = name
    for _ in range(64):
        ch = V.BONES[V.INDEX[cur]][2]
        if ch is None: break
        c = gta_to_src.get(ch)
        if c is not None and c != gta_to_src.get(cur):
            ci = c; break
        cur = ch
    if ci is None:
        l = None; d = None
    else:
        d = [rest_pos[ci][k] - rest_pos[si][k] for k in range(3)]
        ln = math.sqrt(sum(v*v for v in d)); d = [v/ln for v in d]
        l = H.qrot(H.qconj(world_rot[si]), tuple(d))
    W = world_rot[si]
    X = H.qrot(W, (1,0,0)); Y = H.qrot(W, (0,1,0)); Z = H.qrot(W, (0,0,1))
    print(f"{name:22s} {si:3d} {fmt(l) if l else '        -           '}  {fmt(d) if d else '          -          '}  {fmt(X)} {fmt(Y)} {fmt(Z)}")
