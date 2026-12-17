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
    // Sample ordering + within the measured blade envelope (frost_spirit.obj blade material:
    // y 0.1706..0.8925; edge x grows from +0.017 at the base to +0.0704 at the tip).
    for (int i = 0; i < vktrace::kSamples; ++i) {
        const float x = vktrace::kBladeSamples[i][0], y = vktrace::kBladeSamples[i][1], z = vktrace::kBladeSamples[i][2];
        CHECK(y >= 0.26f && y <= 0.8926f);
        CHECK(x >= 0.010f && x <= 0.0705f);
        CHECK(std::fabs(z) <= 0.008f);
        if (i > 0) {
            CHECK(y > vktrace::kBladeSamples[i - 1][1]); // base -> tip order
            CHECK(x > vktrace::kBladeSamples[i - 1][0]); // edge curves toward +X (sori)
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
        // with 4 arcs spaced <= 0.22 m in radius, the worst radial gap is ~0.11 m << R: zero misses
        CHECK(misses == 0);
    }
    // and the guard/ricasso (y < 0.20) is excluded: the first sample sits at y >= 0.26 (no hilt hits)
    CHECK(vktrace::kBladeSamples[0][1] >= 0.26f);
}

int main()
{
    test_parse_windows();
    test_window_active();
    test_clip_progress();
    test_blade_samples();
    test_no_tunnel();
    if (g_fail == 0)
        std::printf("test_trace: ALL PASS\n");
    else
        std::printf("test_trace: %d FAILED\n", g_fail);
    return g_fail == 0 ? 0 : 1;
}
