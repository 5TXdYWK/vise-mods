// Pure blade-trace helpers shared by vi-katana.asi and the offline tests (no game/VISE deps).
//
// The controller sends trace windows as clip-progress fractions "a:b;c:d" where the progress
// u = clip_time / pose_duration and pose_duration = (frames - 1) / fps (the .vian playback span:
// time 0 is frame 0, time pose_duration is the last frame). Sweep/blade geometry:
//
//   blade local frame (prop model space, metres): grip/origin at 0, blade along +Y, edge +X,
//   flats +-Z. The controller supplies per-weapon sample points in that same prop-local frame
//   on the `vi_katana:pose` play event (`trace_samples = "x,y,z;x,y,z;..."`, 1..kMaxSamples).
//   kBladeSamples below is the built-in katana fallback (used when an older controller omits
//   `trace_samples`) measured from assets/katana/frost_spirit.obj blade material rings
//   (y 0.1706..0.8925):
//     y=0.28 x=+0.0180 (interpolated just above the guard, which ends at y~0.256)
//     y=0.3364 x=+0.0193 | y=0.4385 x=+0.0244 | y=0.541 x=+0.0313 | y=0.640 x=+0.0406
//     y=0.739 x=+0.0515 | y=0.823 x=+0.0624 | y=0.8718 x=+0.0694 | tip y=0.8925 x=+0.0704
//   The 9 fallback samples span 0.28..0.89 m from the grip with radial gaps <= 0.103 m (was 4
//   samples, 0.22 m gaps); nothing samples the guard/ricasso below y=0.28.
//
//   Between two ticks the prop moves as a rigid body. The plugin also samples three prop
//   anchors (origin, +X, +Y) each tick, reconstructs the relative rotation/translation from the
//   previous tick's pose to the current one (ArcSweep) and sweeps each sample's previous->current
//   path as `steps` chords along that rotation (steps = angle / 16 deg, capped at 4) instead of
//   one straight chord. This keeps fast swings / low frame rates on the true arc: a 60 deg/tick
//   chord at r=0.89 m cuts ~12 cm inside the arc, while 4 sub-chords stay within ~8 mm.
#pragma once

#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <utility>
#include <vector>

namespace vktrace {

constexpr int kSamples = 9;
constexpr int kMaxSamples = 32;
constexpr float kBladeSamples[kSamples][3] = {
    {0.0180f, 0.2800f, 0.0004f}, // just above the guard
    {0.0193f, 0.3364f, 0.0008f},
    {0.0244f, 0.4385f, 0.0012f},
    {0.0313f, 0.5410f, 0.0014f},
    {0.0406f, 0.6400f, 0.0016f},
    {0.0515f, 0.7390f, 0.0018f},
    {0.0624f, 0.8230f, 0.0020f},
    {0.0694f, 0.8718f, 0.0020f},
    {0.0704f, 0.8925f, 0.0020f}, // tip
};
constexpr int kMaxEventsPerWindow = 12;

// Arc sweep subdivision: one chord per ~16 degrees, at most 4 chords per tick.
constexpr float kArcStepRad = 0.28f;
constexpr int kArcMaxSteps = 4;

struct alignas(16) Vec3w {
    float x = 0.0f, y = 0.0f, z = 0.0f, w = 0.0f;
};
static_assert(alignof(Vec3w) == 16u && sizeof(Vec3w) == 16u, "shape-test out vectors use vmovaps");

// "a:b;c:d" (fractions clamped to [0,1], b > a required). Returns false when nothing valid parsed.
inline bool parse_windows(const std::string& s, std::vector<std::pair<float, float>>& out)
{
    out.clear();
    size_t pos = 0;
    while (pos < s.size()) {
        const size_t semi = s.find(';', pos);
        const std::string part = s.substr(pos, semi == std::string::npos ? std::string::npos : semi - pos);
        const size_t colon = part.find(':');
        if (colon != std::string::npos) {
            float a = std::strtof(part.substr(0, colon).c_str(), nullptr);
            float b = std::strtof(part.substr(colon + 1).c_str(), nullptr);
            if (std::isfinite(a) && std::isfinite(b)) {
                a = std::fmax(0.0f, std::fmin(1.0f, a));
                b = std::fmax(0.0f, std::fmin(1.0f, b));
                if (b > a)
                    out.emplace_back(a, b);
            }
        }
        if (semi == std::string::npos)
            break;
        pos = semi + 1;
    }
    return !out.empty();
}

inline bool window_active(const std::vector<std::pair<float, float>>& win, float u)
{
    for (const auto& w : win)
        if (u >= w.first && u <= w.second)
            return true;
    return false;
}

// Clip-progress fraction u in [0,1] for the .vian playback span [0, (frames-1)/fps].
inline float clip_progress(float clip_t, uint32_t frames, float fps)
{
    const float dur = frames > 1 ? static_cast<float>(frames - 1) / (fps > 0.0f ? fps : 30.0f) : 0.0f;
    if (!(dur > 0.0f) || !std::isfinite(clip_t))
        return 0.0f;
    return std::fmax(0.0f, std::fmin(1.0f, clip_t / dur));
}

// ---- rigid-motion arc sweep between two ticks ----------------------------------------------------

struct V3f {
    float x = 0.0f, y = 0.0f, z = 0.0f;
};

inline V3f v3f(float x, float y, float z) { return V3f{x, y, z}; }
inline V3f vadd(V3f a, V3f b) { return V3f{a.x + b.x, a.y + b.y, a.z + b.z}; }
inline V3f vsub(V3f a, V3f b) { return V3f{a.x - b.x, a.y - b.y, a.z - b.z}; }
inline V3f vmul(V3f a, float s) { return V3f{a.x * s, a.y * s, a.z * s}; }
inline float vdot(V3f a, V3f b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline V3f vcross(V3f a, V3f b) { return V3f{a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
inline float vlen(V3f a) { return std::sqrt(vdot(a, a)); }
inline bool vnorm(V3f a, V3f& out)
{
    const float l = vlen(a);
    if (!(l > 1e-6f) || !std::isfinite(l))
        return false;
    out = vmul(a, 1.0f / l);
    return true;
}

// Clip names may contain forward-slash subfolders ("pack/attack_right"); no absolute paths,
// backslashes, "..", empty segments or characters outside [A-Za-z0-9_/-].
inline bool valid_clip_name(const std::string& n)
{
    if (n.empty() || n.size() > 160 || n.front() == '/' || n.back() == '/')
        return false;
    if (n.find("..") != std::string::npos || n.find("//") != std::string::npos)
        return false;
    for (const char c : n) {
        const bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-' ||
                        c == '/';
        if (!ok)
            return false;
    }
    return true;
}

// Parses prop-local blade sample points "x,y,z;x,y,z;..." (metres). Accepts 1..max_count
// finite points; rejects empty, malformed, non-finite or oversized strings.
inline bool parse_samples(const std::string& s, std::vector<V3f>& out, int max_count = kMaxSamples)
{
    out.clear();
    if (max_count <= 0 || s.empty() || s.size() > 4096)
        return false;
    const char* p = s.c_str();
    for (;;) {
        float v[3] = {0.0f, 0.0f, 0.0f};
        for (int k = 0; k < 3; ++k) {
            while (*p == ' ' || *p == '\t')
                ++p;
            char* end = nullptr;
            v[k] = std::strtof(p, &end);
            if (end == p || !std::isfinite(v[k])) {
                out.clear();
                return false;
            }
            p = end;
            while (*p == ' ' || *p == '\t')
                ++p;
            if (k < 2) {
                if (*p != ',') {
                    out.clear();
                    return false;
                }
                ++p;
            }
        }
        if (static_cast<int>(out.size()) >= max_count) {
            out.clear();
            return false;
        }
        out.push_back(V3f{v[0], v[1], v[2]});
        if (*p == ';') {
            ++p;
            while (*p == ' ' || *p == '\t')
                ++p;
            if (*p == '\0')
                break;
            continue;
        }
        if (*p == '\0')
            break;
        out.clear();
        return false;
    }
    if (out.empty()) {
        out.clear();
        return false;
    }
    return true;
}

// Built-in katana edge samples (used as the plugin fallback when a play event omits
// `trace_samples`, and by the katana profile).
inline void default_samples(std::vector<V3f>& out)
{
    out.clear();
    out.reserve(kSamples);
    for (int i = 0; i < kSamples; ++i)
        out.push_back(V3f{kBladeSamples[i][0], kBladeSamples[i][1], kBladeSamples[i][2]});
}

// Orthonormal prop frame built from three local anchors: origin, a point on local +X, a point on
// local +Y. All three are sampled in world space via GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS.
struct RigidFrame {
    V3f o, ex, ey, ez;
    bool valid = false;
};

inline RigidFrame frame_from_anchors(V3f o, V3f px, V3f py)
{
    RigidFrame f;
    f.o = o;
    if (!vnorm(vsub(px, o), f.ex))
        return f;
    const V3f y = vsub(py, o);
    if (!vnorm(vsub(y, vmul(f.ex, vdot(y, f.ex))), f.ey))
        return f;
    f.ez = vcross(f.ex, f.ey);
    f.valid = true;
    return f;
}

// Relative motion from the previous tick's frame to the current one, expressed as a rotation of
// `angle` radians about the unit world `axis` around the previous origin, plus an origin shift.
struct ArcSweep {
    V3f o0, o1;
    V3f axis;
    float angle = 0.0f;
    int steps = 1;
    bool valid = false;
};

inline int arc_steps(float angle)
{
    if (!(angle > 0.0f) || !std::isfinite(angle))
        return 1;
    int n = static_cast<int>(std::ceil(angle / kArcStepRad));
    if (n < 1)
        n = 1;
    if (n > kArcMaxSteps)
        n = kArcMaxSteps;
    return n;
}

inline ArcSweep arc_between(const RigidFrame& fp, const RigidFrame& fc)
{
    ArcSweep a;
    a.o0 = fp.o;
    a.o1 = fc.o;
    a.steps = 1;
    if (!fp.valid || !fc.valid)
        return a;
    // R = Fc.R * Fp.R^T maps previous-tick world directions to current-tick world directions.
    const V3f c[3] = {fc.ex, fc.ey, fc.ez};
    const V3f p[3] = {fp.ex, fp.ey, fp.ez};
    float M[3][3];
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            float s = 0.0f;
            for (int k = 0; k < 3; ++k) {
                const float ci = i == 0 ? c[k].x : (i == 1 ? c[k].y : c[k].z);
                const float pj = j == 0 ? p[k].x : (j == 1 ? p[k].y : p[k].z);
                s += ci * pj;
            }
            M[i][j] = s;
        }
    }
    const float tr = M[0][0] + M[1][1] + M[2][2];
    float qx, qy, qz, qw;
    if (tr > 0.0f) {
        const float s = std::sqrt(tr + 1.0f) * 2.0f;
        qw = 0.25f * s;
        qx = (M[2][1] - M[1][2]) / s;
        qy = (M[0][2] - M[2][0]) / s;
        qz = (M[1][0] - M[0][1]) / s;
    } else if (M[0][0] > M[1][1] && M[0][0] > M[2][2]) {
        const float s = std::sqrt(std::fmax(1e-12f, 1.0f + M[0][0] - M[1][1] - M[2][2])) * 2.0f;
        qw = (M[2][1] - M[1][2]) / s;
        qx = 0.25f * s;
        qy = (M[0][1] + M[1][0]) / s;
        qz = (M[0][2] + M[2][0]) / s;
    } else if (M[1][1] > M[2][2]) {
        const float s = std::sqrt(std::fmax(1e-12f, 1.0f + M[1][1] - M[0][0] - M[2][2])) * 2.0f;
        qw = (M[0][2] - M[2][0]) / s;
        qx = (M[0][1] + M[1][0]) / s;
        qy = 0.25f * s;
        qz = (M[1][2] + M[2][1]) / s;
    } else {
        const float s = std::sqrt(std::fmax(1e-12f, 1.0f + M[2][2] - M[0][0] - M[1][1])) * 2.0f;
        qw = (M[1][0] - M[0][1]) / s;
        qx = (M[0][2] + M[2][0]) / s;
        qy = (M[1][2] + M[2][1]) / s;
        qz = 0.25f * s;
    }
    if (qw < 0.0f) {
        qx = -qx;
        qy = -qy;
        qz = -qz;
        qw = -qw;
    }
    const float qn = std::sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
    if (!(qn > 1e-6f) || !std::isfinite(qn))
        return a;
    qx /= qn;
    qy /= qn;
    qz /= qn;
    qw /= qn;
    a.angle = 2.0f * std::acos(std::fmax(-1.0f, std::fmin(1.0f, qw)));
    const float sn = std::sqrt(std::fmax(0.0f, 1.0f - qw * qw));
    if (sn > 1e-5f)
        a.axis = V3f{qx / sn, qy / sn, qz / sn};
    else {
        a.axis = V3f{0.0f, 0.0f, 1.0f};
        if (a.angle < 1e-5f)
            a.angle = 0.0f;
    }
    a.steps = arc_steps(a.angle);
    a.valid = true;
    return a;
}

// Short scripted ragdoll stagger for a ped blade-trace hit (milliseconds); fast/power
// hits stagger longer. Returns min duration when max_ms is false, else max duration.
inline int stagger_ms(float speed, bool power, bool max_ms)
{
    float t = (speed - 4.0f) / 30.0f;
    if (!(t > 0.0f) || !std::isfinite(t))
        t = 0.0f;
    if (t > 1.0f)
        t = 1.0f;
    if (power)
        t = std::fmin(1.0f, t + 0.25f);
    return max_ms ? 450 + static_cast<int>(550.0f * t) : 250 + static_cast<int>(250.0f * t);
}

// Engine dismemberment chance for one blade-trace ped hit: slow taps never dismember,
// fast swings ramp to 0.85, and power/charge/sprint clips use a lower speed curve.
inline float dismember_chance(float speed, bool power)
{
    if (!(speed > 0.0f) || !std::isfinite(speed))
        return 0.0f;
    const float lo = power ? 6.0f : 12.0f;
    const float hi = power ? 22.0f : 34.0f;
    float t = (speed - lo) / (hi - lo);
    if (!(t > 0.0f))
        return 0.0f;
    if (t > 1.0f)
        t = 1.0f;
    return 0.85f * t;
}

// Position of a point rigidly attached to the prop at fraction s in [0,1] of the tick's motion.
// s=1 reproduces the current-tick world position; s=0 returns p.
inline V3f arc_point(const ArcSweep& a, V3f p, float s)
{
    if (s <= 0.0f)
        return p;
    const float shift_t = s;
    V3f rot = vsub(p, a.o0);
    if (a.valid && a.angle > 1e-6f) {
        const float half = a.angle * s * 0.5f;
        const float sw = std::sin(half), cw = std::cos(half);
        const V3f qv = vmul(a.axis, sw);
        const V3f t1 = vcross(qv, rot);
        const V3f t2 = vcross(qv, t1);
        rot = vadd(rot, vadd(vmul(t1, 2.0f * cw), vmul(t2, 2.0f)));
    }
    return vadd(vadd(a.o0, vmul(vsub(a.o1, a.o0), shift_t)), rot);
}

inline V3f arc_point_w(const ArcSweep& a, const Vec3w& p, float s)
{
    const V3f r = arc_point(a, V3f{p.x, p.y, p.z}, s);
    return r;
}

} // namespace vktrace
