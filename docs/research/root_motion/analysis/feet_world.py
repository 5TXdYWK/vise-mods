import os, sys, math
ROOT = os.getcwd()
sys.path.insert(0, os.path.join(ROOT, "_work", "king_of_swords", "work"))
import analyze_kos as A
A.XML = os.path.join(ROOT, "_work", "anim2h", "xml")
for stem in ["2hm_attackpower", "2hm_attackright", "2hm_attackpowerforward", "2hm_runfwdattackleft"]:
    anim = A.H.parse_anim_xml(os.path.join(A.XML, stem + ".xml"))
    poses = A.all_pos(anim)
    nf = anim["nframes"]
    frames = [A.skeleton_at(anim, poses, float(f)) for f in range(nf)]
    com = [fr[A.I_COM][0] for fr in frames]
    lf = [fr[A.I_LF][0] for fr in frames]
    rf = [fr[A.I_RF][0] for fr in frames]
    print("="*90); print(stem, "nf", nf)
    step = max(1, nf//12)
    print("  COM rel f0:", " ".join("f%d:(%+.2f,%+.2f,%+.2f)" % (f, com[f][0]-com[0][0], com[f][1]-com[0][1], com[f][2]-com[0][2]) for f in range(0,nf,step)))
    print("  Lf  rel f0:", " ".join("f%d:(%+.2f,%+.2f)" % (f, lf[f][0]-lf[0][0], lf[f][1]-lf[0][1]) for f in range(0,nf,step)))
    print("  Rf  rel f0:", " ".join("f%d:(%+.2f,%+.2f)" % (f, rf[f][0]-rf[0][0], rf[f][1]-rf[0][1]) for f in range(0,nf,step)))
    # min foot z per frame to see ground contact
    print("  Lf z:", " ".join("%.2f" % lf[f][2] for f in range(0,nf,step)))
    print("  Rf z:", " ".join("%.2f" % rf[f][2] for f in range(0,nf,step)))
