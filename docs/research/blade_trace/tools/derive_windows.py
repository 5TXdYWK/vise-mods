"""Derive per-clip blade-trace windows (clip-progress fractions) for all katana clips.

Evidence sources (scratch, read-only):
  * 2H kit (katana_attack_*): source XMLs _work/anim2h/xml (no annotations) -> kinematics only.
  * King of Swords (katana_kos_*): _work/king_of_swords/work/xml (annotations + kinematics).
  * Centurion (cent_*): _work/centurion/work/xml (annotations + kinematics).

Kinematics: right/left hand world speeds at 30 fps from the Skyrim 99-bone skeleton tracks
(reusing _work/anim_conditions/analyze_clips.py helpers; values are cm/s -> /100 for m/s).

Authored active-hit window (where annotations exist):
  * starts at the first Collision_Add.Node(WEAPON)
  * ends when every opened weapon collision node is closed (ID removes) or at the next
    Collision_Remove.node(WEAPON) without ID / Collision_AttackEnd
  * if there are no collision-node events but HitFrame exists:
    [min(weaponswing or preHitFrame or HitFrame), last HitFrame + 2 frames]

Trace intervals = authored window UNION selected kinematic runs (hand speed >= 0.5 * peak
speed, padded +-1 frame, merged if touching):
  * annotated clips: keep runs overlapping the authored window (+-0.02), the run holding the
    global speed peak, and strong secondary strikes (run peak >= 0.60 * global peak) that start
    after the authored window; drop wind-up runs before the authored window.
  * 2H clips (no annotations): keep only the run holding the global speed peak.
Intervals are fractions u of clip time span [0, dur] (u = t / dur; frame f -> (f/30) / dur).
Charge intro / charge loop clips get no trace window (never strike).
"""
import json
import math
import os
import sys
import xml.etree.ElementTree as ET

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "_work", "anim_conditions"))
import analyze_clips as AC  # noqa: E402

H = AC.H
SK_SRC = {
    "katana_attack_right": "2hm_attackright", "katana_attack_left": "2hm_attackLeft",
    "katana_attack_power": "2hm_attackpower", "katana_attack_power_forward": "2hm_attackpowerforward",
    "katana_attack_power_left": "2hm_attackpowerleft", "katana_attack_power_right": "2hm_attackpowerright",
    "katana_attack_sprint": "2hm_runfwdattackright", "katana_attack_run_forward_left": "2hm_runfwdattackleft",
    "katana_attack_run_back_left": "2hm_runbwdattackleft", "katana_attack_run_back_right": "2hm_runbwdattackright",
    "katana_attack_run_left_left": "2hm_runleftattackleft", "katana_attack_run_left_right": "2hm_runleftattackright",
    "katana_attack_run_right_left": "2hm_runrightattackleft", "katana_attack_run_right_right": "2hm_runrightattackrt",
}
KOS_SRC = {
    "katana_kos_attack1": "mco_attack1", "katana_kos_attack2": "mco_attack2", "katana_kos_attack3": "mco_attack3",
    "katana_kos_power1": "mco_powerattack1", "katana_kos_power2": "mco_powerattack2",
    "katana_kos_power3": "mco_powerattack3", "katana_kos_power4": "mco_powerattack4",
    "katana_kos_power5": "mco_powerattack5",
}
CENT_SRC = {
    "cent_attack1": "8071010_mco_attack1", "cent_attack2": "8071010_mco_attack2",
    "cent_attack3": "8071010_mco_attack3", "cent_attack4": "8071010_mco_attack4",
    "cent_attack5": "8071010_mco_attack5", "cent_attack6": "8071010_mco_attack6",
    "cent_attack7": "8071010_mco_attack7", "cent_attack8": "8071010_mco_attack8",
    "cent_attack9": "8071010_mco_attack9", "cent_attack10": "8071010_mco_attack10",
    "cent_attack11": "8071010_mco_attack11", "cent_powerattack1": "8071010_mco_powerattack1",
    "cent_powerattack2": "8071010_mco_powerattack2", "cent_powerattack3": "8071010_mco_powerattack3",
    "cent_powerattack4": "8071010_mco_powerattack4", "cent_powerattack5": "8071010_mco_powerattack5",
    "cent_powerattack6": "8071010_mco_powerattack6", "cent_powerattack7": "8071010_mco_powerattack7",
    "cent_powerattack8": "8071010_mco_powerattack8", "cent_powerattack9": "8071010_mco_powerattack9",
    "cent_powerattack10": "8071010_mco_powerattack10", "cent_powerattackloop1": "8071010_MCO_PowerAttackLoop1",
    "cent_powerattackoutro1": "8071010_MCO_PowerAttackOutro1", "cent_sprintattack": "8071010_MCO_SprintAttack",
    "cent_powerattack1_forward": "8071011_mco_powerattack1", "cent_attack_dir_right": "8071012_mco_attack1",
    "cent_attack_dir_back": "8071013_mco_attack1", "cent_attack_dir_left": "8071014_mco_attack1",
    "cent_chargeintro": "8071013_mco_powerattack1", "cent_outro_charge1": "8071015_MCO_PowerAttackOutro1",
    "cent_outro_charge2": "8071016_MCO_PowerAttackOutro1", "cent_outro_charge3": "8071017_MCO_PowerAttackOutro1",
}
NO_TRACE = {"cent_chargeintro", "cent_powerattackloop1"}

THRESH = 0.5       # fraction of peak hand speed defining a kinematic strike run
PAD_FRAMES = 1     # frame padding of kinematic runs
MERGE_GAP = 0.03   # clip-fraction gap below which intervals merge
MAX_FRAC = 0.60    # hard cap on total trace span per clip (includes multi-sweep powers)
SECONDARY_RATIO = 0.60
OVERLAP_TOL = 0.02


def parse_annot(xml_path):
    root = ET.parse(xml_path).getroot()
    o = [x for x in root.find("hksection").findall("hkobject") if x.get("class") == "hkaSplineCompressedAnimation"][0]
    gp = lambda n: o.find(f"hkparam[@name='{n}']")
    nf = int(gp("numFrames").text)
    duration = float(gp("duration").text)
    ev = []
    for tr in gp("annotationTracks").findall("hkobject"):
        for a in tr.find("hkparam[@name='annotations']").findall("hkobject"):
            t = float(a.findtext("hkparam[@name='time']"))
            txt = (a.findtext("hkparam[@name='text']") or "").strip()
            if not txt.startswith("animmotion"):
                ev.append((t, txt))
    ev.sort()
    return nf, ev, duration


def kin_profile(xml_path):
    anim = H.parse_anim_xml(xml_path)
    poses = AC.all_pos(anim)
    nf = anim["nframes"]
    frames = [AC.skeleton_at(anim, poses, float(f)) for f in range(nf)]
    rh = [fr[AC.I_RH][0] for fr in frames]
    lh = [fr[AC.I_LH][0] for fr in frames]
    dt = 1.0 / 30.0

    def speed(pts, f):
        a = pts[max(0, f - 1)]
        b = pts[min(nf - 1, f + 1)]
        return math.sqrt(sum((b[k] - a[k]) ** 2 for k in range(3))) / (2 * dt)

    rs = [speed(rh, f) for f in range(nf)]
    ls = [speed(lh, f) for f in range(nf)]
    return nf, rs, ls, [max(rs[f], ls[f]) for f in range(nf)]


def strike_runs(comb, frac=THRESH, pad=PAD_FRAMES):
    nf = len(comb)
    peak = max(range(nf), key=lambda f: comb[f])
    thr = frac * comb[peak]
    runs = []
    f = 0
    while f < nf:
        if comb[f] >= thr:
            a = f
            while f + 1 < nf and comb[f + 1] >= thr:
                f += 1
            b = f
            runs.append([max(0, a - pad), min(nf - 1, b + pad)])
        f += 1
    merged = []
    for a, b in runs:
        if merged and a <= merged[-1][1] + 1:
            merged[-1][1] = max(merged[-1][1], b)
        else:
            merged.append([a, b])
    out = []
    for a, b in merged:
        # core = the unpadded run (pad = PAD_FRAMES at each end)
        out.append({"a": a, "b": b, "ca": min(b, a + pad), "cb": max(a, b - pad), "ratio": max(comb[a:b + 1]) / comb[peak]})
    return out, peak, comb[peak]


def authored_window(ev, dur_s):
    """Single authored active-hit window (seconds) from weapon collision nodes / HitFrames."""
    weapon_adds = []
    other_events = []
    for t, txt in ev:
        if txt.startswith("Collision_Add.Node(WEAPON)"):
            m = txt.split("|ID(")
            nid = int(m[1].split(")")[0]) if len(m) > 1 else 1
            weapon_adds.append((t, nid))
        else:
            other_events.append((t, txt))
    if weapon_adds:
        t0 = min(t for t, _ in weapon_adds)
        open_ids = set()
        for t, nid in weapon_adds:
            if t >= t0 - 1e-6:
                open_ids.add(nid)
        for t, txt in sorted(other_events):
            if t <= t0 + 1e-6:
                continue
            if txt.startswith("Collision_Add.Node(WEAPON)"):
                open_ids.add(int(txt.split("|ID(")[1].split(")")[0]) if "|ID(" in txt else 1)
            elif txt.startswith("Collision_Remove.node(WEAPON)"):
                if "|ID(" in txt:
                    open_ids.discard(int(txt.split("|ID(")[1].split(")")[0]))
                else:
                    open_ids.clear()
            elif txt == "Collision_AttackEnd":
                open_ids.clear()
            if not open_ids:
                return (t0, min(t, dur_s))
        hits = [t for t, txt in ev if txt in ("HitFrame", "Hitframe")]
        b = max([dur_s] + hits) if not hits else max(hits) + 2.0 / 30.0
        return (t0, min(b, dur_s))
    hits = [t for t, txt in ev if txt in ("HitFrame", "Hitframe")]
    if hits:
        swing = [t for t, txt in ev if txt in ("weaponswing", "Weaponswing")]
        pre = [t for t, txt in ev if txt == "preHitFrame"]
        cand = ([min(swing)] if swing else []) + ([min(pre)] if pre else []) + [min(hits)]
        a = min(cand)
        b = max(max(hits) + 2.0 / 30.0, a + 1.0 / 30.0)
        return (a, min(b, dur_s))
    return None


def merge(intervals, gap):
    if not intervals:
        return []
    intervals = sorted(intervals)
    out = [list(intervals[0])]
    for a, b in intervals[1:]:
        if a <= out[-1][1] + gap:
            out[-1][1] = max(out[-1][1], b)
        else:
            out.append([a, b])
    return out


def build(conv, src, xml_dir, use_annot=True):
    xml_path = os.path.join(xml_dir, src + ".xml")
    nf_xml, ev, dur_s = parse_annot(xml_path) if use_annot else (0, [], 0.0)
    nf_k, rs, ls, comb = kin_profile(xml_path)
    if not use_annot:
        nf_xml, dur_s, ev = nf_k, (nf_k - 1) / 30.0, []
    hits = [t / dur_s for t, txt in ev if txt in ("HitFrame", "Hitframe")]
    pre = [t / dur_s for t, txt in ev if txt == "preHitFrame"]
    swing = [t / dur_s for t, txt in ev if txt in ("weaponswing", "Weaponswing")]
    auth_s = authored_window(ev, dur_s) if use_annot else None
    auth = [(auth_s[0] / dur_s, auth_s[1] / dur_s)] if auth_s else []
    runs, peak, vpeak = strike_runs(comb)
    chosen = []
    if conv in NO_TRACE:
        chosen = []
        auth = []
    elif not use_annot:
        chosen = [r for r in runs if r["a"] <= peak <= r["b"]]
    else:
        for r in runs:
            ra, rb = r["a"] / 30.0 / dur_s, r["b"] / 30.0 / dur_s
            ca, cb = r["ca"] / 30.0 / dur_s, r["cb"] / 30.0 / dur_s
            has_peak = r["a"] <= peak <= r["b"]
            # the run must reach into the authored window; a wind-up burst that only ends at
            # the window open (preHitFrame) is not a strike
            overlaps = bool(auth) and ca <= auth[0][1] + OVERLAP_TOL and cb > auth[0][0] + 0.01
            after_auth = bool(auth) and ca > auth[0][1] + OVERLAP_TOL
            if has_peak or overlaps:
                chosen.append(r)
            elif after_auth and r["ratio"] >= SECONDARY_RATIO:
                chosen.append(r)
    kin = [(r["a"] / 30.0 / dur_s, r["b"] / 30.0 / dur_s) for r in chosen]
    merged = merge(auth + kin, MERGE_GAP)
    merged = [[round(max(0.0, a), 4), round(min(1.0, b), 4)] for a, b in merged if b > a]
    capped = []
    for a, b in merged:
        if b - a > MAX_FRAC:
            b = a + MAX_FRAC
        capped.append([round(a, 4), round(b, 4)])
    # compact string used by the controller / plugin: "a:b;a:b"
    return {
        "clip": conv, "source": src, "frames": nf_k, "dur": round(dur_s, 4),
        "peak_frame": peak, "peak_t": round(peak / 30.0, 3), "peak_speed_mps": round(vpeak / 100.0, 2),
        "kin_runs": [[r["a"], r["b"], round(r["ratio"], 2)] for r in runs],
        "kin_selected": [[r["a"], r["b"]] for r in chosen],
        "kin_window": [[round(a, 4), round(b, 4)] for a, b in kin],
        "hits": [round(x, 4) for x in hits], "pre_hit": [round(x, 4) for x in pre],
        "weaponswing": [round(x, 4) for x in swing],
        "auth_window": [[round(a, 4), round(b, 4)] for a, b in auth],
        "trace": capped,
        "trace_str": ";".join(f"{a:.4f}:{b:.4f}" for a, b in capped),
        "rs": [round(x, 2) for x in rs], "ls": [round(x, 2) for x in ls],
    }


def main():
    res = {}
    for conv, src in SK_SRC.items():
        res[conv] = build(conv, src, os.path.join(ROOT, "_work", "anim2h", "xml"), use_annot=False)
    for conv, src in KOS_SRC.items():
        res[conv] = build(conv, src, os.path.join(ROOT, "_work", "king_of_swords", "work", "xml"), use_annot=True)
    cent_dir = os.path.join(ROOT, "_work", "centurion", "work", "xml")
    for conv, src in CENT_SRC.items():
        if not os.path.isfile(os.path.join(cent_dir, src + ".xml")):
            print("MISSING cent xml", conv, src, file=sys.stderr)
            continue
        res[conv] = build(conv, src, cent_dir, use_annot=True)
    out = os.path.join(os.path.dirname(__file__), "..", "windows_raw.json")
    json.dump(res, open(out, "w"), indent=1)
    # compact table for review
    print(f"{'clip':30} {'dur':>6} {'peak':>5} {'m/s':>5}  auth(u)                 trace(u)                          trace_str")
    for k, v in res.items():
        print(f"{k:30} {v['dur']:6.3f} {v['peak_frame']:5d} {v['peak_speed_mps']:5.1f}  {v['auth_window']!s:23} {v['trace']!s:33} {v['trace_str']}")


if __name__ == "__main__":
    main()
