"""Convert Skyrim SE/LE sword attack HKX files to VI Emotes .vian (v3/v4) clips.

Input: hkaSplineCompressedAnimation XML produced by `hkxconv convert <hkx> <xml>`
(https://www.nexusmods.com/skyrimspecialedition/mods/81744; any Skyrim SE HKX -> XML
dumper that emits the same Havok tag format works). Binary HKX is converted through
`hkxconv` when that tool sits next to this script or is passed with --hkxconv.
Skyrim LE clips (hk_2010, e.g. the 2H katana attack set) have no track-name
annotations and no binding bone-index map: their tracks follow the NPC skeleton
bone order (99 tracks = full skeleton; 97-track clips omit the two camera bones).

The decoder follows the hkaSplineCompressedAnimation layout documented by
havok-formats (Kalmarv/havok-formats, spline.rs / spline_data.rs) and PyNifly
(ANIMATIONS.md): per-block masks, B-spline knots, 8/16-bit scalar bounds and
40/48-bit or uncompressed quaternions, sampled with a de Boor B-spline.

Output: .vian v3 clips (v4 when root motion is present) with the 66 RDR2/GTA VI bone entries VI Emotes expects
(converter/rdr_to_vian.py), 30 fps, one-shot (loop=0), flags=1 (metres). Each bone stores its absolute model-space world rotation in RAGE's +X-along-bone
convention (flags=3 kAlignAxis, like RDR2's .vian clips):
    q(pose) = W_pose(source bone) * Q_c
where Q_c is a fixed per-bone frame alignment at the Skyrim reference pose.
Ordinary limb/spine bones turn RAGE's local +X onto the bone's child direction
(Skyrim local +Z), which already matches RAGE's native roll for limbs, feet and
spine. Bones where the minimal +X swing loses RAGE's anatomical roll are aligned
explicitly: SKEL_Spine_Root maps onto the spine up axis (Skyrim COM's +Z, not the
offset COM->Spine0), hands put RAGE +Z on the palm normal (+Z left / -Z right),
and fingers put local +Z on the curl/hinge axis (palm normal x finger direction,
so Hand->Finger bind frames carry RAGE's native ~83-113 deg twist). Elbows are
projected onto RAGE's 1-DOF hinge (UpperArm +Z = elbow bend-plane normal, forearm
on the zero-twist hinge) while preserving arm and hand world orientations.
That matters: the pose engine treats v3 entries as absolute RAGE bone frames,
not as rotation deltas from a reference pose. Storing a delta from Skyrim's
reference pose (W_pose * inverse(W_ref)) makes the engine put every bone's X
axis in the wrong frame and collapses the skeleton.
The body offset is the animated COM displacement from the Skyrim reference pose
(not frame 0) in metres (x right, y forward, z up), clamped by the pose engine
as usual.
Root motion: clips whose annotations carry `animmotion <x_cm> <y_cm> <z_cm>` samples
(cumulative horizontal root travel in the source actor frame, e.g. King of Swords)
are written as .vian version 4 with a per-frame cumulative horizontal root curve
appended after the frame data: two float32 per output frame, (x right, y forward)
in metres relative to t=0, sampled at the output fps and held at the last sample.
The pose engine and plugin apply it to the ped capsule; clips without root motion
stay version 3 and load as zero root motion. Clips without annotations (the 2H
set) get no synthesized root curve: their COM track is in-place body sway.

Usage:
    python -I converter/hkx_to_vian.py --xml-dir <dir-of-xml> --out scripts/vi_katana/poses
    python -I converter/hkx_to_vian.py --xml-dir <dir> --out <dir> --clips right=1hm_attackright ...
    python -I converter/hkx_to_vian.py --hkx-dir <dir-of-hkx> --hkxconv <hkxconv.exe> --out <dir>
"""
import argparse
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import rdr_to_vian as V  # noqa: E402  (BONES, joaat, FPS)

# Skyrim track/bone names <-> VI Emotes .vian entries. Skyrim has one neck bone and
# three joints per finger; the extra RDR2 neck/spine/finger entries hold the nearest
# source rotation so their GTA VI children never snap back to the bind pose.
FIXED_MAP = {
    "SKEL_Pelvis": "NPC Pelvis [Pelv]",
    "SKEL_Spine_Root": "NPC COM [COM ]",
    "SKEL_Spine0": "NPC Spine [Spn0]",
    "SKEL_Spine1": "NPC Spine1 [Spn1]",
    "SKEL_Spine2": "NPC Spine2 [Spn2]",
    "SKEL_Spine3": "NPC Spine2 [Spn2]",
    "SKEL_Spine4": "NPC Spine2 [Spn2]",
    "SKEL_Spine5": "NPC Spine2 [Spn2]",
    "SKEL_Spine6": "NPC Spine2 [Spn2]",
    "SKEL_Neck0": "NPC Neck [Neck]",
    "SKEL_Neck2": "NPC Neck [Neck]",
    "SKEL_Head": "NPC Head [Head]",
    "SKEL_L_Clavicle": "NPC L Clavicle [LClv]",
    "SKEL_L_UpperArm": "NPC L UpperArm [LUar]",
    "SKEL_L_Forearm": "NPC L Forearm [LLar]",
    "SKEL_L_Hand": "NPC L Hand [LHnd]",
    "SKEL_R_Clavicle": "NPC R Clavicle [RClv]",
    "SKEL_R_UpperArm": "NPC R UpperArm [RUar]",
    "SKEL_R_Forearm": "NPC R Forearm [RLar]",
    "SKEL_R_Hand": "NPC R Hand [RHnd]",
    "SKEL_L_Thigh": "NPC L Thigh [LThg]",
    "SKEL_L_Calf": "NPC L Calf [LClf]",
    "SKEL_L_Foot": "NPC L Foot [Lft ]",
    "SKEL_L_Toe0": "NPC L Toe0 [LToe]",
    "SKEL_R_Thigh": "NPC R Thigh [RThg]",
    "SKEL_R_Calf": "NPC R Calf [RClf]",
    "SKEL_R_Foot": "NPC R Foot [Rft ]",
    "SKEL_R_Toe0": "NPC R Toe0 [RToe]",
}
for _s, _tag in (("L", "L"), ("R", "R")):
    for _f in range(5):
        for _j in range(4):
            # Finger0 has three joints (00..02); fingers 1..4 have four (X0..X3),
            # the last holds the third joint because Skyrim has no fourth.
            _src_j = min(_j, 2)
            if _f == 0 and _j == 3:
                continue
            FIXED_MAP[f"SKEL_{_s}_Finger{_f}{_j}"] = f"NPC {_tag} Finger{_f}{_src_j} [{_tag}F{_f}{_src_j}]"

# 2H katana attack set (Skyrim LE, hk_2010): every unique attack animation. The 8
# walk*attack* HKX files are byte-identical duplicates of the run*attack* files.
DEFAULT_CLIPS = [
    ("katana_attack_right", "2hm_attackright"),
    ("katana_attack_left", "2hm_attackLeft"),
    ("katana_attack_power", "2hm_attackpower"),
    ("katana_attack_power_forward", "2hm_attackpowerforward"),
    ("katana_attack_power_left", "2hm_attackpowerleft"),
    ("katana_attack_power_right", "2hm_attackpowerright"),
    ("katana_attack_sprint", "2hm_runfwdattackright"),
    ("katana_attack_run_forward_left", "2hm_runfwdattackleft"),
    ("katana_attack_run_back_right", "2hm_runbwdattackright"),
    ("katana_attack_run_back_left", "2hm_runbwdattackleft"),
    ("katana_attack_run_left_left", "2hm_runleftattackleft"),
    ("katana_attack_run_left_right", "2hm_runleftattackright"),
    ("katana_attack_run_right_left", "2hm_runrightattackleft"),
    ("katana_attack_run_right_right", "2hm_runrightattackrt"),
]


def qmul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def qconj(q):
    return (-q[0], -q[1], -q[2], q[3])


def qnorm(q):
    l = math.sqrt(sum(x * x for x in q)) or 1.0
    return tuple(x / l for x in q)


def qrot(q, v):
    x, y, z, w = q
    vx, vy, vz = v
    tx = 2 * (y * vz - z * vy)
    ty = 2 * (z * vx - x * vz)
    tz = 2 * (x * vy - y * vx)
    return (vx + w * tx + y * tz - z * ty, vy + w * ty + z * tx - x * tz, vz + w * tz + x * ty - y * tx)


def reference_world_pos(parents, loc_pos, loc_rot):
    """World positions and rotations from local (parent-space) reference transforms."""
    n = len(parents)
    world_rot = [None] * n
    world = [None] * n

    def get(i):
        if world[i] is not None:
            return world[i]
        p = parents[i]
        if p < 0:
            world_rot[i] = loc_rot[i]
            world[i] = tuple(loc_pos[i])
        else:
            pp = get(p)
            # local translation is in the parent's frame: rotate it by the parent's world rot
            off = qrot(world_rot[p], loc_pos[i])
            world_rot[i] = qmul(world_rot[p], loc_rot[i])
            world[i] = (pp[0] + off[0], pp[1] + off[1], pp[2] + off[2])
        return world[i]

    for i in range(n):
        get(i)
    return world


def qslerp(a, b, t):
    d = sum(x * y for x, y in zip(a, b))
    if d < 0:
        b = tuple(-x for x in b)
        d = -d
    if d > 0.9995:
        return qnorm(tuple(x + (y - x) * t for x, y in zip(a, b)))
    th = math.acos(max(-1.0, min(1.0, d)))
    s = math.sin(th)
    wa = math.sin((1 - t) * th) / s
    wb = math.sin(t * th) / s
    return qnorm(tuple(a[i] * wa + b[i] * wb for i in range(4)))


def bspline(ctrl, knots, degree, x):
    """De Boor evaluation of a clamped B-spline at parameter x (frame units)."""
    n = len(ctrl) - 1
    if n < 0:
        return 0.0
    if x <= knots[degree]:
        return ctrl[0]
    if x >= knots[n + 1]:
        return ctrl[n]
    k = degree
    while k < n and x >= knots[k + 1]:
        k += 1
    d = [ctrl[k - degree + j] for j in range(degree + 1)]
    for r in range(1, degree + 1):
        for j in range(degree, r - 1, -1):
            i = k - degree + j
            den = knots[i + degree - r + 1] - knots[i]
            alpha = 0.0 if den == 0 else (x - knots[i]) / den
            d[j] = d[j - 1] + (d[j] - d[j - 1]) * alpha
    return d[degree]


class Rot:
    """One decoded track rotation as static or spline quaternion control points."""

    def __init__(self, kind, values, knots=None):
        self.kind = kind
        self.values = values  # [(x,y,z,w)] control points or one static quat
        self.knots = knots    # (degree, [int])

    def sample(self, x):
        if self.kind == "absent":
            return (0.0, 0.0, 0.0, 1.0)
        if self.kind == "static":
            return qnorm(self.values[0])
        deg, kv = self.knots
        q = [bspline([p[i] for p in self.values], kv, deg, x) for i in range(4)]
        return qnorm(q)


class SplineBlock:
    """One block of an hkaSplineCompressedAnimation decoded to per-track rotations."""

    def __init__(self, data, start, ntracks, masks):
        self.rot = [None] * ntracks
        r = Reader(data, start)
        for t in range(ntracks):
            self._read_vec(r, masks[t][3], masks[t][0])
            r.pad(4)
            self.rot[t] = self._read_rot(r, masks[t][4], masks[t][1])
            r.pad(4)
            self._read_vec(r, masks[t][5], masks[t][2])
            r.pad(4)
        self.end = r.pos

    def _read_vec(self, r, flags, qcode):
        comps = [None, None, None]
        if not (flags & 0x70):
            for i, b in enumerate((1, 2, 4)):
                if flags & b:
                    comps[i] = ("static", r.f32())
            return comps, None
        pts, deg, kv = self._knots(r)
        r.pad(4)
        for i, b in enumerate((0x10, 0x20, 0x40)):
            sb = (1, 2, 4)[i]
            if flags & b:
                comps[i] = ("spline", r.f32(), r.f32(), [])
            elif flags & sb:
                comps[i] = ("static", r.f32())
        for _ in range(pts):
            for i in range(3):
                c = comps[i]
                if c and c[0] == "spline":
                    c[3].append(r.u8() if qcode == 0 else r.u16())
        return comps, (deg, kv)

    @staticmethod
    def _knots(r):
        pts = r.i16() + 1
        deg = r.u8()
        if not (1 <= deg <= 3) or pts <= deg:
            raise ValueError(f"bad spline knots: points={pts} degree={deg}")
        kv = list(r.take(pts + deg + 1))
        return pts, deg, kv

    def _read_rot(self, r, flags, qcode):
        if qcode not in (1, 2, 5):
            raise ValueError(f"unsupported rotation quantization {qcode} (need 40/48-bit or uncompressed)")
        align = {1: 1, 2: 2, 5: 4}[qcode]
        if flags & 0xF0:
            pts, deg, kv = self._knots(r)
            r.pad(align)
            return Rot("spline", [self._read_quat(r, qcode) for _ in range(pts)], (deg, kv))
        if flags & 0x0F:
            r.pad(align)
            return Rot("static", [self._read_quat(r, qcode)])
        return Rot("absent", [])

    @staticmethod
    def _read_quat(r, qcode):
        if qcode == 5:
            return qnorm((r.f32(), r.f32(), r.f32(), r.f32()))
        if qcode == 2:
            x, y, z = r.u16(), r.u16(), r.u16()
            shift = ((y >> 15) << 1) | (x >> 15)
            neg = (z >> 15) != 0
            step = 4.316_100_6e-5
            v = [((raw & 0x7FFF) - 16383.0) * step for raw in (x, y, z)]
            rest = 1.0 - sum(c * c for c in v)
            big = math.sqrt(rest) if rest > 0 else 0.0
            if neg:
                big = -big
            out = [0.0, 0.0, 0.0, 0.0]
            it = iter(v)
            for i in range(4):
                out[i] = big if i == shift else next(it)
            return qnorm(out)
        if qcode == 1:
            b = r.take(5)
            c = int.from_bytes(b + b"\0\0\0", "little")
            step = 3.454_356_6e-4
            v = [(((c >> sh) & 0xFFF) - 2047.0) * step for sh in (0, 12, 24)]
            shift = (c >> 36) & 3
            neg = bool((c >> 38) & 1)
            rest = 1.0 - sum(x * x for x in v)
            big = math.sqrt(rest) if rest > 0 else 0.0
            if neg:
                big = -big
            out = [0.0, 0.0, 0.0, 0.0]
            it = iter(v)
            for i in range(4):
                out[i] = big if i == shift else next(it)
            return qnorm(out)
        raise ValueError(qcode)


class Reader:
    def __init__(self, data, pos=0):
        self.d = data
        self.pos = pos

    def u8(self):
        v = self.d[self.pos]
        self.pos += 1
        return v

    def i16(self):
        v = struct_unpack("<h", self.d, self.pos)
        self.pos += 2
        return v

    def u16(self):
        v = struct_unpack("<H", self.d, self.pos)
        self.pos += 2
        return v

    def f32(self):
        v = struct_unpack("<f", self.d, self.pos)
        self.pos += 4
        return v

    def take(self, n):
        v = self.d[self.pos:self.pos + n]
        self.pos += n
        return v

    def pad(self, align):
        self.pos = (self.pos + align - 1) // align * align


def struct_unpack(fmt, data, pos):
    import struct
    return struct.unpack_from(fmt, data, pos)[0]


def parse_anim_xml(path):
    root = ET.parse(path).getroot()
    sec = root.find("hksection")
    anim = None
    binding = None
    for o in sec.findall("hkobject"):
        cls = o.get("class")
        if cls == "hkaSplineCompressedAnimation":
            anim = o
        elif cls == "hkaAnimationBinding":
            binding = o
    if anim is None:
        raise ValueError(f"{path}: no hkaSplineCompressedAnimation object")

    def par(name):
        return anim.find(f"hkparam[@name='{name}']")

    def ints(name):
        return [int(x) for x in (par(name).text or "").split()]

    ann_tracks = par("annotationTracks")
    ann_objs = ann_tracks.findall("hkobject") if ann_tracks is not None else []
    names = [x.findtext("hkparam[@name='trackName']") for x in ann_objs]
    annotations = []
    for tr in ann_objs:
        ann = tr.find("hkparam[@name='annotations']")
        if ann is None:
            continue
        for a in ann.findall("hkobject"):
            txt = a.findtext("hkparam[@name='text']") or ""
            tt = a.findtext("hkparam[@name='time']")
            if tt is None:
                continue
            annotations.append((float(tt), txt.strip()))
    info = {
        "duration": float(par("duration").text),
        "ntracks": int(par("numberOfTransformTracks").text),
        "nfloat": int(par("numberOfFloatTracks").text),
        "nframes": int(par("numFrames").text),
        "nblocks": int(par("numBlocks").text),
        "max_frames": int(par("maxFramesPerBlock").text),
        "frame_dur": float(par("frameDuration").text),
        "data": bytes(ints("data")),
        "block_off": ints("blockOffsets"),
        "float_off": ints("floatBlockOffsets"),
        "track_names": names,
        "annotations": annotations,
    }
    # hkaAnimationBinding transformTrackToBoneIndices (track -> skeleton bone)
    mapping = None
    if binding is not None:
        p = binding.find("hkparam[@name='transformTrackToBoneIndices']")
        if p is not None and (p.text or "").strip():
            mapping = [int(x) for x in p.text.split()]
    info["track_to_bone"] = mapping if mapping and len(mapping) == info["ntracks"] else list(range(info["ntracks"]))
    data = info["data"]
    blocks = []
    for b in range(info["nblocks"]):
        start = info["block_off"][b]
        nxt = info["block_off"][b + 1] if b + 1 < len(info["block_off"]) else len(data)
        r = Reader(data, start)
        masks = []
        for _ in range(info["ntracks"]):
            q = r.u8()
            pf = r.u8()
            rf = r.u8()
            sf = r.u8()
            masks.append((q & 3, (q >> 2) & 0xF, q >> 6, pf, rf, sf))
        r.pad(4)
        blk = SplineBlock(data, r.pos, info["ntracks"], masks)
        # sanity: block data must end no later than the float block offset (when there are no float tracks, at the next block)
        float_start = start + info["float_off"][b]
        if blk.end > float_start:
            raise ValueError(f"{path}: block {b} decoded past float data ({blk.end} > {float_start})")
        blocks.append(blk)
    info["blocks"] = blocks
    return info


def load_skeleton(path):
    if path.endswith(".json"):
        doc = json.load(open(path, encoding="utf-8"))
        names = [b["name"] for b in doc["bones"]]
        parents = [b["parent"] for b in doc["bones"]]
        loc_t = [tuple(b["reference"]["t"]) for b in doc["bones"]]
        rest = [qnorm(tuple(b["reference"]["r"])) for b in doc["bones"]]
        return names, parents, rest, reference_world_pos(parents, loc_t, rest)
    root = ET.parse(path).getroot()
    sec = root.find("hksection")
    for o in sec.findall("hkobject"):
        if o.get("class") != "hkaSkeleton":
            continue
        names = [bo.findtext("hkparam[@name='name']") for bo in o.find("hkparam[@name='bones']").findall("hkobject")]
        parents = [int(x) for x in o.find("hkparam[@name='parentIndices']").text.split()]
        vals = [[float(x) for x in g.split()] for g in re.findall(r"\(([^)]*)\)", (o.find("hkparam[@name='referencePose']").text or "").strip())]
        pose = [vals[i * 3:i * 3 + 3] for i in range(len(names))]
        loc_t = [tuple(pose[i][0][:3]) for i in range(len(names))]
        rest = [qnorm(tuple(pose[i][1][:4])) for i in range(len(names))]
        return names, parents, rest, reference_world_pos(parents, loc_t, rest)
    raise ValueError(f"{path}: no hkaSkeleton object")


def world_rotations(parents, local):
    world = [None] * len(local)
    order = []

    def get(i):
        if world[i] is not None:
            return world[i]
        p = parents[i]
        world[i] = local[i] if p < 0 else qnorm(qmul(get(p), local[i]))
        return world[i]

    for i in range(len(local)):
        get(i)
    return world


def build_map(src_names):
    out = {}
    src = set(src_names)
    for gta, sky in FIXED_MAP.items():
        if sky in src:
            out[gta] = src_names.index(sky)
    return out


def build_bone_frames(skel_names, skel_parents, skel_rest_world, skel_rest_pos, gta_to_src):
    """Per source bone rotation taking RAGE's local +X onto the bone's +X.

    Returns {source_bone_index: quaternion} for every mapped RDR2/GTA entry bone.
    A bone's +X target is the direction from it to its first mapped descendant in
    the clip's entry chain; leaves inherit their source parent's frame. Pelvis is
    special-cased to point down (RAGE pelvis convention), matching RDR2 clips.
    Hands, fingers and SKEL_Spine_Root are then re-rolled to RAGE's native
    anatomical frames (palm normal, finger curl axis, spine up) because the
    minimal +X swing cannot encode their twist around the bone axis.
    """
    index = V.INDEX
    src_set = set(gta_to_src.values())

    def child_source(entry_name):
        cur = entry_name
        for _ in range(64):
            ei = index.get(cur)
            if ei is None:
                return None
            child_name = V.BONES[ei][2]
            if child_name is None:
                return None
            si = gta_to_src.get(cur)
            ci = gta_to_src.get(child_name)
            if ci is not None and ci != si:
                return ci
            cur = child_name
        return None

    q_frame = {}
    for entry_name, _alt, _child in V.BONES:
        si = gta_to_src.get(entry_name)
        if si is None:
            continue
        ci = child_source(entry_name)
        if ci is not None:
            d = [skel_rest_pos[ci][k] - skel_rest_pos[si][k] for k in range(3)]
            ln = math.sqrt(sum(v * v for v in d))
            if ln > 1e-4:
                # local +X target of this source bone at the reference pose
                l = qrot(qconj(skel_rest_world[si]), tuple(v / ln for v in d))
                # rotation taking local +X to l (RAGE's axis convention)
                q_frame[si] = H_from_to((1.0, 0.0, 0.0), l)
    pelv = gta_to_src.get("SKEL_Pelvis")
    if pelv is not None and pelv not in q_frame:
        l = qrot(qconj(skel_rest_world[pelv]), (0.0, 0.0, -1.0))
        q_frame[pelv] = H_from_to((1.0, 0.0, 0.0), l)
    # leaves (Head, toes, finger tips) continue their source parent's frame
    for si in list(src_set):
        if si in q_frame:
            continue
        p = skel_parents[si]
        while p >= 0 and p not in q_frame:
            p = skel_parents[p]
        if p >= 0:
            q_frame[si] = q_frame[p]
    # any still-unresolved mapped bone keeps an identity correction
    for si in src_set:
        q_frame.setdefault(si, (0.0, 0.0, 0.0, 1.0))

    # RAGE native roll conventions that the minimal +X->child swing above cannot encode:
    #  * SKEL_Spine_Root is mapped from Skyrim's COM bone; its Spine0 child sits behind it, so
    #    the COM->Spine0 vector is not the spine axis.  RAGE's Spine_Root +X points up the spine
    #    (native RDR2 clips: Y forward, Z left), so map +X onto the source spine up axis.
    #  * Hands: RAGE's hand frame has +X toward the fingers and +Z = palm normal for the left hand
    #    (-Z for the right).  The minimal swing left the palm normal on +Y/-Y, twisting hands and
    #    anything attached to the hand bone (the katana prop) by ~90 deg about the hand axis.
    #  * Fingers: RAGE finger bones keep their local +Z on the curl axis (palm_normal x finger_dir,
    #    so joints hinge about +Z and the hand->finger bind frames carry the native ~83-113 deg
    #    twist).  Derive each finger frame from the source rest finger direction + palm normal.
    sr = gta_to_src.get("SKEL_Spine_Root")
    if sr is not None:
        up_local = qrot(qconj(skel_rest_world[sr]), (0.0, 0.0, 1.0))
        q_frame[sr] = H_from_to((1.0, 0.0, 0.0), up_local)

    palm_world = {}
    for side, sgn in (("L", 1.0), ("R", -1.0)):
        hs = gta_to_src.get(f"SKEL_{side}_Hand")
        if hs is None:
            continue
        f10 = gta_to_src.get(f"SKEL_{side}_Finger10")
        f20 = gta_to_src.get(f"SKEL_{side}_Finger20")
        f40 = gta_to_src.get(f"SKEL_{side}_Finger40")
        if f10 is None or f20 is None or f40 is None:
            continue
        x_axis = V_norm(V_sub(skel_rest_pos[f20], skel_rest_pos[hs]))  # hand bone axis toward middle finger base
        spread = V_sub(skel_rest_pos[f10], skel_rest_pos[f40])
        along = x_axis
        # cross(spread, along) is dorsal on the left and palmar on the right (mirroring flips cross)
        dorsal = V_norm(V_cross(spread, along))
        palm = V_norm((-sgn * dorsal[0], -sgn * dorsal[1], -sgn * dorsal[2]))
        p = V_perp(palm, x_axis)
        if len(p) < 0.5:
            continue
        p = V_norm(p)
        palm_world[side] = p
        z_axis = (sgn * p[0], sgn * p[1], sgn * p[2])
        y_axis = V_cross(z_axis, x_axis)
        q_ref_hand = H_from_columns(x_axis, y_axis, z_axis)
        q_frame[hs] = qnorm(qmul(qconj(skel_rest_world[hs]), q_ref_hand))

    for entry_name, _alt, _child in V.BONES:
        if not (entry_name.startswith("SKEL_L_Finger") or entry_name.startswith("SKEL_R_Finger")):
            continue
        si = gta_to_src.get(entry_name)
        side = "L" if entry_name.startswith("SKEL_L_") else "R"
        palm = palm_world.get(side)
        if si is None or palm is None:
            continue
        x_axis = V_norm(qrot(skel_rest_world[si], (0.0, 0.0, 1.0)))  # source bone +Z runs along the finger
        p = V_perp(palm, x_axis)
        if len(p) < 0.5:
            continue
        p = V_norm(p)
        z_axis = V_norm(V_cross(p, x_axis))  # curl axis
        y_axis = V_cross(z_axis, x_axis)
        q_ref_finger = H_from_columns(x_axis, y_axis, z_axis)
        q_frame[si] = qnorm(qmul(qconj(skel_rest_world[si]), q_ref_finger))
    return q_frame


def H_from_columns(x, y, z):
    """Unit quaternion of a rotation whose world axes (columns) are x, y, z."""
    m00, m01, m02 = x[0], y[0], z[0]
    m10, m11, m12 = x[1], y[1], z[1]
    m20, m21, m22 = x[2], y[2], z[2]
    tr = m00 + m11 + m22
    if tr > 0.0:
        s = math.sqrt(tr + 1.0) * 2.0
        q = ((m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s, 0.25 * s)
    elif m00 > m11 and m00 > m22:
        s = math.sqrt(1.0 + m00 - m11 - m22) * 2.0
        q = (0.25 * s, (m01 + m10) / s, (m02 + m20) / s, (m21 - m12) / s)
    elif m11 > m22:
        s = math.sqrt(1.0 + m11 - m00 - m22) * 2.0
        q = ((m01 + m10) / s, 0.25 * s, (m12 + m21) / s, (m02 - m20) / s)
    else:
        s = math.sqrt(1.0 + m22 - m00 - m11) * 2.0
        q = ((m02 + m20) / s, (m12 + m21) / s, 0.25 * s, (m10 - m01) / s)
    return qnorm(q)


def V_sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def V_dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def V_cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def V_norm(a):
    ln = math.sqrt(V_dot(a, a))
    return (a[0] / ln, a[1] / ln, a[2] / ln) if ln > 1e-9 else (0.0, 0.0, 1.0)


def V_perp(v, axis):
    d = V_dot(v, axis)
    return (v[0] - axis[0] * d, v[1] - axis[1] * d, v[2] - axis[2] * d)


def Q_axis_angle(axis, rad):
    ln = math.sqrt(V_dot(axis, axis)) or 1.0
    s = math.sin(0.5 * rad) / ln
    return (axis[0] * s, axis[1] * s, axis[2] * s, math.cos(0.5 * rad))


def project_elbow_hinges(qs):
    """Enforce RAGE's 1-DOF elbow hinge on the UpperArm/Forearm frames.

    Native RAGE clips keep the UpperArm local +Z on the elbow bend-plane normal
    (q_ua*Z == normalize(cross(upperarm_dir, forearm_dir))) and hold at most a small
    constant forearm rest twist; the wrist carries the remaining roll.  Source Havok
    local rotations mix forearm pronation into the elbow swing, so re-roll the upper
    arm onto the bend plane (smoothly at small bends) and project the forearm onto the
    zero-twist hinge about that +Z.  Arm and hand world orientations are preserved.
    """
    for ua_name, fa_name in (("SKEL_L_UpperArm", "SKEL_L_Forearm"), ("SKEL_R_UpperArm", "SKEL_R_Forearm")):
        iu = V.INDEX[ua_name]
        iff = V.INDEX[fa_name]
        qu = qnorm(qs[iu])
        qf = qnorm(qs[iff])
        u = qrot(qu, (1.0, 0.0, 0.0))
        f = qrot(qf, (1.0, 0.0, 0.0))
        bend_deg = math.degrees(math.acos(max(-1.0, min(1.0, V_dot(u, f)))))
        z_orig = V_norm(V_perp(qrot(qu, (0.0, 0.0, 1.0)), u))
        c = V_cross(u, f)
        cl = math.sqrt(V_dot(c, c))
        z_hinge = z_orig
        if cl > 1e-5 and bend_deg >= 3.0:
            z_plane = (c[0] / cl, c[1] / cl, c[2] / cl)
            dp = V_dot(z_orig, z_plane)
            if dp < 0.0:
                t = max(0.0, min(1.0, (bend_deg - 12.0) / 20.0))
            else:
                t = max(0.0, min(1.0, (bend_deg - 3.0) / 12.0))
            alpha = t * t * (3.0 - 2.0 * t)
            if alpha > 0.0:
                ang = math.atan2(V_dot(V_cross(z_orig, z_plane), u), max(-1.0, min(1.0, dp)))
                z_hinge = V_norm(qrot(Q_axis_angle(u, ang * alpha), z_orig))
        y_h = V_norm(V_cross(z_hinge, u))
        qu_new = H_from_columns(u, y_h, z_hinge)
        if sum(qu_new[k] * qu[k] for k in range(4)) < 0.0:
            qu_new = tuple(-v for v in qu_new)
        zf = V_perp(z_hinge, f)
        lnz = math.sqrt(V_dot(zf, zf))
        if lnz < 1e-5:
            zf = V_perp(qrot(qf, (0.0, 0.0, 1.0)), f)
            lnz = math.sqrt(V_dot(zf, zf)) or 1.0
        zf = (zf[0] / lnz, zf[1] / lnz, zf[2] / lnz)
        qf_new = H_from_columns(f, V_cross(zf, f), zf)
        if sum(qf_new[k] * qf[k] for k in range(4)) < 0.0:
            qf_new = tuple(-v for v in qf_new)
        qs[iu] = qnorm(qu_new)
        qs[iff] = qnorm(qf_new)


def H_from_to(a, b):
    d = sum(a[k] * b[k] for k in range(3))
    if d < -0.999999:
        # 180 deg: pick any axis perpendicular to a
        ax = (1.0, 0.0, 0.0)
        dot_ax = sum(a[k] * ax[k] for k in range(3))
        if abs(dot_ax) > 0.9:
            ax = (0.0, 1.0, 0.0)
        c = (a[1] * ax[2] - a[2] * ax[1], a[2] * ax[0] - a[0] * ax[2], a[0] * ax[1] - a[1] * ax[0])
        ln = math.sqrt(sum(v * v for v in c)) or 1.0
        return (c[0] / ln, c[1] / ln, c[2] / ln, 0.0)
    c = (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])
    return qnorm((c[0], c[1], c[2], 1.0 + d))


def sample_clip(anim, skel_names, skel_parents, skel_rest_world, skel_rest_pos, gta_to_src, out_fps):
    """Return (frames, offsets) at out_fps; offsets are COM displacement from the reference pose in metres."""
    dur = anim["duration"]
    n = max(2, int(round(dur * out_fps)) + 1)
    nframes_src = anim["nframes"]
    frame_dur = anim["frame_dur"]
    nblocks = anim["nblocks"]
    mfb = anim["max_frames"]
    span = mfb - 1
    ntracks = anim["ntracks"]
    t2b = anim["track_to_bone"]
    # world rest rotations per Skyrim bone
    skel_rest_world = world_rotations(skel_parents, skel_rest_world)
    # fixed right-multiplicand mapping each source local frame to RAGE +X-along-bone
    bone_frame = build_bone_frames(skel_names, skel_parents, skel_rest_world, skel_rest_pos, gta_to_src)
    # which source bone is the COM for root offset
    com_idx = skel_names.index("NPC COM [COM ]") if "NPC COM [COM ]" in skel_names else None
    com_track = None
    for ti, bi in enumerate(t2b):
        if bi == com_idx:
            com_track = ti
            break
    frames = []
    for k in range(n):
        t = min(dur, k / out_fps)
        fidx = max(0.0, min(float(nframes_src - 1), t / frame_dur))
        block_i = min(nblocks - 1, int(fidx // span)) if span > 0 else 0
        local_f = fidx - block_i * span
        blk = anim["blocks"][block_i]
        # local rotations for all source bones
        loc = [(0.0, 0.0, 0.0, 1.0)] * len(skel_names)
        for ti in range(ntracks):
            bi = t2b[ti]
            if 0 <= bi < len(loc):
                loc[bi] = blk.rot[ti].sample(local_f)
        W = world_rotations(skel_parents, loc)
        # absolute RAGE-style world rotations for every entry
        qs = []
        for name, alt, child in V.BONES:
            si = gta_to_src.get(name)
            if si is None:
                qs.append((0.0, 0.0, 0.0, 1.0))
            else:
                qs.append(qnorm(qmul(W[si], bone_frame[si])))
        project_elbow_hinges(qs)
        frames.append(qs)
    # Body offset: COM position relative to its reference world position (Skyrim cm -> metres).
    # Using the reference pose (not frame 0) preserves the clip's initial crouch/lunge stance.
    origin = tuple(c * 0.01 for c in skel_rest_pos[com_idx]) if com_idx is not None else (0.0, 0.0, 0.0)
    offsets = decode_com_positions(anim, com_track, n, out_fps, origin=origin)
    root = build_root_curve(anim, n, out_fps)
    return n, frames, offsets, root


def animmotion_samples(annotations):
    """Unique sorted (time, x, y, z) metre samples from `animmotion` annotations."""
    raw = []
    for t, txt in annotations:
        if not txt.startswith("animmotion"):
            continue
        parts = txt.split()
        if len(parts) < 4:
            continue
        try:
            x, y, z = float(parts[1]) * 0.01, float(parts[2]) * 0.01, float(parts[3]) * 0.01
        except ValueError:
            continue
        raw.append((t, x, y, z))
    raw.sort(key=lambda s: s[0])
    out = []
    for s in raw:
        if out and abs(out[-1][0] - s[0]) < 1e-6 and all(abs(out[-1][k] - s[k]) < 1e-6 for k in (1, 2, 3)):
            continue
        if out and abs(out[-1][0] - s[0]) < 1e-6:
            out[-1] = s  # conflicting duplicate timestamp: last sample wins
            continue
        out.append(s)
    return out


def build_root_curve(anim, n, out_fps):
    """Per-frame cumulative horizontal root travel (x right, y forward) in metres, or None.

    Only the authored `animmotion` annotation channel is used (cumulative actor-space
    motion in cm, sparse samples in the source files). Linear interpolation at the output
    times; a first sample after t=0 is interpolated from (0,0) at t=0 (annotations are
    cumulative from clip start, so the initial segment must not be discarded); values after
    the last sample are held. Returns None when there is no usable horizontal travel.
    """
    samples = animmotion_samples(anim.get("annotations", ()))
    if not samples:
        return None
    xs = [s[1] for s in samples]
    ys = [s[2] for s in samples]
    if max(max(abs(v) for v in xs), max(abs(v) for v in ys)) < 1e-5:
        return None
    if samples[0][0] > 1e-6:
        samples = [(0.0, 0.0, 0.0, 0.0)] + samples
    dur = anim["duration"]

    def at(t):
        if t <= samples[0][0]:
            return samples[0][1], samples[0][2]
        if t >= samples[-1][0]:
            return samples[-1][1], samples[-1][2]
        lo, hi = 0, len(samples) - 1
        while hi - lo > 1:
            mid = (lo + hi) // 2
            if samples[mid][0] <= t:
                lo = mid
            else:
                hi = mid
        t0, t1 = samples[lo][0], samples[hi][0]
        a = 0.0 if t1 <= t0 else (t - t0) / (t1 - t0)
        return (samples[lo][1] + (samples[hi][1] - samples[lo][1]) * a,
                samples[lo][2] + (samples[hi][2] - samples[lo][2]) * a)

    x0, y0 = at(0.0)
    curve = []
    for k in range(n):
        t = min(dur, k / out_fps)
        x, y = at(t)
        curve.append((x - x0, y - y0))
    if max(max(abs(x), abs(y)) for x, y in curve) < 1e-5:
        return None
    return curve


def decode_com_positions(anim, com_track, n, out_fps, origin=None):
    """Decode the COM track's position splines block by block and sample them."""
    data = anim["data"]
    dur = anim["duration"]
    frame_dur = anim["frame_dur"]
    nframes_src = anim["nframes"]
    mfb = anim["max_frames"]
    span = mfb - 1
    ntracks = anim["ntracks"]
    # re-walk each block's head/tracks to keep the COM position components
    samples = []
    for b in range(anim["nblocks"]):
        start = anim["block_off"][b]
        r = Reader(data, start)
        masks = []
        for _ in range(ntracks):
            q = r.u8(); pf = r.u8(); rf = r.u8(); sf = r.u8()
            masks.append((q & 3, (q >> 2) & 0xF, q >> 6, pf, rf, sf))
        r.pad(4)
        com_comps = None
        com_knots = None
        com_qcode = 0
        for t in range(ntracks):
            pq, rq, sq, pf, rf, sf = masks[t]
            comps, knots = block_read_vec(r, pf, pq)
            r.pad(4)
            block_skip_rot(r, rf, rq)
            r.pad(4)
            block_read_vec(r, sf, sq)
            r.pad(4)
            if t == com_track:
                com_comps, com_knots, com_qcode = comps, knots, pq
        samples.append((com_comps, com_knots, com_qcode))
    out = []
    base = origin
    for k in range(n):
        t = min(dur, k / out_fps)
        fidx = max(0.0, min(float(nframes_src - 1), t / frame_dur))
        block_i = min(len(samples) - 1, int(fidx // span)) if span > 0 else 0
        local_f = fidx - block_i * span
        comps, knots, qcode = samples[block_i]
        top = 255.0 if qcode == 0 else 65535.0
        p = []
        for c in comps:
            if c is None:
                p.append(0.0)
            elif c[0] == "static":
                p.append(c[1])
            else:
                _, mn, mx, qs = c
                deg, kv = knots
                p.append(bspline([mn + (mx - mn) * q / top for q in qs], kv, deg, local_f))
        # Skyrim cm -> metres; x right, y forward, z up; only horizontal lunge is used
        px, py, pz = p[0] * 0.01, p[1] * 0.01, p[2] * 0.01
        if base is None:
            base = (px, py, pz)
        out.append((px - base[0], py - base[1], pz - base[2]))
    return out


def block_read_vec(r, flags, qcode):
    comps = [None, None, None]
    if not (flags & 0x70):
        for i, bit in enumerate((1, 2, 4)):
            if flags & bit:
                comps[i] = ("static", r.f32())
        return comps, None
    pts, deg, kv = SplineBlock._knots(r)
    r.pad(4)
    for i, bit in enumerate((0x10, 0x20, 0x40)):
        sbit = (1, 2, 4)[i]
        if flags & bit:
            comps[i] = ("spline", r.f32(), r.f32(), [])
        elif flags & sbit:
            comps[i] = ("static", r.f32())
    for _ in range(pts):
        for i in range(3):
            c = comps[i]
            if c and c[0] == "spline":
                c[3].append(r.u8() if qcode == 0 else r.u16())
    return comps, (deg, kv)


def block_skip_rot(r, flags, qcode):
    align = {1: 1, 2: 2, 5: 4}[qcode]
    if flags & 0xF0:
        pts, deg, kv = SplineBlock._knots(r)
        r.pad(align)
        r.pos += pts * {1: 5, 2: 6, 5: 16}[qcode]
    elif flags & 0x0F:
        r.pad(align)
        r.pos += {1: 5, 2: 6, 5: 16}[qcode]


def write_clip(path, frames, offsets, fps, root=None):
    """frames: list per output frame of 66 quats; offsets: per frame (x,y,z) metres.

    root: optional per-frame cumulative horizontal root travel (x right, y forward,
    metres). When present and non-zero the file is written as version 4 with the
    root curve (2 float32 per frame) appended after the frame data; otherwise v3.
    """
    has_root = root is not None and max(max(abs(x), abs(y)) for x, y in root) > 1e-5
    with open(path, "wb") as f:
        import struct
        version = 4 if has_root else 3
        f.write(b"VIAN" + struct.pack("<IfIIIII", version, fps, len(frames), len(V.BONES), 0, 0, 1))
        f.write(struct.pack("<9f", 1, 0, 0, 0, 1, 0, 0, 0, 1))
        for name, alt, child in V.BONES:
            # Mode 3 (kAlignAxis): q is an absolute world rotation whose local +X
            # is the bone axis, so the pose engine applies it directly to the GTA VI
            # bone's RAGE frame (plus runtime axis fix for turned VI bones). Bit 2
            # (kPelvis) marks body-offset bones.
            flags = 3 | (4 if name in V.OFFSET_BONES else 0)
            f.write(struct.pack("<IIiiI3f", V.joaat(name), V.joaat(alt) if alt else 0,
                                V.entry_parent(name), V.INDEX.get(child, -1) if child else -1,
                                flags, 1.0, 0.0, 0.0))
        buf = bytearray()
        for fi, qs in enumerate(frames):
            ox, oy, oz = offsets[fi] if offsets else (0.0, 0.0, 0.0)
            # the pose engine clamps offsets anyway; keep a modest crouch/lunge range here
            ox = max(-0.35, min(0.35, ox)); oy = max(-0.35, min(0.35, oy)); oz = max(-0.45, min(0.25, oz))
            buf += struct.pack("<3f", ox, oy, oz)
            for q in qs:
                buf += struct.pack("<4f", *q)
        if has_root:
            for x, y in root:
                buf += struct.pack("<2f", x, y)
        f.write(buf)


def convert_one(xml_path, out_path, skel, out_fps):
    skel_names, skel_parents, skel_rest, skel_rest_pos = skel
    anim = parse_anim_xml(xml_path)
    if not any(anim["track_names"]):
        # Unnamed tracks (Skyrim LE / 2H set): bone order is positional. 97-track
        # power clips simply stop before the trailing camera bones.
        if anim["ntracks"] > len(skel_names):
            raise ValueError(f"{xml_path}: {anim['ntracks']} unnamed tracks exceed the skeleton's {len(skel_names)} bones")
        anim["track_to_bone"] = list(range(anim["ntracks"]))
    gta_to_src = build_map(skel_names)
    n, frames, offsets, root = sample_clip(anim, skel_names, skel_parents, skel_rest, skel_rest_pos, gta_to_src, out_fps)
    write_clip(out_path, frames, offsets, out_fps, root=root)
    return anim, len(frames), (root[-1] if root else (0.0, 0.0))


def hkx_to_xml_dir(hkx_dir, hkxconv):
    tmp = tempfile.mkdtemp(prefix="katana_hkx_")
    subprocess.run([hkxconv, "convert", hkx_dir, tmp], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return tmp


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--xml-dir", help="directory of hkxconv XML files")
    g.add_argument("--hkx-dir", help="directory of Skyrim SE .hkx files (converted with --hkxconv)")
    ap.add_argument("--hkxconv", help="path to hkxconv.exe when using --hkx-dir")
    ap.add_argument("--skeleton", default=os.path.join(HERE, "skyrimse_skeleton.json"),
                    help="Skyrim SE skeleton .json (default converter/skyrimse_skeleton.json) or hkaSkeleton XML")
    ap.add_argument("--out", required=True, help="output poses directory (scripts/vi_katana/poses)")
    ap.add_argument("--clips", nargs="*", default=None, metavar="NAME=SOURCE",
                    help="clip name=source basename pairs (default: the 14 converted 2H katana attack clips)")
    ap.add_argument("--fps", type=float, default=30.0)
    a = ap.parse_args()
    skel = load_skeleton(a.skeleton)
    tmp = None
    xml_dir = a.xml_dir
    if a.hkx_dir:
        if not a.hkxconv:
            raise SystemExit("--hkx-dir needs --hkxconv pointing at hkxconv.exe")
        xml_dir = tmp = hkx_to_xml_dir(a.hkx_dir, a.hkxconv)
    os.makedirs(a.out, exist_ok=True)
    made = []
    if a.clips:
        pairs = [tuple(x.split("=", 1)) for x in a.clips]
    else:
        pairs = list(DEFAULT_CLIPS)
    for name, stem in pairs:
        xp = os.path.join(xml_dir, stem + ".xml")
        if not os.path.isfile(xp):
            print("missing", xp, file=sys.stderr)
            continue
        outp = os.path.join(a.out, name + ".vian")
        os.makedirs(os.path.dirname(outp), exist_ok=True)
        anim, nf, root_end = convert_one(xp, outp, skel, a.fps)
        made.append((name, stem, anim["duration"], nf, os.path.getsize(outp)))
        extra = f", root end ({root_end[0]:+.3f},{root_end[1]:+.3f})m" if max(abs(root_end[0]), abs(root_end[1])) > 1e-4 else ""
        print(f"{name}: {stem}.xml -> {nf} frames @ {a.fps:g} fps ({anim['duration']:.4f}s), {os.path.getsize(outp)} bytes{extra}")
    if tmp:
        shutil.rmtree(tmp, ignore_errors=True)
    print(f"{len(made)} clips written to {a.out}")


if __name__ == "__main__":
    main()
