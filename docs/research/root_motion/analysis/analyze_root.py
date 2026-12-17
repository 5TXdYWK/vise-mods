"""Analyze authored root motion channels across 2H + KOS source XMLs.

Reads only: prints animmotion annotation curves and COM horizontal track curves.
Model space: +x right, +y forward, +z up; metres.
"""
import glob
import json
import math
import os
import sys
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "VI-Katana", "converter"))
import hkx_to_vian as H  # noqa: E402

SKEL = os.path.join(ROOT, "VI-Katana", "converter", "skyrimse_skeleton.json")
SN, SP, SR, SSP = H.load_skeleton(SKEL)
SKEL4 = (SN, SP, SR, SSP)

KOS_XML = os.path.join(ROOT, "_work", "king_of_swords", "work", "xml")
TWO_XML = os.path.join(ROOT, "_work", "anim2h", "xml")

CLIPS_2H = [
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
CLIPS_KOS = [
    ("katana_kos_attack1", "mco_attack1"),
    ("katana_kos_attack2", "mco_attack2"),
    ("katana_kos_attack3", "mco_attack3"),
    ("katana_kos_power1", "mco_powerattack1"),
    ("katana_kos_power2", "mco_powerattack2"),
    ("katana_kos_power3", "mco_powerattack3"),
    ("katana_kos_power4", "mco_powerattack4"),
    ("katana_kos_power5", "mco_powerattack5"),
]


def animmotion_samples(xml_path):
    root = ET.parse(xml_path).getroot()
    o = [x for x in root.find("hksection").findall("hkobject") if x.get("class") == "hkaSplineCompressedAnimation"][0]
    out = []
    for tr in o.find("hkparam[@name='annotationTracks']").findall("hkobject"):
        for a in tr.find("hkparam[@name='annotations']").findall("hkobject"):
            txt = (a.findtext("hkparam[@name='text']") or "").strip()
            if txt.startswith("animmotion"):
                parts = txt.split()
                t = float(a.findtext("hkparam[@name='time']"))
                out.append((t, float(parts[1]), float(parts[2]), float(parts[3])))
    out.sort()
    # dedupe identical samples (annotations can be mirrored across tracks)
    uniq = []
    for s in out:
        if not uniq or abs(uniq[-1][0] - s[0]) > 1e-6 or any(abs(uniq[-1][k] - s[k]) > 1e-9 for k in (1, 2, 3)):
            uniq.append(s)
    return out, uniq


def clip_stats(xml_path, out_fps=30.0):
    anim = H.parse_anim_xml(xml_path)
    if not any(anim["track_names"]):
        anim["track_to_bone"] = list(range(anim["ntracks"]))
    com_idx = SN.index("NPC COM [COM ]")
    com_track = None
    for ti, bi in enumerate(anim["track_to_bone"]):
        if bi == com_idx:
            com_track = ti
            break
    n = max(2, int(round(anim["duration"] * out_fps)) + 1)
    offsets_ref = H.decode_com_positions(anim, com_track, n, out_fps, origin=tuple(c * 0.01 for c in SSP[com_idx]))
    offsets_f0 = H.decode_com_positions(anim, com_track, n, out_fps, origin=None)
    raw, uniq = animmotion_samples(xml_path)
    return anim, n, offsets_ref, offsets_f0, raw, uniq


def summarize(name, stem, xml_path):
    anim, n, off_ref, off_f0, raw, uniq = clip_stats(xml_path)
    dur = anim["duration"]
    print("=" * 100)
    print(f"{name} ({stem}): frames={n} dur={dur:.4f}s tracks={anim['ntracks']}")
    if uniq:
        ts = [s[0] for s in uniq]
        xs = [s[1] * 0.01 for s in uniq]
        ys = [s[2] * 0.01 for s in uniq]
        zs = [s[3] * 0.01 for s in uniq]
        mono = all(ys[i + 1] >= ys[i] - 1e-6 for i in range(len(ys) - 1))
        print(f"  animmotion: raw={len(raw)} uniq={len(uniq)} t={ts[0]:.3f}..{ts[-1]:.3f} "
              f"x={min(xs):+.3f}..{max(xs):+.3f} y={min(ys):+.3f}..{max(ys):+.3f} z={min(zs):+.3f}..{max(zs):+.3f} "
              f"last={ys[-1]:+.3f} monotonic={mono}")
        # sample at 0.10s; show cumulative y
        row = []
        last_t = -1
        for t, x, y, z in uniq:
            if t - last_t >= 0.1 - 1e-6 or t == ts[-1]:
                if t - last_t >= 0.1 - 1e-6:
                    row.append(f"{t:.2f}:{y*0.01:.3f}")
                    last_t = t
        if not row or row[-1].split(":")[0] != f"{ts[-1]:.2f}":
            row.append(f"{ts[-1]:.2f}:{ys[-1]:.3f}")
        print("    y(t) m: " + " ".join(row))
        # per-frame diff stats
        dy = [ys[i + 1] - ys[i] for i in range(len(ys) - 1)]
        print(f"    step m/frame min={min(dy):+.4f} max={max(dy):+.4f} avg_nonzero={sum(d for d in dy if d>1e-5)/max(1,sum(1 for d in dy if d>1e-5)):.4f}")
    else:
        print("  animmotion: none")
    # COM track relative to f0
    xs = [o[0] for o in off_f0]
    ys = [o[1] for o in off_f0]
    zs = [o[2] for o in off_f0]
    hd = [math.hypot(x, y) for x, y in zip(xs, ys)]
    imax = max(range(n), key=lambda i: hd[i])
    path = sum(math.hypot(xs[i + 1] - xs[i], ys[i + 1] - ys[i]) for i in range(n - 1))
    print(f"  COM vs f0 (m): x={min(xs):+.3f}..{max(xs):+.3f} y={min(ys):+.3f}..{max(ys):+.3f} z={min(zs):+.3f}..{max(zs):+.3f} "
          f"peak_h={hd[imax]:.3f}@f{imax}({imax/30:.2f}s) end=({xs[-1]:+.3f},{ys[-1]:+.3f},{zs[-1]:+.3f}) path={path:.3f}")
    # body offset clamps (relative ref)
    ox = [o[0] for o in off_ref]
    oy = [o[1] for o in off_ref]
    oz = [o[2] for o in off_ref]
    # feet relative to origin horizontal net travel: not computed here (heavy)
    return {
        "name": name, "stem": stem, "frames": n, "dur": dur,
        "anim_total": (uniq[-1][2] * 0.01) if uniq else 0.0,
        "anim_samples": [(round(t, 4), round(x * 0.01, 4), round(y * 0.01, 4), round(z * 0.01, 4)) for t, x, y, z in uniq],
        "com_peak": max(hd), "com_peak_f": imax, "com_end": [xs[-1], ys[-1], zs[-1]],
        "com_curve": [[round(x, 4), round(y, 4)] for x, y in zip(xs, ys)],
    }


def main():
    out = []
    which = sys.argv[1] if len(sys.argv) > 1 else "all"
    if which in ("all", "kos"):
        for name, stem in CLIPS_KOS:
            out.append(summarize(name, stem, os.path.join(KOS_XML, stem + ".xml")))
    if which in ("all", "2h"):
        for name, stem in CLIPS_2H:
            out.append(summarize(name, stem, os.path.join(TWO_XML, stem + ".xml")))
    if which == "all":
        with open(os.path.join(HERE, "root_analysis.json"), "w", encoding="utf-8") as f:
            json.dump(out, f, indent=1)
    print("=" * 100)
    print(f"{'clip':32s} {'frames':>6s} {'dur':>6s} {'anim_total':>10s} {'COM_peak':>9s} {'COM_end_h':>9s}")
    for r in out:
        print(f"{r['name']:32s} {r['frames']:6d} {r['dur']:6.3f} {r['anim_total']:10.3f} {r['com_peak']:9.3f} "
              f"{math.hypot(r['com_end'][0], r['com_end'][1]):9.3f}")


if __name__ == "__main__":
    main()
