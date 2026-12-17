// Offline check of pose_core.hpp with a version 3 (RDR2) clip: a GTA-like fake skeleton (4 spine
// bones, Neck_1, 3-joint fingers, T-pose bind, model space turned 30 degrees) in three bone-axis
// conventions. Every posed bone must point where the clip points it.
#include "../src/pose_core.hpp"

#include <cstdio>
#include <cstdlib>
#include <string>

using namespace vip;

struct FakeBone {
    std::string name;
    int parent;
    V3 pos;   // world, before the model turn
    V3 dir;   // world direction of the bone (to its child), forward = +y
};

static Q qz(float deg)
{
    const float h = deg * 3.14159265f / 360.0f;
    return {0, 0, std::sin(h), std::cos(h)};
}

static float angle_deg(V3 a, V3 b)
{
    const float c = std::fmax(-1.0f, std::fmin(1.0f, dot(norm(a), norm(b))));
    return std::acos(c) * 57.29578f;
}

static float qangle_deg(Q a, Q b)
{
    const float d = std::fabs(qdot(qnorm(a), qnorm(b)));
    return 2.0f * std::acos(std::fmin(1.0f, d)) * 57.29578f;
}

// In RAGE's +X-along-bone convention pose_core's evaluate() applies an anatomical
// 1-DOF elbow hinge projection to UpperArm/Forearm when arm_hinge_ok is set. Clips
// with off-plane elbow bends or axial forearm twist (e.g. the 2H katana set) are
// intentionally rolled onto the hinge, so those two bones are checked by limb
// direction (with a small allowance) instead of raw roll.
static int hinge_side(const std::string& name)
{
    if (name == "SKEL_L_UpperArm" || name == "SKEL_L_Forearm")
        return 0;
    if (name == "SKEL_R_UpperArm" || name == "SKEL_R_Forearm")
        return 1;
    return -1;
}

static std::vector<FakeBone> make_bones()
{
    std::vector<FakeBone> b;
    auto add = [&](const std::string& n, int p, V3 pos, V3 dir) {
        b.push_back({n, p, pos, norm(dir)});
        return static_cast<int>(b.size()) - 1;
    };
    const int root = add("SKEL_ROOT", -1, {0, 0, 1.0f}, {0, 0, 1});
    const int pel = add("SKEL_Pelvis", root, {0, 0, 1.0f}, {0, 0, -1});
    const int sr = add("SKEL_Spine_Root", root, {0, 0, 1.0f}, {0, 0, 1});
    int prev = sr;
    float z = 1.05f;
    for (int i = 0; i < 4; ++i) {
        prev = add("SKEL_Spine" + std::to_string(i), prev, {0, 0, z}, {0, 0, 1});
        z += 0.12f;
    }
    const int sp3 = prev;
    const int neck = add("SKEL_Neck_1", sp3, {0, 0, z}, {0, 0, 1});
    add("SKEL_Head", neck, {0, 0, z + 0.1f}, {0, 0, 1});
    for (int side = 0; side < 2; ++side) {
        const char* s = side == 0 ? "L" : "R";
        const float sx = side == 0 ? -1.0f : 1.0f; // left is -x
        const float sh = z - 0.05f;
        const int cl = add(std::string("SKEL_") + s + "_Clavicle", sp3, {sx * 0.03f, 0, sh}, {sx, 0, 0});
        const int ua = add(std::string("SKEL_") + s + "_UpperArm", cl, {sx * 0.18f, 0, sh}, {sx, 0, 0});
        const int fa = add(std::string("SKEL_") + s + "_Forearm", ua, {sx * 0.46f, 0, sh}, {sx, 0, 0});
        const int ha = add(std::string("SKEL_") + s + "_Hand", fa, {sx * 0.71f, 0, sh}, {sx, 0, 0});
        for (int f = 0; f < 5; ++f) {
            int fp = ha;
            for (int j = 0; j < 3; ++j)
                fp = add(std::string("SKEL_") + s + "_Finger" + std::to_string(f) + std::to_string(j), fp,
                         {sx * (0.79f + 0.04f * j), 0.04f - 0.02f * f, sh}, {sx, 0, 0});
        }
        const int th = add(std::string("SKEL_") + s + "_Thigh", pel, {sx * 0.1f, 0, 0.95f}, {0, 0, -1});
        const int ca = add(std::string("SKEL_") + s + "_Calf", th, {sx * 0.1f, 0, 0.5f}, {0, 0, -1});
        const int fo = add(std::string("SKEL_") + s + "_Foot", ca, {sx * 0.1f, 0, 0.08f}, {0, 0.95f, -0.3f});
        add(std::string("SKEL_") + s + "_Toe0", fo, b[fo].pos + b[fo].dir * 0.135f, {0, 1, 0});
    }
    return b;
}

// convention 0: x along the bone (RDR2's), 1: y along the bone, 2: left side x pointing backwards
static Q bone_world_rot(const FakeBone& fb, int convention)
{
    const V3 x = fb.dir;
    V3 up = std::fabs(x.z) > 0.9f ? V3{0, 1, 0} : V3{0, 0, 1};
    V3 y = norm(up - x * dot(up, x));
    if (std::fabs(x.z) > 0.9f)
        y = norm(V3{0, 1, 0} - x * dot(V3{0, 1, 0}, x));
    const V3 zc = cross(x, y);
    Q r = from_columns(x, y, zc);
    if (convention == 1)
        r = mul(r, qz(-90)); // local +y now points along the bone
    if (convention == 2 && fb.name.find("_L_") != std::string::npos)
        r = mul(r, qz(180)); // left bones point along -x
    return r;
}

static int run(const Clip& clip, int convention)
{
    const std::vector<FakeBone> fb = make_bones();
    const int n = static_cast<int>(fb.size());
    const Q turn = qz(30);
    std::vector<Q> wr(n);
    std::vector<V3> wp(n);
    for (int i = 0; i < n; ++i) {
        wr[i] = qnorm(mul(turn, bone_world_rot(fb[i], convention)));
        wp[i] = rotate(turn, fb[i].pos);
    }
    Skeleton s;
    s.parent.resize(n);
    s.bind_rot.resize(n);
    s.bind_pos.resize(n);
    for (int i = 0; i < n; ++i) {
        const int p = fb[i].parent;
        s.parent[i] = p;
        s.bind_rot[i] = p < 0 ? wr[i] : qnorm(mul(conj(wr[p]), wr[i]));
        s.bind_pos[i] = p < 0 ? wp[i] : rotate(conj(wr[p]), wp[i] - wp[p]);
    }
    s.entry_bone.assign(clip.entries.size(), -1);
    for (size_t e = 0; e < clip.entries.size(); ++e)
        for (int i = 0; i < n; ++i)
            if (joaat(fb[i].name.c_str()) == clip.entries[e].tag ||
                (clip.entries[e].alt_tag && joaat(fb[i].name.c_str()) == clip.entries[e].alt_tag))
                s.entry_bone[e] = i;

    Retarget r;
    if (!r.prepare(clip, s)) {
        std::printf("FAIL prepare: %s\n", r.note.c_str());
        return 1;
    }
    std::printf("convention %d: mapped %d, write %zu, offset bones %zu, basis (%.3f %.3f %.3f %.3f), axes %d same / %d flipped / %d turned\n",
                convention, r.mapped, r.write.size(), r.offset_bones.size(), r.basis.x, r.basis.y, r.basis.z, r.basis.w,
                r.axes_same, r.axes_flipped, r.axes_turned);
    int bad = 0;
    float worst_dir = 0, worst_rot = 0;
    for (float t : {0.0f, 0.37f, 1.1f, 2.5f, 4.0f}) {
        std::vector<Q> rot;
        std::vector<V3> pos;
        r.evaluate(clip, s, t, rot, pos);
        std::vector<Q> lq = s.bind_rot;
        std::vector<V3> lp = s.bind_pos;
        for (size_t i = 0; i < r.write.size(); ++i)
            lq[r.write[i]] = rot[i];
        for (size_t k = 0; k < r.offset_bones.size(); ++k)
            lp[r.offset_bones[k]] = pos[k];
        std::vector<Q> gq(n);
        std::vector<V3> gp(n);
        for (int i = 0; i < n; ++i) {
            const int p = s.parent[i];
            gq[i] = p < 0 ? lq[i] : qnorm(mul(gq[p], lq[i]));
            gp[i] = p < 0 ? lp[i] : gp[p] + rotate(gq[p], lp[i]);
        }
        V3 off;
        std::vector<Q> w;
        clip.sample(t, off, w);
        for (size_t e = 0; e < clip.entries.size(); ++e) {
            const int b = s.entry_bone[e];
            if (b < 0)
                continue;
            const Q want = qnorm(mul(r.basis, w[e])); // clip bone frame in the game's model space
            // direction: to the first mapped child down the chain
            for (int c = 0; c < n; ++c) {
                if (s.parent[c] != b)
                    continue;
                bool child_mapped = false;
                for (size_t e2 = 0; e2 < clip.entries.size(); ++e2)
                    if (s.entry_bone[e2] == c)
                        child_mapped = true;
                if (!child_mapped)
                    continue;
                // only the chain child the clip names (fingers: the middle finger for the hand)
                const int ce = clip.entries[e].child_entry;
                bool on_chain = false;
                for (int x = ce, guard = 0; x >= 0 && guard < 64; x = clip.entries[x].child_entry, ++guard)
                    if (s.entry_bone[x] == c)
                        on_chain = true;
                if (!on_chain)
                    continue;
                const float da = angle_deg(gp[c] - gp[b], rotate(want, V3{1, 0, 0}));
                worst_dir = std::fmax(worst_dir, da);
                // the hinge projection may shift a projected arm segment's direction slightly
                const int hs = hinge_side(fb[b].name);
                const bool hinged = hs >= 0 && r.arm_hinge_ok[hs];
                const float dir_limit = hinged ? 2.5f : 1.0f;
                if (da > dir_limit) {
                    if (++bad < 8)
                        std::printf("  t=%.2f %s -> %s direction off by %.2f deg\n", t, fb[b].name.c_str(), fb[c].name.c_str(), da);
                }
            }
            const int hb = hinge_side(fb[b].name);
            if (convention == 0 && !(hb >= 0 && r.arm_hinge_ok[hb])) {
                const float ra = qangle_deg(gq[b], want);
                worst_rot = std::fmax(worst_rot, ra);
                if (ra > 1.0f && ++bad < 8)
                    std::printf("  t=%.2f %s rotation off by %.2f deg\n", t, fb[b].name.c_str(), ra);
            }
        }
    }
    std::printf("  worst direction error %.3f deg, worst full-rotation error %.3f deg (non-hinge bones): %s\n", worst_dir, worst_rot,
                bad ? "FAIL" : "PASS");

    // Grounding & live-facing check: configure SKEL_ROOT as the single position target with a shifted
    // AND 180-deg-rotated live idle pose (like RAGE bind -Y vs live gameplay +Y).
    if (convention == 0 && r.root_bone >= 0) {
        std::vector<Q> live_rot = s.bind_rot;
        std::vector<V3> live_pos = s.bind_pos;
        live_rot[r.root_bone] = qnorm(mul(qz(180), live_rot[r.root_bone]));
        live_pos[r.root_bone].z -= 0.08f; // simulate standing idle 8 cm lower than bind pose
        r.configure_grounding(clip, s, {r.root_bone}, live_rot, live_pos);
        float min_clear = 1e9f;
        for (uint32_t f = 0; f < clip.frames; ++f) {
            if ((clip.flags & kClipGroundStandingOnly) && clip.data[f * clip.stride() + 2] * r.scale < -0.20f)
                continue;
            std::vector<Q> rot;
            std::vector<V3> pos;
            r.evaluate(clip, s, f / clip.fps, rot, pos);
            std::vector<Q> lq = live_rot;
            std::vector<V3> lp = live_pos;
            for (size_t i = 0; i < r.write.size(); ++i)
                lq[r.write[i]] = rot[i];
            for (size_t k = 0; k < r.pos_bones.size() && k < pos.size(); ++k)
                lp[r.pos_bones[k]] = pos[k];
            std::vector<Q> gq(n);
            std::vector<V3> gp(n);
            for (int i = 0; i < n; ++i) {
                const int p = s.parent[i];
                gq[i] = p < 0 ? lq[i] : qnorm(mul(gq[p], lq[i]));
                gp[i] = p < 0 ? lp[i] : gp[p] + rotate(gq[p], lp[i]);
            }
            const int lf = r.leg_bones[2], lto = r.leg_bones[3], rf = r.leg_bones[6], rto = r.leg_bones[7];
            float c = std::fmin(gp[lf].z - r.ref_ankle_z, gp[rf].z - r.ref_ankle_z);
            if (r.has_toes && lto >= 0 && rto >= 0)
                c = std::fmin(c, std::fmin(gp[lto].z - r.ref_toe_z, gp[rto].z - r.ref_toe_z));
            min_clear = std::fmin(min_clear, c);
        }
        const float basis_err = qangle_deg(r.basis, qz(210));
        const bool g_ok = r.used_live_idle && r.used_live_basis && std::fabs(min_clear) < 0.005f && basis_err < 1.0f;
        std::printf("  grounding+facing (root=%d, live=%d, lbasis=%d, scale=%.2f, bias=%+.3fm): min foot %+.4fm, basis err %.2f deg: %s\n",
                    r.root_bone, r.used_live_idle ? 1 : 0, r.used_live_basis ? 1 : 0, r.scale, r.ground_bias, min_clear,
                    basis_err, g_ok ? "PASS" : "FAIL");
        if (!g_ok)
            ++bad;

        // Regression test: tilted live SKEL_ROOT (40 deg) + missing parent track (Spine_Root / Clavicle)
        // must still land writable children at the exact upright world orientation.
        {
            const Q tilt{std::sin(20.0f * 3.14159265f / 180.0f), 0.0f, 0.0f, std::cos(20.0f * 3.14159265f / 180.0f)};
            const Q tilted_root = qnorm(mul(tilt, live_rot[0]));
            std::vector<uint8_t> writable(r.write.size(), 1u);
            std::vector<Q> fb_lrot(r.write.size());
            for (size_t i = 0; i < r.write.size(); ++i) {
                const int b = r.write[i];
                fb_lrot[i] = s.bind_rot[b];
                if (fb[b].name == "SKEL_Spine_Root" || fb[b].name == "SKEL_L_Clavicle")
                    writable[i] = 0u;
            }
            std::vector<Q> rot_t;
            std::vector<V3> pos_t;
            r.evaluate(clip, s, 0.5f, rot_t, pos_t, &tilted_root, writable.data(), fb_lrot.data());
            std::vector<Q> lq = s.bind_rot;
            lq[0] = tilted_root;
            for (size_t i = 0; i < r.write.size(); ++i)
                if (writable[i])
                    lq[r.write[i]] = rot_t[i];
            std::vector<Q> gq(n);
            for (int i = 0; i < n; ++i) {
                const int p = s.parent[i];
                gq[i] = p < 0 ? lq[i] : qnorm(mul(gq[p], lq[i]));
            }
            V3 off;
            std::vector<Q> cw;
            clip.sample(0.5f, off, cw);
            float max_child_err = 0.0f;
            for (size_t i = 0; i < r.write.size(); ++i) {
                if (!writable[i])
                    continue;
                const int b = r.write[i];
                const int e = r.bone_entry[b];
                const int hs = hinge_side(fb[b].name);
                if (e < 0 || (hs >= 0 && r.arm_hinge_ok[hs]))
                    continue;
                const Q want = qnorm(mul(mul(mul(r.basis, cw[e]), conj(r.basis)), r.target[e]));
                max_child_err = std::fmax(max_child_err, qangle_deg(gq[b], want));
            }
            // Also verify elevated/floating frame (+0.33m) is rejected by configure_grounding
            std::vector<V3> float_lpos = live_pos;
            float_lpos[0].z += 0.33f;
            Retarget rf;
            rf.prepare(clip, s);
            rf.configure_grounding(clip, s, {0}, live_rot, float_lpos, true);
            const bool npc_ok = max_child_err < 0.25f && !rf.used_live_idle && std::fabs(rf.ground_bias) < 0.16f;
            std::printf("  npc tilt+missing-track+float guard: child err %.3f deg, float_live=%d, float_bias=%+.3fm: %s\n",
                        max_child_err, rf.used_live_idle ? 1 : 0, rf.ground_bias, npc_ok ? "PASS" : "FAIL");
            if (!npc_ok)
                ++bad;
        }
    }
    return bad ? 1 : 0;
}

// Root-motion block consistency: v4 clips carry one cumulative (x right, y forward) sample per
// frame; sample_root must match the stored frame values, interpolate linearly between frames,
// hold the last value past the end, and stay within sane per-frame step bounds. Clips without
// a root curve (v2/v3) must report zero root motion.
static int check_root_motion(const Clip& clip)
{
    float x0 = 1, y0 = 1;
    clip.sample_root(0.0f, x0, y0);
    if (!clip.has_root_motion()) {
        float xm = 1, ym = 1;
        clip.sample_root(clip.duration() * 0.5f, xm, ym);
        const bool ok = x0 == 0.0f && y0 == 0.0f && xm == 0.0f && ym == 0.0f;
        std::printf("root motion: none -> zero curve: %s\n", ok ? "PASS" : "FAIL");
        return ok ? 0 : 1;
    }
    int bad = 0;
    if (clip.root_xy.size() != static_cast<size_t>(clip.frames) * 2u) {
        std::printf("root motion: FAIL wrong block size (%zu floats for %u frames)\n", clip.root_xy.size(), clip.frames);
        return 1;
    }
    const size_t n = clip.frames;
    const bool start_ok = std::fabs(clip.root_xy[0]) <= 1e-4f && std::fabs(clip.root_xy[1]) <= 1e-4f;
    if (!start_ok && ++bad < 8)
        std::printf("  root curve does not start at zero: (%.4f, %.4f)\n", clip.root_xy[0], clip.root_xy[1]);
    float max_step = 0.0f, max_eval_err = 0.0f;
    bool finite = true, nondecreasing = true;
    for (size_t f = 0; f < n; ++f) {
        const float x = clip.root_xy[2 * f], y = clip.root_xy[2 * f + 1];
        if (!std::isfinite(x) || !std::isfinite(y)) {
            finite = false;
            continue;
        }
        if (f + 1 < n) {
            const float nx = clip.root_xy[2 * (f + 1)], ny = clip.root_xy[2 * (f + 1) + 1];
            const float step = std::sqrt((nx - x) * (nx - x) + (ny - y) * (ny - y));
            max_step = std::fmax(max_step, step);
            if (ny < y - 1e-4f)
                nondecreasing = false;
        }
        float sx = 0, sy = 0;
        clip.sample_root(static_cast<float>(f) / clip.fps, sx, sy);
        const float e = std::sqrt((sx - x) * (sx - x) + (sy - y) * (sy - y));
        max_eval_err = std::fmax(max_eval_err, e);
        if (e > 1e-4f && ++bad < 8)
            std::printf("  frame %zu sample mismatch: stored (%.4f, %.4f) sampled (%.4f, %.4f)\n", f, x, y, sx, sy);
    }
    if (finite && n > 1) {
        // midpoint linear interpolation between two frames
        const float t = 1.5f / clip.fps;
        float sx = 0, sy = 0;
        clip.sample_root(t, sx, sy);
        const float ex = 0.5f * (clip.root_xy[2] + clip.root_xy[4]);
        const float ey = 0.5f * (clip.root_xy[3] + clip.root_xy[5]);
        max_eval_err = std::fmax(max_eval_err, std::sqrt((sx - ex) * (sx - ex) + (sy - ey) * (sy - ey)));
        // past the end the one-shot curve holds its final value
        float hx = 0, hy = 0;
        clip.sample_root(clip.duration() + 1.0f, hx, hy);
        const float hold_err = std::sqrt((hx - clip.root_xy[2 * (n - 1)]) * (hx - clip.root_xy[2 * (n - 1)]) +
                                         (hy - clip.root_xy[2 * (n - 1) + 1]) * (hy - clip.root_xy[2 * (n - 1) + 1]));
        const bool end_ok = hold_err <= 1e-4f &&
                            std::fmax(std::fabs(clip.root_xy[2 * (n - 1)]), std::fabs(clip.root_xy[2 * (n - 1) + 1])) > 1e-4f;
        // per-frame step sanity (source clips step <= 0.12 m/frame at 30 fps)
        const bool data_ok = start_ok && finite && max_step <= 0.50f && max_eval_err <= 2e-4f && end_ok;
        std::printf("root motion: %u frames, total (%.3f, %.3f) m, max step %.3f m/frame, eval err %.5f m, "
                    "forward monotonic %s: %s\n",
                    clip.frames, clip.root_xy[2 * (n - 1)], clip.root_xy[2 * (n - 1) + 1], max_step, max_eval_err,
                    nondecreasing ? "yes" : "no", data_ok ? "PASS" : "FAIL");
        if (!data_ok)
            ++bad;
    } else if (!finite) {
        ++bad;
    }
    return bad ? 1 : 0;
}

// RAGE-native roll / joint-frame invariants on the stored clip itself (independent of the
// fake skeleton's axis convention):
//  * elbow hinge: UpperArm local +Z equals the elbow bend-plane normal (RDR2/GTA VI clips: 0 deg)
//  * Spine_Root +X follows the spine (Spine0), not the COM->Spine0 offset of the source rig
//  * finger hinge axes (index..little) lie on the hand's local Y (curl axis), i.e. hand +Z is the
//    palm normal and the hand->finger bind twist follows RAGE's convention
static int check_rage_roll(const Clip& clip)
{
    std::vector<float> spine_angles;
    float elbow_worst = 0.0f;
    double fy_num[2] = {0.0, 0.0}, fy_den[2] = {0.0, 0.0};
    for (uint32_t f = 0; f < clip.frames; ++f) {
        V3 off;
        std::vector<Q> w;
        clip.sample(static_cast<float>(f) / clip.fps, off, w);
        auto q_of = [&](const char* name, Q& out) -> bool {
            const uint32_t tag = joaat(name);
            for (size_t e = 0; e < clip.entries.size(); ++e)
                if (clip.entries[e].tag == tag) {
                    out = w[e];
                    return true;
                }
            return false;
        };
        for (int side = 0; side < 2; ++side) {
            const char* s = side == 0 ? "L" : "R";
            Q qu{}, qf{};
            if (q_of((std::string("SKEL_") + s + "_UpperArm").c_str(), qu) &&
                q_of((std::string("SKEL_") + s + "_Forearm").c_str(), qf)) {
                const V3 u = norm(rotate(qu, V3{1, 0, 0})), v = norm(rotate(qf, V3{1, 0, 0}));
                const float bend_deg = std::acos(std::fmax(-1.0f, std::fmin(1.0f, dot(u, v)))) * 57.29578f;
                const V3 c = cross(u, v);
                if (bend_deg >= 15.0f && bend_deg <= 165.0f && len(c) > 1e-4f) {
                    const V3 z = norm(rotate(qu, V3{0, 0, 1}));
                    const float a = std::acos(std::fmax(-1.0f, std::fmin(1.0f, std::fabs(dot(z, norm(c)))))) * 57.29578f;
                    elbow_worst = std::fmax(elbow_worst, a);
                }
            }
            Q qh{}, qp{}, qc{};
            if (q_of((std::string("SKEL_") + s + "_Hand").c_str(), qh)) {
                for (int finger : {1, 2, 3, 4}) {
                    const std::string pn = std::string("SKEL_") + s + "_Finger" + std::to_string(finger) + "0";
                    const std::string cn = std::string("SKEL_") + s + "_Finger" + std::to_string(finger) + "1";
                    if (!q_of(pn.c_str(), qp) || !q_of(cn.c_str(), qc))
                        continue;
                    Q rel = qnorm(mul(conj(qp), qc));
                    if (rel.w < 0.0f)
                        rel = {-rel.x, -rel.y, -rel.z, -rel.w};
                    const float ang = 2.0f * std::acos(std::fmax(-1.0f, std::fmin(1.0f, rel.w)));
                    if (ang < 0.087f)
                        continue;
                    const float sn = std::sqrt(std::fmax(0.0f, 1.0f - rel.w * rel.w));
                    if (sn < 1e-5f)
                        continue;
                    const V3 axis_local{rel.x / sn, rel.y / sn, rel.z / sn};
                    const V3 axis_hand = rotate(qnorm(mul(conj(qh), qp)), axis_local);
                    fy_num[side] += std::fabs(axis_hand.y) * ang;
                    fy_den[side] += ang;
                }
            }
        }
        Q qsr{}, qsp{};
        if (q_of("SKEL_Spine_Root", qsr) && q_of("SKEL_Spine0", qsp)) {
            const V3 a = norm(rotate(qsr, V3{1, 0, 0})), b = norm(rotate(qsp, V3{1, 0, 0}));
            spine_angles.push_back(std::acos(std::fmax(-1.0f, std::fmin(1.0f, dot(a, b)))) * 57.29578f);
        }
    }
    float spine_med = 0.0f;
    if (!spine_angles.empty()) {
        std::sort(spine_angles.begin(), spine_angles.end());
        spine_med = spine_angles[spine_angles.size() / 2];
    }
    const float fy_l = fy_den[0] > 0.0 ? static_cast<float>(fy_num[0] / fy_den[0]) : 0.0f;
    const float fy_r = fy_den[1] > 0.0 ? static_cast<float>(fy_num[1] / fy_den[1]) : 0.0f;
    const bool ok = elbow_worst <= 5.0f && spine_med <= 35.0f && fy_l >= 0.80f && fy_r >= 0.80f;
    std::printf("RAGE roll invariants: elbow hinge max %.2f deg, Spine_Root/Spine0 median %.1f deg, "
                "finger curl axis hand-local Y (L %.2f, R %.2f): %s\n",
                elbow_worst, spine_med, fy_l, fy_r, ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}

int main(int argc, char** argv)
{
    if (argc < 2) {
        std::puts("usage: test_v3 <clip.vian>");
        return 2;
    }
    Clip clip;
    std::string err;
    std::wstring wpath(argv[1], argv[1] + std::strlen(argv[1]));
    if (!clip.load(wpath.c_str(), err)) {
        std::printf("FAIL load: %s\n", err.c_str());
        return 1;
    }
    std::printf("clip: version %u, %u frames, intro %u, %zu entries, flags %u\n", clip.version, clip.frames, clip.loop_start,
                clip.entries.size(), clip.flags);
    // the intro plays once, then the loop part repeats
    uint32_t f0, f1;
    float a;
    clip.frame_at(clip.duration() + 0.5f / clip.fps, f0, f1, a);
    const bool wrap_ok = f0 >= clip.loop_start;
    std::printf("after one pass: frame %u (loop starts at %u): %s\n", f0, clip.loop_start, wrap_ok ? "PASS" : "FAIL");
    int fails = wrap_ok ? 0 : 1;
    if (clip.loop && clip.frames > clip.loop_start + 8u) {
        V3 o0, o1;
        std::vector<Q> q0, q1;
        clip.sample(clip.duration() - 1e-4f, o0, q0);
        clip.sample(clip.duration(), o1, q1);
        float max_deg = 0.0f;
        for (size_t i = 0; i < q0.size(); ++i)
            max_deg = std::fmax(max_deg, qangle_deg(q0[i], q1[i]));
        const float off_err = len(o1 - o0);
        const bool seam_ok = max_deg < 0.5f && off_err < 0.005f;
        std::printf("loop seam continuity (blend %.1ff): rot gap %.3f deg, off gap %.4fm: %s\n",
                    clip.loop_blend, max_deg, off_err, seam_ok ? "PASS" : "FAIL");
        if (!seam_ok)
            ++fails;
    }
    for (int c = 0; c < 3; ++c)
        fails += run(clip, c);
    fails += check_rage_roll(clip);
    fails += check_root_motion(clip);
    std::printf(fails ? "FAILED\n" : "ALL PASS\n");
    return fails ? 1 : 0;
}
