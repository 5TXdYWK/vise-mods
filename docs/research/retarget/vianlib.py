"""Scratch .vian v3 reader/writer + quaternion helpers for retarget analysis."""
import math, struct, os, sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "VI-Katana", "converter"))
import rdr_to_vian as V

BONES = V.BONES
INDEX = V.INDEX
NAMES = [b[0] for b in BONES]


def qmul(a, b):
    ax, ay, az, aw = a; bx, by, bz, bw = b
    return (aw*bx + ax*bw + ay*bz - az*by, aw*by - ax*bz + ay*bw + az*bx,
            aw*bz + ax*by - ay*bx + az*bw, aw*bw - ax*bx - ay*by - az*bz)


def qconj(q):
    return (-q[0], -q[1], -q[2], q[3])


def qnorm(q):
    l = math.sqrt(sum(x*x for x in q)) or 1.0
    return tuple(x / l for x in q)


def qrot(q, v):
    x, y, z, w = q; vx, vy, vz = v
    tx = 2*(y*vz - z*vy); ty = 2*(z*vx - x*vz); tz = 2*(x*vy - y*vx)
    return (vx + w*tx + y*tz - z*ty, vy + w*ty + z*tx - x*tz, vz + w*tz + x*ty - y*tx)


def axis_angle(ax, rad):
    l = math.sqrt(sum(x*x for x in ax)) or 1.0
    s = math.sin(0.5*rad) / l
    return (ax[0]*s, ax[1]*s, ax[2]*s, math.cos(0.5*rad))


def from_to(a, b):
    d = sum(x*y for x, y in zip(a, b))
    if d < -0.999999:
        ax = (1.0, 0.0, 0.0) if abs(a[0]) < 0.9 else (0.0, 1.0, 0.0)
        c = (a[1]*ax[2]-a[2]*ax[1], a[2]*ax[0]-a[0]*ax[2], a[0]*ax[1]-a[1]*ax[0])
        return qnorm((c[0], c[1], c[2], 0.0))
    c = (a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0])
    return qnorm((c[0], c[1], c[2], 1.0 + d))


def from_columns(c0, c1, c2):
    m00, m10, m20 = c0; m01, m11, m21 = c1; m02, m12, m22 = c2
    tr = m00 + m11 + m22
    if tr > 0:
        s = math.sqrt(tr + 1.0) * 2
        q = ((m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s, 0.25 * s)
    elif m00 > m11 and m00 > m22:
        s = math.sqrt(1.0 + m00 - m11 - m22) * 2
        q = (0.25 * s, (m01 + m10) / s, (m02 + m20) / s, (m21 - m12) / s)
    elif m11 > m22:
        s = math.sqrt(1.0 + m11 - m00 - m22) * 2
        q = ((m01 + m10) / s, 0.25 * s, (m12 + m21) / s, (m02 - m20) / s)
    else:
        s = math.sqrt(1.0 + m22 - m00 - m11) * 2
        q = ((m02 + m20) / s, (m12 + m21) / s, 0.25 * s, (m10 - m01) / s)
    return qnorm(q)


def qang(a, b):
    d = abs(sum(x*y for x, y in zip(qnorm(a), qnorm(b))))
    return 2.0 * math.acos(min(1.0, d)) * 57.29577951308232


def twist_about(q, axis):
    """Angle (rad) of q's rotation component about world axis (twist), q normalized."""
    q = qnorm(q)
    if q[3] < 0:
        q = tuple(-x for x in q)
    # q = twist * swing; twist axis = axis: project vector part onto axis
    p = sum(q[i] * axis[i] for i in range(3))
    # decompose q = (cos(h), sin(h)*axis) * q_swing, where q_swing has zero vector component along axis
    # q_swing = conj(twist) * q
    h = math.atan2(p, q[3])
    return 2.0 * h


class Clip:
    def __init__(self, path):
        d = open(path, "rb").read()
        assert d[:4] == b"VIAN"
        ver, fps, frames, nb, loop, loop_start, flags = struct.unpack_from("<IfIIIII", d, 4)
        self.path = path
        self.ver, self.fps, self.frames, self.nb, self.loop, self.loop_start, self.flags = ver, fps, frames, nb, loop, loop_start, flags
        self.body = struct.unpack_from("<9f", d, 32)
        off = 32 + 36
        self.entries = []
        for _ in range(nb):
            tag, alt, par, ch, fl, dx, dy, dz = struct.unpack_from("<IIiiI3f", d, off)
            off += 32
            self.entries.append(dict(tag=tag, alt=alt, par=par, ch=ch, flags=fl, dir=(dx, dy, dz)))
        self.data = []
        for f in range(frames):
            vals = struct.unpack_from("<%df" % (3 + 4*nb), d, off)
            off += (3 + 4*nb) * 4
            qs = [tuple(vals[3+4*i:7+4*i]) for i in range(nb)]
            self.data.append((tuple(vals[:3]), qs))
        assert off == len(d), (off, len(d))
        self.tag_index = {e["tag"]: i for i, e in enumerate(self.entries)}
        self.e = {NAMES[i]: i for i in range(len(BONES))}

    def by_name(self, name):
        return self.tag_index.get(V.joaat(name))

    def q(self, frame, name):
        i = self.by_name(name)
        return self.data[frame][1][i] if i is not None else (0, 0, 0, 1)

    def off(self, frame):
        return self.data[frame][0]


def write_clip(path, template, frames_q, offsets, flags=None, body=None, entries=None, loop=0, loop_start=0, fps=30.0):
    f = open(path, "wb")
    body = body if body is not None else template.body
    entries = entries if entries is not None else template.entries
    flags = template.flags if flags is None else flags
    f.write(b"VIAN" + struct.pack("<IfIIIII", 3, fps, len(frames_q), len(entries), loop, loop_start, flags))
    f.write(struct.pack("<9f", *body))
    for e in entries:
        f.write(struct.pack("<IIiiI3f", e["tag"], e["alt"], e["par"], e["ch"], e["flags"], *e["dir"]))
    for (ox, oy, oz), qs in zip(offsets, frames_q):
        f.write(struct.pack("<3f", ox, oy, oz))
        for q in qs:
            f.write(struct.pack("<4f", *q))
    f.close()


def basis_from_q(first_frame):
    """Body basis (right, fwd, up) of a clip's first frame using bone X directions."""
    return None


if __name__ == "__main__":
    c = Clip(sys.argv[1])
    print(c.path, "frames", c.frames, "loop", c.loop, "entries", c.nb, "flags", c.flags)
    for nm in ["SKEL_Pelvis", "SKEL_Spine_Root", "SKEL_Spine2", "SKEL_Neck0", "SKEL_Head", "SKEL_L_Clavicle",
               "SKEL_L_UpperArm", "SKEL_L_Forearm", "SKEL_L_Hand", "SKEL_R_UpperArm", "SKEL_R_Hand",
               "SKEL_L_Thigh", "SKEL_L_Calf", "SKEL_L_Foot", "SKEL_L_Toe0", "SKEL_R_Foot"]:
        i = c.by_name(nm)
        if i is None:
            print("  missing", nm); continue
        q = c.data[0][1][i]
        print(f"  {nm:20s} q0={tuple(round(x,3) for x in q)} X={tuple(round(x,2) for x in qrot(q,(1,0,0)))} Y={tuple(round(x,2) for x in qrot(q,(0,1,0)))} Z={tuple(round(x,2) for x in qrot(q,(0,0,1)))}")
