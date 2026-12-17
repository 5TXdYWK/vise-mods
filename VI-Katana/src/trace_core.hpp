// Pure blade-trace helpers shared by vi-katana.asi and the offline tests (no game/VISE deps).
//
// The controller sends trace windows as clip-progress fractions "a:b;c:d" where the progress
// u = clip_time / pose_duration and pose_duration = (frames - 1) / fps (the .vian playback span:
// time 0 is frame 0, time pose_duration is the last frame). Sweep/blade geometry:
//
//   blade local frame (prop model space, metres): grip/origin at 0, blade along +Y, edge +X,
//   flats +-Z. Sample points sit on the cutting edge polyline measured from
//   assets/katana/frost_spirit.obj (materials frost_spirit_blade):
//     y=0.256 x_edge=+0.0173 | y=0.44 x_edge=+0.0244 | y=0.54 x_edge=+0.0313
//     y=0.64 x_edge=+0.0406 | y=0.738 x_edge=+0.0515 | tip y=0.8925 x=+0.0704
//   The guard ends at y~0.18 and the blade starts at y~0.17, so the first sample sits at y=0.28
//   (no hits with the guard / ricasso). Consecutive ticks are swept as straight rays from the
//   previous world position of each sample to its current world position: the union of those
//   chords over a swing is a continuous arc at each sample radius (0.28..0.89 m from the grip).
#pragma once

#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <utility>
#include <vector>

namespace vktrace {

constexpr int kSamples = 4;
constexpr float kBladeSamples[kSamples][3] = {
    {0.0180f, 0.2800f, 0.0000f}, // base of cutting edge, above the guard
    {0.0285f, 0.5000f, 0.0004f}, // lower-mid edge
    {0.0445f, 0.7000f, 0.0008f}, // upper-mid edge
    {0.0704f, 0.8925f, 0.0020f}, // tip
};
constexpr int kMaxEventsPerWindow = 12;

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

} // namespace vktrace
