// Offline unit tests for the blade-trace helpers (no game, no VISE).
// Build: cl /std:c++20 /EHsc /O2 /W4 /WX /I src tests\test_trace.cpp /Fe:build\test_trace.exe
#include "trace_core.hpp"

#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

static int g_fail = 0;
#define CHECK(cond)                                                                                                                   \
    do {                                                                                                                              \
        if (!(cond)) {                                                                                                                \
            std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond);                                                               \
            ++g_fail;                                                                                                                 \
        }                                                                                                                             \
    } while (0)

static float seg_point_dist(float ax, float ay, float bx, float by, float px, float py)
{
    const float dx = bx - ax, dy = by - ay;
    const float l2 = dx * dx + dy * dy;
    float t = l2 > 1e-12f ? ((px - ax) * dx + (py - ay) * dy) / l2 : 0.0f;
    t = std::fmax(0.0f, std::fmin(1.0f, t));
    const float qx = ax + t * dx - px, qy = ay + t * dy - py;
    return std::sqrt(qx * qx + qy * qy);
}

static void test_parse_windows()
{
    std::vector<std::pair<float, float>> w;
    CHECK(vktrace::parse_windows("0.3500:0.4500", w));
    CHECK(w.size() == 1 && std::fabs(w[0].first - 0.35f) < 1e-5f && std::fabs(w[0].second - 0.45f) < 1e-5f);

    CHECK(vktrace::parse_windows("0.2000:0.5333;0.7778:0.8667", w));
    CHECK(w.size() == 2);
    CHECK(std::fabs(w[1].first - 0.7778f) < 1e-4f && std::fabs(w[1].second - 0.8667f) < 1e-4f);

    // clamp to [0,1], drop inverted / empty / non numeric segments, keep the good ones
    CHECK(vktrace::parse_windows("-0.2:0.5;0.9:1.4;0.6:0.6;0.7:0.2;bad;0.5:nan", w));
    CHECK(w.size() == 2);
    CHECK(w[0].first == 0.0f && std::fabs(w[0].second - 0.5f) < 1e-6f);
    CHECK(std::fabs(w[1].first - 0.9f) < 1e-6f && w[1].second == 1.0f);

    CHECK(!vktrace::parse_windows("", w));
    CHECK(!vktrace::parse_windows("garbage", w));
    CHECK(!vktrace::parse_windows("0.5:0.4", w));
    CHECK(!vktrace::parse_windows("0.5", w));
    CHECK(w.empty());
}

static void test_window_active()
{
    std::vector<std::pair<float, float>> w{{0.2f, 0.3f}, {0.6f, 0.7f}};
    CHECK(vktrace::window_active(w, 0.2f));
    CHECK(vktrace::window_active(w, 0.25f));
    CHECK(vktrace::window_active(w, 0.3f));
    CHECK(!vktrace::window_active(w, 0.3001f));
    CHECK(!vktrace::window_active(w, 0.45f));
    CHECK(!vktrace::window_active(w, 0.1999f));
    CHECK(vktrace::window_active(w, 0.6f));
    CHECK(!vktrace::window_active(w, 0.71f));
    std::vector<std::pair<float, float>> empty;
    CHECK(!vktrace::window_active(empty, 0.5f));
}

static void test_clip_progress()
{
    // .vian playback span = (frames-1)/fps
    CHECK(std::fabs(vktrace::clip_progress(0.0f, 61, 30.0f) - 0.0f) < 1e-6f);
    CHECK(std::fabs(vktrace::clip_progress(1.0f, 61, 30.0f) - 0.5f) < 1e-6f);
    CHECK(std::fabs(vktrace::clip_progress(2.0f, 61, 30.0f) - 1.0f) < 1e-6f);
    CHECK(std::fabs(vktrace::clip_progress(3.0f, 61, 30.0f) - 1.0f) < 1e-6f); // clamps past the end
    CHECK(vktrace::clip_progress(-1.0f, 61, 30.0f) == 0.0f);
    CHECK(vktrace::clip_progress(std::nanf(""), 61, 30.0f) == 0.0f);
    CHECK(vktrace::clip_progress(1.0f, 1, 30.0f) == 0.0f); // degenerate
    CHECK(vktrace::clip_progress(1.0f, 61, 0.0f) > 0.0f);  // fps fallback 30
    // 46-frame KOS power4 (dur 1.5 s): window 0.2..0.5333 is clip time 0.30..0.80 s
    std::vector<std::pair<float, float>> w;
    vktrace::parse_windows("0.2000:0.5333", w);
    CHECK(!vktrace::window_active(w, vktrace::clip_progress(0.29f, 46, 30.0f)));
    CHECK(vktrace::window_active(w, vktrace::clip_progress(0.50f, 46, 30.0f)));
    CHECK(!vktrace::window_active(w, vktrace::clip_progress(0.81f, 46, 30.0f)));
}

static void test_blade_samples()
{
    // Sample ordering + on the real cutting edge of frost_spirit.obj's blade material:
    // y 0.1706..0.8925; the thin cutting edge is the -X side of the cross-section (the thick
    // +X side is the spine) and curves toward +X with the sori, from -0.0158 at the guard to
    // +0.0704 at the tip.
    CHECK(vktrace::kBladeSamples[0][0] < -0.010f); // first sample is on the -X edge, not the spine
    for (int i = 0; i < vktrace::kSamples; ++i) {
        const float x = vktrace::kBladeSamples[i][0], y = vktrace::kBladeSamples[i][1], z = vktrace::kBladeSamples[i][2];
        CHECK(y >= 0.26f && y <= 0.8926f);
        CHECK(x >= -0.0165f && x <= 0.0705f);
        CHECK(std::fabs(z) <= 0.008f);
        if (i > 0) {
            CHECK(y > vktrace::kBladeSamples[i - 1][1]); // base -> tip order
            CHECK(x > vktrace::kBladeSamples[i - 1][0]); // cutting edge curves toward +X (sori)
        }
    }
    CHECK(std::fabs(vktrace::kBladeSamples[vktrace::kSamples - 1][1] - 0.8925f) < 1e-6f); // tip
    static_assert(alignof(vktrace::Vec3w) == 16u && sizeof(vktrace::Vec3w) == 16u);
}

// The trace chords (previous -> current position of each sample) must sweep a continuous arc at
// every sample radius, so a standing target capsule (radius R) anywhere in the blade's reach is
// touched while the blade rotates past it, even at large per-tick angles (fast clip / low fps).
static void test_no_tunnel()
{
    constexpr float R = 0.28f; // slightly under a GTA ped capsule radius (~0.3 m)
    for (float deg_per_tick : {10.0f, 25.0f, 45.0f, 60.0f}) {
        const float dtheta = deg_per_tick * 3.14159265358979f / 180.0f;
        int misses = 0, cases = 0;
        for (float rt = 0.28f; rt <= 0.891f; rt += 0.02f) {
            for (float target_deg = 0.0f; target_deg < 360.0f; target_deg += 30.0f) {
                const float phi = target_deg * 3.14159265358979f / 180.0f;
                const float px = rt * std::sin(phi), py = rt * std::cos(phi);
                float best = 1e9f;
                const int ticks = static_cast<int>(360.0f / deg_per_tick) + 2; // full revolution
                for (int tick = 0; tick < ticks; ++tick) {
                    const float a0 = tick * dtheta, a1 = (tick + 1) * dtheta;
                    for (int s = 0; s < vktrace::kSamples; ++s) {
                        const float r = vktrace::kBladeSamples[s][1]; // sweep radius = blade y
                        const float ax = r * std::sin(a0), ay = r * std::cos(a0);
                        const float bx = r * std::sin(a1), by = r * std::cos(a1);
                        best = std::fmin(best, seg_point_dist(ax, ay, bx, by, px, py));
                    }
                }
                ++cases;
                if (best > R)
                    ++misses;
            }
        }
        std::printf("  sweep %4.0f deg/tick: %d cases, %d beyond target radius %.2f (closest-arc max gap)\n", deg_per_tick, cases,
                    misses, R);
        CHECK(cases > 0);
        // with 9 arcs spaced <= 0.103 m in radius, the worst radial gap is ~0.052 m << R: zero misses
        CHECK(misses == 0);
    }
    // and the guard/ricasso (y < 0.20) is excluded: the first sample sits at y >= 0.26 (no hilt hits)
    CHECK(vktrace::kBladeSamples[0][1] >= 0.26f);
}

// Rigid-motion interpolation between ticks: the arc sweep must reproduce the true rotated
// position at s=1, stay on the circle mid-tick (unlike the straight chord), and cap subdivision.
static void test_arc_sweep()
{
    using namespace vktrace;
    CHECK(arc_steps(0.0f) == 1);
    CHECK(arc_steps(0.05f) == 1);
    CHECK(arc_steps(0.45f) == 2);  // ~25.8 deg
    CHECK(arc_steps(1.047f) == 4); // 60 deg
    CHECK(arc_steps(3.0f) == 4);   // capped

    const float th = 60.0f * 3.14159265358979f / 180.0f;
    const float c60 = std::cos(th), s60 = std::sin(th);
    const float c30 = std::cos(th * 0.5f), s30 = std::sin(th * 0.5f);
    const V3f o0{1.0f, 2.0f, 3.0f};
    const V3f o1{1.2f, 1.9f, 3.05f};
    auto rot = [](float x, float y, float c, float s) { return V3f{c * x - s * y, s * x + c * y, 0.0f}; };
    const RigidFrame fp = frame_from_anchors(o0, vadd(o0, V3f{0.25f, 0.0f, 0.0f}), vadd(o0, V3f{0.0f, 0.25f, 0.0f}));
    const RigidFrame fc = frame_from_anchors(o1, vadd(o1, rot(0.25f, 0.0f, c60, s60)), vadd(o1, rot(0.0f, 0.25f, c60, s60)));
    CHECK(fp.valid && fc.valid);
    const ArcSweep a = arc_between(fp, fc);
    CHECK(a.valid);
    CHECK(a.steps == 4);
    CHECK(std::fabs(a.angle - th) < 1e-4f);

    const V3f local{0.07f, 0.89f, 0.0f}; // blade tip in prop space
    const V3f p0 = vadd(o0, local);
    const V3f p1 = vadd(o1, rot(local.x, local.y, c60, s60));
    const V3f e1 = arc_point(a, p0, 1.0f);
    CHECK(vlen(vsub(e1, p1)) < 1e-4f); // s=1 lands on the current tick's true position

    const V3f mid = arc_point(a, p0, 0.5f);
    const V3f true_mid = vadd(vmul(vadd(o0, o1), 0.5f), rot(local.x, local.y, c30, s30));
    CHECK(vlen(vsub(mid, true_mid)) < 2e-4f); // mid-tick stays on the arc
    // the old single chord would sit far inside the arc at 60 deg/tick
    const V3f chord_mid = vmul(vadd(p0, p1), 0.5f);
    CHECK(vlen(vsub(true_mid, chord_mid)) > 0.05f);
    CHECK(vlen(vsub(mid, chord_mid)) > 0.05f);

    // every sub-step endpoint is on the arc: 4 sub-chords shrink the sagitta from ~12 cm to ~8 mm
    V3f prev = p0;
    for (int k = 1; k <= a.steps; ++k) {
        const V3f q = arc_point(a, p0, static_cast<float>(k) / static_cast<float>(a.steps));
        const V3f q_mid = arc_point(a, p0, (static_cast<float>(k) - 0.5f) / static_cast<float>(a.steps));
        const V3f seg_mid = vmul(vadd(prev, q), 0.5f);
        CHECK(vlen(vsub(prev, q)) < vlen(vsub(p0, p1)) * 0.35f); // sub-chords are much shorter than the full chord
        CHECK(vlen(vsub(q_mid, seg_mid)) < 0.012f); // <= 15 deg sub-chords: <= ~8 mm sagitta at the tip
        if (k == a.steps)
            CHECK(vlen(vsub(q, p1)) < 1e-4f);
        prev = q;
    }

    // invalid frames fall back to one linear segment (still translates with the origin)
    RigidFrame bad{};
    const ArcSweep fb = arc_between(bad, fc);
    CHECK(!fb.valid && fb.steps == 1);
}

static void test_parse_samples()
{
    std::vector<vktrace::V3f> s;
    CHECK(vktrace::parse_samples("0.018,0.28,0.0004;0.0704,0.8925,0.002", s));
    CHECK(s.size() == 2);
    CHECK(std::fabs(s[0].x - 0.018f) < 1e-6f && std::fabs(s[0].y - 0.28f) < 1e-6f && std::fabs(s[0].z - 0.0004f) < 1e-7f);
    CHECK(std::fabs(s[1].x - 0.0704f) < 1e-6f && std::fabs(s[1].y - 0.8925f) < 1e-6f);

    // single sample + whitespace + trailing semicolon
    CHECK(vktrace::parse_samples(" 1, 2,3 ; ", s));
    CHECK(s.size() == 1 && s[0].x == 1.0f && s[0].y == 2.0f && s[0].z == 3.0f);

    // default built-in katana profile still yields 9 samples
    vktrace::default_samples(s);
    CHECK(s.size() == static_cast<size_t>(vktrace::kSamples));
    CHECK(s.size() == 9 && std::fabs(s[8].y - 0.8925f) < 1e-6f);

    // malformed / empty / non-finite / too many points are rejected
    CHECK(!vktrace::parse_samples("", s));
    CHECK(s.empty());
    CHECK(!vktrace::parse_samples("1,2", s));
    CHECK(!vktrace::parse_samples("1,2,3;4,5", s));
    CHECK(!vktrace::parse_samples("1,2,3,4,5,6", s));
    CHECK(!vktrace::parse_samples("1,2,nan", s));
    CHECK(!vktrace::parse_samples("1,2,inf", s));
    CHECK(!vktrace::parse_samples("1,2,3;garbage", s));
    std::string many;
    for (int i = 0; i <= vktrace::kMaxSamples; ++i) {
        if (i)
            many += ';';
        many += "0,0,1";
    }
    CHECK(!vktrace::parse_samples(many, s));
    CHECK(s.empty());
    // exactly the cap is accepted
    many.clear();
    for (int i = 0; i < vktrace::kMaxSamples; ++i) {
        if (i)
            many += ';';
        many += "0,0,1";
    }
    CHECK(vktrace::parse_samples(many, s));
    CHECK(s.size() == static_cast<size_t>(vktrace::kMaxSamples));

    // clip names: flat and safe pack subfolders are accepted; traversal/odd bytes are rejected
    CHECK(vktrace::valid_clip_name("katana_attack_right"));
    CHECK(vktrace::valid_clip_name("MyPack/attack-1"));
    CHECK(!vktrace::valid_clip_name(""));
    CHECK(!vktrace::valid_clip_name("/abs/clip"));
    CHECK(!vktrace::valid_clip_name("pack/"));
    CHECK(!vktrace::valid_clip_name("pack//clip"));
    CHECK(!vktrace::valid_clip_name("../escape"));
    CHECK(!vktrace::valid_clip_name("pack/../clip"));
    CHECK(!vktrace::valid_clip_name("pack\\clip"));
    CHECK(!vktrace::valid_clip_name("pack/clip.vian"));
    CHECK(!vktrace::valid_clip_name("pack/clip name"));
}

static void test_knockback()
{
    CHECK(std::fabs(vktrace::knockback_speed(2.0f, false) - 1.5f) < 1e-5f);
    CHECK(std::fabs(vktrace::knockback_speed(34.0f, false) - 6.0f) < 1e-5f);
    CHECK(vktrace::knockback_speed(20.0f, true) >= vktrace::knockback_speed(20.0f, false));
    CHECK(vktrace::knockback_speed(200.0f, true) <= 6.0f);
    CHECK(vktrace::knockback_up(34.0f, false) > 0.0f);
    CHECK(std::fabs(vktrace::knockback_speed(std::nanf(""), false) - 1.5f) < 1e-5f);
}

static void test_dismember_chance()
{
    CHECK(vktrace::dismember_chance(2.4f, false) == 0.0f);
    CHECK(vktrace::dismember_chance(8.0f, false) == 0.0f);
    CHECK(vktrace::dismember_chance(30.0f, false) > 0.5f);
    CHECK(vktrace::dismember_chance(30.0f, true) >= vktrace::dismember_chance(30.0f, false));
    CHECK(vktrace::dismember_chance(8.0f, true) > 0.0f);
    CHECK(vktrace::dismember_chance(200.0f, true) <= 0.85f);
    CHECK(vktrace::dismember_chance(-1.0f, true) == 0.0f);
    CHECK(vktrace::dismember_chance(std::nanf(""), false) == 0.0f);
    CHECK(vktrace::dismember_chance(INFINITY, false) == 0.0f);
}

int main()
{
    test_parse_windows();
    test_window_active();
    test_clip_progress();
    test_blade_samples();
    test_parse_samples();
    test_no_tunnel();
    test_arc_sweep();
    test_dismember_chance();
    test_knockback();
    if (g_fail == 0)
        std::printf("test_trace: ALL PASS\n");
    else
        std::printf("test_trace: %d FAILED\n", g_fail);
    return g_fail == 0 ? 0 : 1;
}
