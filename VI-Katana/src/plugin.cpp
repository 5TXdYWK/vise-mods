// vi-katana.asi - standalone Katana pose-override plugin for VISE (GTA VI 1.0.2.1)
//
// Independent VISE plugin. It owns its own eval_pose / fast_pose_job / cloth_job /
// crExpressions hooks and plays one-shot Katana attack clips (.vian) on a ped
// while the sword attack is active. It does not use or load VI Emotes.
//
// Its animation-frame override path and the .vian retargeter in pose_core.hpp are
// adapted from VI Emotes by skicarver522 (MIT): hooks write bone rotations into
// GTA VI's animation frame channels before FK and cloth run; the retargeter maps
// the clip's 66 RAGE-style bones onto the live ped skeleton.
//
// Script event API (vise.events):
//   emit("vi_katana:pose", { cmd = "play", clip = "katana_attack_right", or "pack/clip"
//                            ped = <32 hex handle>, blend = "0.08" (optional seconds),
//                            rate = "1.0" (optional), loop = "0"/"1",
//                            trace = "0.0:1.0" (optional window),
//                            prop = <32 hex handle>, swing = "1",
//                            trace_samples = "x,y,z;x,y,z;..." (optional prop-local edge points,
//                            1..32; omitted = built-in katana samples) })
//   emit("vi_katana:pose", { cmd = "stop", ped = <32 hex handle> })   (no ped: stop all)
//   emit("vi_katana:pose", { cmd = "rate", ped = <32 hex handle>, rate = "1.5" })
//   emit("vi_katana:pose", { cmd = "hello" })
// Status comes back on "vi_katana:pose_status": ready / prepared / lost / stopped.
// Clip files live in <runner>/scripts/vi_katana/poses/<clip>.vian (`clip` may contain safe
// subfolders such as "my_pack/attack_right"). Sounds are played by the controller via vise.audio.

#include <vise.hpp>

#include "pose_core.hpp"
#include "trace_core.hpp"
#include "focus_core.hpp"

#include <windows.h>

#include <algorithm>
#include <atomic>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {

using namespace vip;
using namespace vktrace;

// ---- game build 1.0.2.1 ------------------------------------------------------------------------
constexpr uint64_t kEvalPoseRva = 0x04DA5740u;
constexpr uint8_t kEvalPoseStart[] = {0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x56, 0x57, 0x55, 0x53};
constexpr uint64_t kFastPoseJobRva = 0x048AB040u;
constexpr uint8_t kFastPoseJobStart[] = {0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x56, 0x57, 0x55, 0x53};
constexpr uint64_t kClothJobRva = 0x048B0590u;
constexpr uint8_t kClothJobStart[] = {0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x56, 0x57, 0x55, 0x53};
constexpr uint64_t kExprJobRva = 0x0435EC20u;
constexpr uint8_t kExprJobStart[] = {0x41, 0x57, 0x41, 0x56, 0x41, 0x54, 0x56, 0x57, 0x53, 0x48, 0x83, 0xEC};
constexpr uint64_t kSkelCompIdxRva = 0x0AB7F600u;
// Ped weapon dismemberment chance lookup (single caller: 0x26D8971 inside the weapon-hit
// response). float (const void* context, const void* weaponKey, float incomingDamage).
constexpr uint64_t kDismemberChanceRva = 0x01ACEE60u;
constexpr uint8_t kDismemberChanceStart[] = {0x48, 0x83, 0xEC, 0x38, 0xC5, 0xF8, 0x29,
                                             0x74, 0x24, 0x20, 0xC5, 0xF8, 0x28, 0xF2};

// Verified GTA VI 1.0.2.1 native hashes (VISE profiles/natives.1.0.2.1.json), invoked through the
// VISE host on the script tick thread to advance the ped capsule by a clip's root-motion curve.
constexpr uint64_t kNatDoesEntityExist = 0xD1F0E9882BD42914ull;
constexpr uint64_t kNatIsEntityDead = 0x18AFB44582A4E077ull;
constexpr uint64_t kNatGetEntityCoords = 0x6C660BB25792A0F9ull;
constexpr uint64_t kNatGetEntityForward = 0xA44F6468DBED263Full;
constexpr uint64_t kNatSetEntityCoordsNoOffset = 0x53E25C7ADC65CCAEull;
constexpr uint64_t kNatIsPedInAnyVehicle = 0xE2DA35F466854298ull;
constexpr uint64_t kNatGetEntityHeightAboveGround = 0x5F709C16F2C4A451ull; // h,b->f32
// Blade trace (all hashes from VISE profiles/natives.1.0.2.1.json, disassembly-verified):
constexpr uint64_t kNatGetOffsetFromEntityInWorld = 0x4F1ED7B7E7660CD7ull; // h,v3->v3
constexpr uint64_t kNatStartSyncLosProbe = 0x5CE1AA79C886F927ull;           // v3,v3,i32,h,i32->i32
constexpr uint64_t kNatGetShapeTestResult = 0xAEF704E212175383ull;           // i32,ptr,ptr,ptr,ptr,b->u32
constexpr uint64_t kNatGetEntityType = 0x5B994B1F68096953ull;               // h->u32 (1 ped, 2 vehicle, 3 object)
constexpr uint64_t kNatSetEntityVelocity = 0x91692E90E3664484ull;         // h,v3-> (m/s knockback)
constexpr uint64_t kNatSetTimeScale = 0xAF7AB7A9697D509Full;              // f32-> global time scale
constexpr uint64_t kNatGetScriptTimeScale = 0xAC6FA54338A21472ull;        // ->f32 previous script scale
constexpr int kTraceMaxEventsPerWindow = vktrace::kMaxEventsPerWindow;
using TraceVec3 = vktrace::Vec3w;

// ---- blade trace: config + per-window runtime (script tick thread only) ----------------------------
struct TraceSlot {
    // config (armed by the controller on `play`)
    std::string clip;
    std::string swing;
    std::vector<std::pair<float, float>> win; // clip-progress fraction intervals
    uint8_t prop[16]{};
    bool has_prop = false;
    std::vector<vise::Vec3> samples; // prop-local edge sample points (1..kMaxSamples)
    bool gore = true;                // ped hits may dismember (controller `gore` pref)
    bool power = false;              // heavy/power/charge/sprint swing (controller `power`)
    // runtime (script tick thread only)
    bool in_window = false;
    bool prev_valid = false;
    std::vector<vise::Vec3> prev;     // previous tick's world sample positions (same size as samples)
    vise::Vec3 prev_anchor[3]{};      // previous tick's prop origin, +X anchor, +Y anchor (world)
    std::vector<std::string> hit_keys; // per-window dedupe keys (entity bytes or world cell)
    int events = 0;
    double last_wall = 0.0;
    int probes = 0;
    int hits = 0;
    int windows = 0;
};
struct GameFn {
    uint64_t rva;
    uint8_t start[10];
};
constexpr GameFn kHandleToEntity{0x0526E340u, {0x56, 0x48, 0x83, 0xEC, 0x20, 0xE8, 0x86, 0x8F, 0x1C, 0xFB}};
constexpr GameFn kPedSkeleton{0x04E258A0u, {0x56, 0x48, 0x83, 0xEC, 0x20, 0x48, 0x89, 0xCE, 0xE8, 0x43}};
constexpr GameFn kBoneIndex{0x04BEA240u, {0x56, 0x57, 0x48, 0x83, 0xEC, 0x28, 0x48, 0x85, 0xC9, 0x74}};
constexpr GameFn kParentOf{0x04DA5A50u, {0x4C, 0x8B, 0x41, 0x18, 0x8B, 0x81, 0xD0, 0x01, 0x00, 0x00}};
constexpr GameFn kEnqueuePose{0x048AA630u, {0x41, 0x56, 0x56, 0x57, 0x55, 0x53, 0x48, 0x83, 0xEC, 0x20}};

using EvalPoseFn = uintptr_t(void* state, float* frame, uint8_t* records, uintptr_t defaults);
using JobFn = uint8_t(void* job);
using HandleToEntityFn = void*(const void* handle16);
using PedSkeletonFn = void*(void* ped);
using BoneIndexFn = int(void* ped, uint32_t tag);
using ParentOfFn = int(void* state, int bone);
using DismemberChanceFn = float(const void* context, const void* weapon_key, float incoming);

// ---- temporary hit-reaction instrumentation (remove after live diagnosis) -----------------------
void plog(vise_log_level_t lvl, const char* fmt, ...);
constexpr uint64_t kDbgHitResponseRva = 0x01F9ED70u;
constexpr uint8_t kDbgHitResponseStart[] = {0x56, 0x57, 0x48, 0x81, 0xEC, 0x88, 0x00, 0x00, 0x00, 0x48, 0x89, 0xCF};
constexpr uint64_t kDbgWeaponEventRva = 0x02B831E0u;
constexpr uint8_t kDbgWeaponEventStart[] = {0x41, 0x57, 0x41, 0x56, 0x41, 0x54, 0x56, 0x57, 0x55, 0x53, 0x48, 0x81, 0xEC, 0x50, 0x02};
constexpr uint64_t kDbgHitCheckRva = 0x026D0830u;
constexpr uint8_t kDbgHitCheckStart[] = {0x41, 0x56, 0x56, 0x57, 0x55, 0x53, 0x48, 0x83, 0xEC, 0x20, 0x4D, 0x8B, 0x30, 0x48, 0x89, 0xD6};
constexpr uint64_t kDbgPedEventRva = 0x00DA3D50u;
constexpr uint8_t kDbgPedEventStart[] = {0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x56, 0x57, 0x55, 0x53, 0x48, 0x81, 0xEC, 0xD8};
constexpr uint64_t kDbgReaction620Rva = 0x01476620u;
constexpr uint8_t kDbgReaction620Start[] = {0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x56, 0x57, 0x55, 0x53};
constexpr uint64_t kDbgReaction7c0Rva = 0x043BF7C0u;
constexpr uint8_t kDbgReaction7c0Start[] = {0x41, 0x57, 0x41, 0x56, 0x56, 0x57, 0x53, 0x48, 0x83, 0xEC, 0x20, 0x48, 0x89, 0xD7};
using DbgHitResponseFn = void(void* hit, void* ped, void* source, uint64_t flags, uint32_t a5, uint64_t a6, uint64_t a7);
using DbgWeaponEventFn = void(void* ped, uint32_t a2, void* a3);
using DbgHitCheckFn = void(void* ped, void* dmg, void* hit24);
using DbgPedEventFn = int32_t(void* ped, void* ev);
using DbgReaction620Fn = void(void* ped, void* params);
using DbgReaction7c0Fn = void(uint32_t ped_index, void* params);
DbgHitResponseFn* g_dbg_hit_response_original = nullptr;
DbgWeaponEventFn* g_dbg_weapon_event_original = nullptr;
DbgHitCheckFn* g_dbg_hit_check_original = nullptr;
DbgPedEventFn* g_dbg_ped_event_original = nullptr;
DbgReaction620Fn* g_dbg_reaction620_original = nullptr;
DbgReaction7c0Fn* g_dbg_reaction7c0_original = nullptr;
std::atomic<uint64_t> g_dbg_until_ms{0};
std::atomic<uint32_t> g_dbg_hit_n{0}, g_dbg_check_n{0}, g_dbg_event_n{0}, g_dbg_r620_n{0}, g_dbg_r7c0_n{0}, g_dbg_weapon_n{0};

bool dbg_recent()
{
    return GetTickCount64() <= g_dbg_until_ms.load(std::memory_order_relaxed);
}
int dbg_ped_index(const void* ped)
{
    return ped ? *reinterpret_cast<const int*>(static_cast<const uint8_t*>(ped) + 0x9c) : -1;
}

void dbg_on_hit_response(void* hit, void* ped, void* source, uint64_t flags, uint32_t a5, uint64_t a6, uint64_t a7)
{
    g_dbg_until_ms.store(GetTickCount64() + 2500, std::memory_order_relaxed);
    if (g_dbg_hit_n.fetch_add(1, std::memory_order_relaxed) < 200) {
        const uint8_t* h = static_cast<const uint8_t*>(hit);
        const uint64_t h18 = h ? *reinterpret_cast<const uint64_t*>(h + 0x18) : 0;
        const uint64_t h38 = h ? *reinterpret_cast<const uint64_t*>(h + 0x38) : 0;
        const float h40 = h ? *reinterpret_cast<const float*>(h + 0x40) : 0.0f;
        const int h20 = h ? *reinterpret_cast<const int*>(h + 0x20) : 0;
        plog(VISE_LOG_INFO,
             "vi-katana dbg: hit1970 ped=%d flags=0x%llx h18=0x%llx h38=0x%llx h40=%.3f h_ped=%d a5=%u a6=0x%llx",
             dbg_ped_index(ped), static_cast<unsigned long long>(flags), static_cast<unsigned long long>(h18),
             static_cast<unsigned long long>(h38), h40, h20, a5, static_cast<unsigned long long>(a6));
    }
    if (g_dbg_hit_response_original)
        g_dbg_hit_response_original(hit, ped, source, flags, a5, a6, a7);
}

void dbg_on_weapon_event(void* ped, uint32_t a2, void* a3)
{
    if (g_dbg_weapon_n.fetch_add(1, std::memory_order_relaxed) < 200) {
        const uint8_t* p = static_cast<const uint8_t*>(a3);
        plog(VISE_LOG_INFO, "vi-katana dbg: weapevent ped=%d a2=%u a3b0=%02x a3b8=%08x", dbg_ped_index(ped), a2,
             p ? p[0] : 0, p ? *reinterpret_cast<const uint32_t*>(p + 0xb8) : 0);
    }
    if (g_dbg_weapon_event_original)
        g_dbg_weapon_event_original(ped, a2, a3);
}

void dbg_on_hit_check(void* ped, void* dmg, void* hit24)
{
    const uint8_t* h = static_cast<const uint8_t*>(hit24) - 24;
    const uint64_t h10 = *reinterpret_cast<const uint64_t*>(h + 0x10);
    const uint64_t h18 = *reinterpret_cast<const uint64_t*>(h + 0x18);
    const uint8_t* d = static_cast<const uint8_t*>(dmg);
    const uint8_t d8 = d[8], d9 = d[9], da = d[0xa], dc = d[0xc], dd = d[0xd];
    const float d14 = *reinterpret_cast<const float*>(d + 0x14);
    const float d1c = *reinterpret_cast<const float*>(d + 0x1c);
    const uint64_t d48 = *reinterpret_cast<const uint64_t*>(d + 0x48);
    if (g_dbg_hit_check_original)
        g_dbg_hit_check_original(ped, dmg, hit24);
    if (g_dbg_check_n.fetch_add(1, std::memory_order_relaxed) < 200) {
        plog(VISE_LOG_INFO,
             "vi-katana dbg: hitcheck ped=%d flags=0x%llx h18=0x%llx d8=%02x d9=%02x da=%02x dc=%02x dd=%02x d14=%.3f d1c=%.3f d48=0x%llx -> dd=%02x(bit20=%d)",
             dbg_ped_index(ped), static_cast<unsigned long long>(h10), static_cast<unsigned long long>(h18), d8, d9, da, dc,
             dd, d14, d1c, static_cast<unsigned long long>(d48), d[0xd], (d[0xd] & 0x20) ? 1 : 0);
    }
}

int32_t dbg_on_ped_event(void* ped, void* ev)
{
    const uint8_t* e = static_cast<const uint8_t*>(ev);
    const uint32_t type = e ? *reinterpret_cast<const uint32_t*>(e + 0x10) : 0;
    const bool interesting = type == 662 || type == 39 || type == 160 || type == 165 || type == 259 || type == 260 ||
                             type == 621 || type == 641 || type == 642 || type == 258 || type == 235;
    const bool log = e && interesting && (dbg_recent() || type == 662);
    if (log && g_dbg_event_n.fetch_add(1, std::memory_order_relaxed) < 200) {
        plog(VISE_LOG_INFO, "vi-katana dbg: pedevent ped=%d type=%u recent=%d e_c0=%08x e_d0=%08x", dbg_ped_index(ped),
             type, dbg_recent() ? 1 : 0, *reinterpret_cast<const uint32_t*>(e + 0xc0),
             *reinterpret_cast<const uint32_t*>(e + 0xd0));
    }
    return g_dbg_ped_event_original ? g_dbg_ped_event_original(ped, ev) : 0;
}

void dbg_on_reaction620(void* ped, void* params)
{
    if (dbg_recent() && g_dbg_r620_n.fetch_add(1, std::memory_order_relaxed) < 200) {
        const uint8_t* p = static_cast<const uint8_t*>(params);
        plog(VISE_LOG_INFO, "vi-katana dbg: r620 ped=%d p0=%u a1=%.3f a2=%.3f zone=%u class=%u b1d=%u b1f=%u p20=%u",
             dbg_ped_index(ped), *reinterpret_cast<const uint32_t*>(p), *reinterpret_cast<const float*>(p + 4),
             *reinterpret_cast<const float*>(p + 8), *reinterpret_cast<const uint32_t*>(p + 0xc),
             *reinterpret_cast<const uint32_t*>(p + 0x18), p[0x1d], p[0x1f], *reinterpret_cast<const uint32_t*>(p + 0x20));
    }
    if (g_dbg_reaction620_original)
        g_dbg_reaction620_original(ped, params);
}

void dbg_on_reaction7c0(uint32_t ped_index, void* params)
{
    if (dbg_recent() && g_dbg_r7c0_n.fetch_add(1, std::memory_order_relaxed) < 200) {
        const uint8_t* p = static_cast<const uint8_t*>(params);
        plog(VISE_LOG_INFO, "vi-katana dbg: r7c0 ped=%u b0=%u b1=%u f4=%.3f f8=%.3f", ped_index, p[0], p[1],
             *reinterpret_cast<const float*>(p + 4), *reinterpret_cast<const float*>(p + 8));
    }
    if (g_dbg_reaction7c0_original)
        g_dbg_reaction7c0_original(ped_index, params);
}

enum PassKind : int { kPassPose = 0, kPassCloth = 1, kPassExpr = 2, kPassFastPose = 3 };

constexpr float kBlendIn = 0.30f;
constexpr float kBlendSwitch = 0.30f;
constexpr float kBlendOut = 0.35f;
constexpr int kMaxBones = 4096;
constexpr int kSlots = 8;
constexpr double kFreeAfter = 5.0;

// ---- shared between the script tick (writer) and the pose threads (readers) ---------------------
// ---- shared between the script tick (writer) and the pose threads (readers) ---------------------

struct Active {
    std::shared_ptr<const Clip> clip_ref; // keeps the clip alive; pose threads use `clip`
    const Clip* clip = nullptr;
    std::string clip_name;
    std::vector<int> entry_bone;
    int skel_root_bone = -1;
    int rb_arm[2]{-1, -1};            // RB_L_ArmRoll, RB_R_ArmRoll (for LOD NPCs without crExpressions)
    int rb_fore[2]{-1, -1};           // RB_L_ForeArmRoll, RB_R_ForeArmRoll (for LOD NPCs without crExpressions)
    // Unwritten shoulder/arm helper bones (subtrees under clavicles, upperarms, forearms, hands)
    std::vector<int> arm_helpers;
    std::vector<Q> bind_scale;        // per bone: default scale float4 from def+0x20 (verified 0x04DA5AC9)
    const uint8_t* hlp_cached_records = nullptr;
    int hlp_cached_rec_n = 0;
    std::vector<int> hlp_rot_idx;
    std::vector<int> hlp_pos_idx;
    std::vector<int> hlp_scl_idx;
    std::atomic<float> mt_hlp_deg{0.0f};
    std::atomic<float> mt_hlp_mm{0.0f};
    std::atomic<float> mt_hlp_scl{0.0f};
    // Loop-1 vs Loop-N full 817-bone diff + loop-wrap & post-blend cloth/expression solver reset
    bool blend_reset_done = false;
    int last_loop_idx = 0;
    bool snap_taken = false;
    double snap_phase = -1.0;
    int snap_loop_idx = 0;
    std::vector<Q> snap_rot;
    std::vector<V3> snap_pos;
    std::vector<uint8_t> snap_has_r;
    std::vector<uint8_t> snap_has_p;
    std::atomic<bool> diff_ready{false};
    std::string diff_report;
    void* ped = nullptr;
    void* state = nullptr;
    uint8_t handle[16]{};
    double t_start = 0;               // clip playback clock origin (synced/phase-matched)
    double t_created = 0;             // wall-clock creation time (drives blend-in and timeout)
    float blend_in = kBlendIn;
    std::atomic<float> rate{1.0f};    // playback speed multiplier (walking stride sync)
    bool rate_driven = false;
    double anim_t = 0.0;
    double last_eval_now = 0.0;
    std::atomic<double> t_stop{0};    // 0 while playing (anim clock)
    std::atomic<double> t_stop_wall{0}; // wall-clock stop time for guaranteed retirement
    std::atomic<bool> finished{false};
    std::atomic<int> in_use{0};       // pose threads inside apply()
    double retired_at = 0;
    std::atomic<double> anim_t_pub{0.0}; // pose clock published by apply() for tick-side root motion
    // Root motion state (script tick thread only): cumulative curve travel already written to coords.
    bool motion_started = false;
    float motion_fx = 0.0f, motion_fy = 1.0f; // ped world forward captured at clip start
    float motion_rx = 1.0f, motion_ry = 0.0f; // ped world right captured at clip start
    float motion_applied_x = 0.0f, motion_applied_y = 0.0f; // scaled curve-space travel applied so far
    bool motion_ground_ref = false;   // baseline z / ground clearance captured when root motion starts
    float motion_base_z = 0.0f;       // never let scripted root motion push the ped below this z
    bool motion_has_height = false;   // baseline height-above-ground sample available
    float motion_base_h = 0.0f;

    std::mutex mtx;                   // pose threads: prepare / evaluate one at a time
    std::atomic<int> prep{0};         // 0 not yet, 1 ready, -1 failed
    Skeleton skel;
    Retarget rt;
    std::vector<Q> live_lrot;         // cached standing idle rotations for seamless clip switches
    std::vector<V3> live_lpos;        // cached standing idle positions for seamless clip switches
    std::vector<int> chosen_pos;      // cached body offset bone indices
    bool live_legs_complete = false;
    std::vector<Q> rot;
    std::vector<V3> pos;
    std::vector<int> rot_index;       // per written bone: frame float index, -1 = cannot write
    std::vector<int> shared_check;
    std::vector<int> masked;
    std::vector<uint8_t> writable;    // per written bone: 1 if actually writable into frame
    std::vector<Q> fallback_lrot;     // per written bone: actual local rot when writable == 0
    std::vector<uint8_t> posed_mask;  // per bone: 1 if slot_table[b] != -1

    // filled by the pose thread, logged by the tick
    std::atomic<int> calls{0};
    std::atomic<int> cloth_calls{0};
    std::atomic<int> expr_calls{0};
    std::atomic<int> job_skips{0};
    std::atomic<int> written{0};
    std::atomic<int> pos_written{0};
    std::atomic<int> no_track{0};
    std::atomic<int> shared{0};
    std::atomic<bool> reported{false};
    std::string note;
};

struct Slot {
    std::atomic<Active*> cur{nullptr};
    std::atomic<Active*> prev{nullptr}; // the clip it is blending away from
    std::mutex frame_mtx;               // serializes per-ped frame writes across worker threads
    const float* last_frame = nullptr;  // per-frame dedup: avoids compounding slerps across cloth/expr/pose passes
    double last_write_time = 0.0;
    int last_ch_idx = -1;
    uint32_t last_ch_bits[4]{};
    // Cloth/expression solver reset wave (sets [solver+0x207] |= 0x10 on each distinct solver once per wave)
    std::atomic<uint32_t> reset_gen{0};
    uint32_t reset_done_gen = 0;
    void* reset_done_solvers[8]{};
    int reset_done_cnt = 0;
};

struct Plugin {
    vise::Host host{nullptr};
    uint64_t base = 0;
    std::size_t image_size = 0;
    vise_handle_t hook{}, fast_pose_hook{}, cloth_hook{}, expr_hook{}, dismember_hook{}, tick{}, sub{};
    EvalPoseFn* original = nullptr;
    JobFn* fast_pose_original = nullptr;
    JobFn* cloth_original = nullptr;
    JobFn* expr_original = nullptr;
    DismemberChanceFn* dismember_original = nullptr;
    std::atomic<uint32_t> dismember_armed{0};
    std::atomic<uint32_t> dismember_rolls{0};
    std::atomic<float> dismember_chance{0.0f};
    std::atomic<uint64_t> dismember_until_ms{0};
    bool dismember_miss_warned = false;
    HandleToEntityFn* handle_to_entity = nullptr;
    PedSkeletonFn* ped_skeleton = nullptr;
    BoneIndexFn* bone_index = nullptr;
    ParentOfFn* parent_of = nullptr;
    Slot slots[kSlots];
    TraceSlot trace[kSlots];
    std::atomic<int> slot_hi{0};
    std::vector<Active*> retired;
    std::map<std::string, std::shared_ptr<const Clip>> clips;
    std::wstring poses_dir;
    std::atomic<int> cloth_d2_4{0};
    std::atomic<int> cloth_sig_miss{0};
    std::atomic<int> cloth_resets{0};
    std::atomic<int> npc_cloth_hits{0};
    bool motion_warned = false; // native invoke failure logged once (root motion)
    bool trace_warned = false;  // native invoke failure logged once (blade trace)
    std::atomic<int> slowmo_want{0};
    std::atomic<float> slowmo_scale{0.05f};
    std::atomic<uint64_t> slowmo_until_ms{0};
    bool slowmo_applied = false;
    uint64_t slowmo_next_apply_ms = 0;
    float slowmo_prev_scale = 1.0f;
    bool slowmo_warned = false;
    vikatana::slowmo::FocusEngine slowmo;
};
Plugin g;

// ---- pose engine (adapted from VI Emotes, MIT) ---------------------------------------------------


// ---- clock and game memory helpers ---------------------------------------------------------------

double now_s()
{
    static LARGE_INTEGER freq = [] {
        LARGE_INTEGER f;
        QueryPerformanceFrequency(&f);
        return f;
    }();
    LARGE_INTEGER c;
    QueryPerformanceCounter(&c);
    return static_cast<double>(c.QuadPart) / static_cast<double>(freq.QuadPart);
}

double anim_now_s() { return now_s(); }
inline void poll_engine_pause() {}

void plog(vise_log_level_t lvl, const char* fmt, ...)
{
    char line[512];
    va_list ap;
    va_start(ap, fmt);
    std::vsnprintf(line, sizeof(line), fmt, ap);
    va_end(ap);
    g.host.log(lvl, line);
}

// ---- guarded game memory access (no C++ objects in these functions: SEH) -------------------------

bool is_valid_ptr(const void* p)
{
    const uintptr_t a = reinterpret_cast<uintptr_t>(p);
    return a >= 0x10000u && a < 0x00007FFFFFFFFFFFull;
}

bool is_valid_frame_ptr(const void* p)
{
    const uintptr_t a = reinterpret_cast<uintptr_t>(p);
    return a >= 0x10000u && a < 0x00007FFFFFFFFFFFull && (a & 0xFu) == 0;
}

// Exact hash used by game function 0x144E2AC50 (inside 0x144E2ABB0) to verify that a cached
// rec_holder at owner+0x88 matches (frame_desc->0x28, skel_state->0x1B8).
uint64_t rec_holder_sig(uint64_t frame_desc_sig, uint64_t skel_data_sig)
{
    constexpr uint64_t kMul = 0x9DDFEA08EB382D69ull;
    uint64_t a = (frame_desc_sig + 0x651E95C4D06FBFB1ull) ^ skel_data_sig;
    a *= kMul;
    const uint64_t b = skel_data_sig ^ a;
    a = ((a >> 47) ^ b) * kMul;
    return ((a >> 47) ^ a) * kMul;
}

void* seh_handle_to_entity(HandleToEntityFn* fn, const uint8_t handle[16])
{
    __try {
        return fn ? fn(handle) : nullptr;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return nullptr;
    }
}

void* seh_ped_skeleton(PedSkeletonFn* fn, void* ped)
{
    __try {
        return (fn && is_valid_ptr(ped)) ? fn(ped) : nullptr;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return nullptr;
    }
}

int seh_bone_index(BoneIndexFn* fn, void* ped, uint32_t tag)
{
    __try {
        return (fn && is_valid_ptr(ped)) ? fn(ped, tag) : -1;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
}


// ---- pose/frame engine (copied from VI Emotes, MIT) -----------------------------------------------

bool seh_fast_pose_extract(const void* job, void** out_state, float** out_frame, uint8_t** out_records, int* out_fast_n)
{
    __try {
        const auto* j = static_cast<const uint8_t*>(job);
        if (!is_valid_ptr(j))
            return false;
        float* frame = *reinterpret_cast<float* const*>(j + 0x28);
        void* state = *reinterpret_cast<void* const*>(j + 0x30);
        uint8_t* records = *reinterpret_cast<uint8_t* const*>(j + 0x38);
        if (!is_valid_frame_ptr(frame) || !is_valid_ptr(state) || !is_valid_ptr(records))
            return false;
        const int fast_n = *reinterpret_cast<const int32_t*>(static_cast<const uint8_t*>(state) + 0x1D4);
        if (fast_n <= 0 || fast_n > kMaxBones)
            return false;
        *out_state = state;
        *out_frame = frame;
        *out_records = records;
        *out_fast_n = fast_n;
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

int seh_bone_count(const uint8_t* state)
{
    __try {
        if (!is_valid_ptr(state))
            return -1;
        const uint32_t groups = *reinterpret_cast<const uint32_t*>(state + 0x14);
        if (groups == 0 || groups > 64)
            return -1;
        int n = 0;
        for (uint32_t gi = 0; gi < groups; ++gi) {
            const uint8_t* grp = *reinterpret_cast<uint8_t* const*>(state + 0x18 + 8 * gi);
            if (!is_valid_ptr(grp))
                return -1;
            n += *reinterpret_cast<const uint16_t*>(grp + 0x6C);
        }
        return n;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -2;
    }
}

// Reads eval_pose's slot table (*state + posed*0x60 + 0x30) so we never touch unposed LOD bones.
bool seh_bone_posed_mask(const uint8_t* state, int n, uint8_t* out_mask)
{
    __try {
        if (!is_valid_ptr(state) || n <= 0)
            return false;
        const uint8_t* base = *reinterpret_cast<uint8_t* const*>(state);
        if (!is_valid_ptr(base))
            return false;
        const uint32_t posed = *reinterpret_cast<const uint32_t*>(state + 0x1D8);
        if (posed == 0 || posed > static_cast<uint32_t>(kMaxBones))
            return false;
        const auto* slots = reinterpret_cast<const int16_t*>(base + static_cast<size_t>(posed) * 0x60u + 0x30u);
        for (int b = 0; b < n; ++b)
            out_mask[b] = (slots[b] != -1) ? 1u : 0u;
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

// bind pose: per bone, rotation (float4) at +0x00 and position at +0x10 of a 0x50-byte record
bool seh_read_bind(const uint8_t* state, int n, float* rot4, float* pos3, float* scl4, int* parent, ParentOfFn* parent_of)
{
    __try {
        const uint32_t groups = *reinterpret_cast<const uint32_t*>(state + 0x14);
        int b = 0;
        for (uint32_t gi = 0; gi < groups; ++gi) {
            const uint8_t* grp = *reinterpret_cast<uint8_t* const*>(state + 0x18 + 8 * gi);
            if (!is_valid_ptr(grp))
                return false;
            const int cnt = *reinterpret_cast<const uint16_t*>(grp + 0x6C);
            const uint8_t* def = *reinterpret_cast<uint8_t* const*>(grp + 0x28);
            if (cnt > 0 && !is_valid_ptr(def))
                return false;
            for (int i = 0; i < cnt && b < n; ++i, ++b) {
                const float* r = reinterpret_cast<const float*>(def + 0x50 * i);
                std::memcpy(rot4 + 4 * b, r, 16);
                std::memcpy(pos3 + 3 * b, r + 4, 12);
                if (scl4)
                    std::memcpy(scl4 + 4 * b, r + 8, 16);
            }
        }
        for (int i = 0; i < n; ++i)
            parent[i] = parent_of(const_cast<uint8_t*>(state), i);
        return b == n;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

// u16 rotation / position channel indices of the bones; returns false on a fault
bool seh_read_records(const uint8_t* records, int n, const int* bones, int count, int which, int* out)
{
    __try {
        for (int i = 0; i < count; ++i) {
            const int b = bones[i];
            out[i] = (b >= 0 && b < n) ? *reinterpret_cast<const uint16_t*>(records + 12 * b + which) : 0xFFFF;
        }
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

// how many bones of the skeleton read each of `idx` (channel offset `which`: 0 = pos, 2 = rot)
bool seh_count_channel_readers(const uint8_t* records, int n, int which, const int* idx, int count, int* readers)
{
    __try {
        for (int i = 0; i < count; ++i)
            readers[i] = 0;
        for (int b = 0; b < n; ++b) {
            const int r = *reinterpret_cast<const uint16_t*>(records + 12 * b + which) & 0x7FFF;
            for (int i = 0; i < count; ++i)
                if (idx[i] == r)
                    ++readers[i];
        }
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

bool seh_read_channel(const float* frame, int idx, size_t frame_bytes, const float* bind, float* out, int n)
{
    __try {
        if (!is_valid_frame_ptr(frame) || idx < 0 || (idx & 3) != 0 || idx >= 0x7FFC)
            return false;
        if (frame_bytes > 0 && (static_cast<size_t>(idx) + 4u) * 4u > frame_bytes)
            return false;
        const float* ch = frame + idx;
        uint32_t bits[4];
        std::memcpy(bits, ch, 16);
        const bool use_default = (bits[0] & bits[1] & bits[2] & bits[3]) == 0xFFFFFFFFu;
        const float* src = use_default ? bind : ch;
        for (int k = 0; k < n; ++k)
            out[k] = src[k];
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

bool seh_job_extract(const void* job, uint64_t base, PassKind pass, void** out_state, float** out_frame,
                     uint8_t** out_records, int* out_rec_count, size_t* out_frame_bytes,
                     bool* out_d2_4, bool* out_sig_miss, void** out_solver = nullptr)
{
    __try {
        if (out_d2_4)
            *out_d2_4 = false;
        if (out_sig_miss)
            *out_sig_miss = false;
        if (out_solver)
            *out_solver = nullptr;
        const auto* j = static_cast<const uint8_t*>(job);
        if (!is_valid_ptr(j))
            return false;
        if (pass == kPassCloth && out_solver) {
            void* sv = *reinterpret_cast<void* const*>(j + 0x40);
            if (is_valid_ptr(sv))
                *out_solver = sv;
        }
        float* frame = *reinterpret_cast<float* const*>(j + 0x28);
        if (!is_valid_frame_ptr(frame))
            return false;
        const size_t owner_off = (pass == kPassCloth) ? 0x38u : 0x30u;
        const uint8_t* owner = *reinterpret_cast<const uint8_t* const*>(j + owner_off);
        if (!is_valid_ptr(owner))
            return false;
        const uint8_t* frame_desc = nullptr;
        size_t frame_bytes = 0;
        if (pass == kPassCloth) {
            if (out_d2_4 && owner[0xD2] == 4u)
                *out_d2_4 = true;
            frame_desc = *reinterpret_cast<const uint8_t* const*>(j + 0x30);
            if (!is_valid_ptr(frame_desc))
                return false;
            frame_bytes = *reinterpret_cast<const uint32_t*>(frame_desc + 0x34);
        } else {
            frame_desc = owner + 8;
            frame_bytes = *reinterpret_cast<const uint16_t*>(frame_desc + 0x34);
        }
        if (frame_bytes < 16u || frame_bytes > 0x100000u)
            return false;
        const uint8_t* comp_container = *reinterpret_cast<const uint8_t* const*>(owner + 0x98);
        if (!is_valid_ptr(comp_container))
            return false;
        const uint8_t skel_comp_id = *reinterpret_cast<const uint8_t*>(base + kSkelCompIdxRva);
        const uint8_t slot_idx = comp_container[0xC0 + skel_comp_id];
        if (slot_idx == 0xFFu)
            return false;
        const uint8_t* skel_comp =
            *reinterpret_cast<const uint8_t* const*>(comp_container + 0x10 + static_cast<size_t>(slot_idx) * 8);
        if (!is_valid_ptr(skel_comp))
            return false;
        void* state = *reinterpret_cast<void* const*>(skel_comp + 0x60);
        if (!is_valid_ptr(state))
            return false;
        *out_state = state;
        const uint8_t* rec_holder = *reinterpret_cast<const uint8_t* const*>(owner + 0x88);
        if (!is_valid_ptr(rec_holder))
            return false;
        // Verify cached rec_holder matches THIS exact frame_desc and skeleton state (as in 0x144E2ABB0).
        // If stale (e.g. LOD/frame_desc changed before the job updated owner+0x88), skip safely.
        const uint64_t f_sig = *reinterpret_cast<const uint64_t*>(frame_desc + 0x28);
        const uint64_t s_sig = *reinterpret_cast<const uint64_t*>(static_cast<const uint8_t*>(state) + 0x1B8);
        const uint64_t expected = rec_holder_sig(f_sig, s_sig);
        if (*reinterpret_cast<const uint64_t*>(rec_holder) != expected) {
            if (out_sig_miss)
                *out_sig_miss = true;
            return false;
        }
        const uint32_t rec_bytes = *reinterpret_cast<const uint32_t*>(rec_holder + 0x18);
        const int rec_count = static_cast<int>(rec_bytes / 12u);
        if (rec_count <= 0 || rec_count > kMaxBones)
            return false;
        *out_frame = frame;
        *out_records = const_cast<uint8_t*>(rec_holder + 0x20);
        *out_rec_count = rec_count;
        *out_frame_bytes = frame_bytes;
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

bool seh_solver_reset_begin(void* solver, bool* out_had_bit)
{
    __try {
        if (out_had_bit)
            *out_had_bit = false;
        auto* s = static_cast<uint8_t*>(solver);
        if (!is_valid_ptr(s))
            return false;
        // Verified at 0x048B0631 / 0x0429CDBA / 0x042A59DF / 0x02B9FBC0:
        // [s+0x60] is the expression/cloth stream; [s+0x207] bit 0x10 triggers GTA VI's built-in
        // reset of all cloth/jiggle/spring solvers (0x90/0xC0/0xD0/0x128) to the current pose.
        if (!is_valid_ptr(*reinterpret_cast<void* const*>(s + 0x60)))
            return false;
        const uint8_t cur = s[0x207];
        if (out_had_bit)
            *out_had_bit = (cur & 0x10u) != 0;
        s[0x207] = static_cast<uint8_t>(cur | 0x10u);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

void seh_solver_reset_end(void* solver, bool had_bit)
{
    if (had_bit)
        return;
    __try {
        auto* s = static_cast<uint8_t*>(solver);
        if (is_valid_ptr(s))
            s[0x207] = static_cast<uint8_t>(s[0x207] & ~0x10u);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
    }
}

bool seh_read_raw16(const float* frame, int idx, size_t frame_bytes, uint32_t out[4])
{
    __try {
        if (!is_valid_frame_ptr(frame) || idx < 0 || (idx & 3) != 0 || idx >= 0x7FFC)
            return false;
        if (frame_bytes > 0 && (static_cast<size_t>(idx) + 4u) * 4u > frame_bytes)
            return false;
        std::memcpy(out, frame + idx, 16);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

bool seh_blend_channel(float* frame, int idx, size_t frame_bytes, const float* bind, const float* ours, float w, int n,
                       uint32_t* out_written_bits = nullptr)
{
    __try {
        if (!is_valid_frame_ptr(frame) || idx < 0 || (idx & 3) != 0 || idx >= 0x7FFC)
            return false;
        if (frame_bytes > 0 && (static_cast<size_t>(idx) + 4u) * 4u > frame_bytes)
            return false;
        float* ch = frame + idx;
        uint32_t bits[4];
        std::memcpy(bits, ch, 16);
        const bool use_default = (bits[0] & bits[1] & bits[2] & bits[3]) == 0xFFFFFFFFu;
        float orig[4];
        std::memcpy(orig, use_default ? bind : ch, 16);
        if (n == 4) {
            const Q bq{bind[0], bind[1], bind[2], bind[3]};
            Q target{ours[0], ours[1], ours[2], ours[3]};
            if (qdot(target, bq) < 0.0f)
                target = {-target.x, -target.y, -target.z, -target.w};
            Q q;
            if (w >= 0.999f) {
                q = target;
            } else {
                q = slerp(Q{orig[0], orig[1], orig[2], orig[3]}, target, w);
                if (qdot(q, bq) < 0.0f)
                    q = {-q.x, -q.y, -q.z, -q.w};
            }
            ch[0] = q.x;
            ch[1] = q.y;
            ch[2] = q.z;
            ch[3] = q.w;
        } else {
            for (int k = 0; k < 3; ++k)
                ch[k] = orig[k] + (ours[k] - orig[k]) * w;
            if (use_default)
                ch[3] = bind[3];
        }
        if (out_written_bits)
            std::memcpy(out_written_bits, ch, 16);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

// ---- pose thread ---------------------------------------------------------------------------------

bool prepare(Active& a, const float* frame, const uint8_t* records, int fast_n)
{
    const auto* st = static_cast<const uint8_t*>(a.state);
    const int n = seh_bone_count(st);
    if (n <= 0 || n > kMaxBones) {
        a.note = "could not read the skeleton (bone count " + std::to_string(n) + ")";
        return false;
    }
    std::vector<float> rot(4 * n), pos(3 * n), scl(4 * n);
    std::vector<int> parent(n);
    if (!seh_read_bind(st, n, rot.data(), pos.data(), scl.data(), parent.data(), g.parent_of)) {
        a.note = "could not read the bind pose";
        return false;
    }
    a.skel.parent = parent;
    a.skel.bind_rot.resize(n);
    a.skel.bind_pos.resize(n);
    a.bind_scale.resize(n);
    for (int b = 0; b < n; ++b) {
        a.skel.bind_rot[b] = {rot[4 * b], rot[4 * b + 1], rot[4 * b + 2], rot[4 * b + 3]};
        a.skel.bind_pos[b] = {pos[3 * b], pos[3 * b + 1], pos[3 * b + 2]};
        a.bind_scale[b] = {scl[4 * b], scl[4 * b + 1], scl[4 * b + 2], scl[4 * b + 3]};
        if (parent[b] >= b) {
            a.note = "bone " + std::to_string(b) + " comes before its parent " + std::to_string(parent[b]);
            return false;
        }
    }
    a.skel.entry_bone = a.entry_bone;
    for (int& b : a.skel.entry_bone)
        if (b >= n)
            b = -1;
    if (!a.rt.prepare(*a.clip, a.skel)) {
        a.note = a.rt.note;
        return false;
    }

    // Choose the best body-position bone(s) with a dedicated non-shared position track:
    // prefer SKEL_ROOT (common ancestor of Pelvis & Spine_Root, matching RAGE animations),
    // falling back to offset_bones (Pelvis / Spine_Root).
    auto has_dedicated_pos = [&](int b) -> bool {
        if (b < 0 || b >= n || !records)
            return false;
        int pidx = 0;
        if (!seh_read_records(records, n, &b, 1, 0, &pidx) || (pidx & 0x8000))
            return false;
        const int masked = pidx & 0x7FFF;
        int readers = 0;
        return seh_count_channel_readers(records, n, 0, &masked, 1, &readers) && readers == 1;
    };
    auto is_common_ancestor = [&](int cand) -> bool {
        if (cand < 0 || cand >= n)
            return false;
        for (int ob : a.rt.offset_bones)
            if (ob != cand && !a.rt.is_ancestor(a.skel, cand, ob))
                return false;
        return true;
    };

    std::vector<int> chosen_pos;
    if (a.skel_root_bone >= 0 && is_common_ancestor(a.skel_root_bone) && has_dedicated_pos(a.skel_root_bone)) {
        chosen_pos.push_back(a.skel_root_bone);
    } else {
        for (int anc = a.rt.root_bone; anc >= 0; anc = a.skel.parent[anc]) {
            if (is_common_ancestor(anc) && has_dedicated_pos(anc)) {
                chosen_pos.push_back(anc);
                break;
            }
        }
    }
    if (chosen_pos.empty()) {
        for (int ob : a.rt.offset_bones)
            if (has_dedicated_pos(ob))
                chosen_pos.push_back(ob);
    }

    // Read the ped's unmodified standing idle pose on body_chain + chosen_pos so facing direction
    // (live_basis) and foot grounding align with GTA VI's live standing idle.
    std::vector<Q> live_lrot = a.skel.bind_rot;
    std::vector<V3> live_lpos = a.skel.bind_pos;
    std::vector<uint8_t> got_rot(n, 0);
    if (is_valid_frame_ptr(frame) && is_valid_ptr(records)) {
        std::vector<uint8_t> pm(n, 1);
        if (fast_n > 0) {
            for (int b = 0; b < n; ++b)
                pm[b] = (b < fast_n) ? 1u : 0u;
        } else {
            seh_bone_posed_mask(st, n, pm.data());
        }
        const int rec_lim = (fast_n > 0 && fast_n < n) ? fast_n : n;
        std::vector<int> to_read = a.rt.body_chain;
        for (int b : chosen_pos)
            to_read.push_back(b);
        for (int b : to_read) {
            if (b < 0 || b >= rec_lim || !pm[b])
                continue;
            int ridx = 0, pidx = 0;
            if (seh_read_records(records, rec_lim, &b, 1, 2, &ridx) && !(ridx & 0x8000)) {
                const Q& bq = a.skel.bind_rot[b];
                const float bind[4] = {bq.x, bq.y, bq.z, bq.w};
                float out[4]{};
                if (seh_read_channel(frame, ridx & 0x7FFF, 0, bind, out, 4)) {
                    live_lrot[b] = qnorm(Q{out[0], out[1], out[2], out[3]});
                    got_rot[b] = 1u;
                }
            }
            if (seh_read_records(records, rec_lim, &b, 1, 0, &pidx) && !(pidx & 0x8000)) {
                const V3& bp = a.skel.bind_pos[b];
                const float bind[4] = {bp.x, bp.y, bp.z, 0.0f};
                float out[3]{};
                if (seh_read_channel(frame, pidx & 0x7FFF, 0, bind, out, 3))
                    live_lpos[b] = {out[0], out[1], out[2]};
            }
        }
    }
    bool legs_complete = true;
    for (int idx_leg : {0, 1, 2, 4, 5, 6}) {
        const int lb = a.rt.leg_bones[idx_leg];
        if (lb >= 0 && lb < n && !got_rot[lb])
            legs_complete = false;
    }
    a.live_lrot = std::move(live_lrot);
    a.live_lpos = std::move(live_lpos);
    a.chosen_pos = std::move(chosen_pos);
    a.live_legs_complete = legs_complete;
    a.rt.configure_grounding(*a.clip, a.skel, a.chosen_pos, a.live_lrot, a.live_lpos, a.live_legs_complete);

    // One-time right-hand bind frame dump (hand-local metres) so the katana grip offset/rotation
    // can be calibrated against the real GTA VI hand/finger layout without another dll rebuild.
    static std::atomic<bool> hand_diag_logged{false};
    if (!hand_diag_logged.exchange(true)) {
        auto entry_of = [&](const char* name) {
            const uint32_t tag = joaat(name);
            for (size_t e = 0; e < a.clip->entries.size(); ++e)
                if (a.clip->entries[e].tag == tag)
                    return static_cast<int>(e);
            return -1;
        };
        auto bone_of = [&](const char* name) {
            const int e = entry_of(name);
            return (e >= 0 && e < static_cast<int>(a.skel.entry_bone.size())) ? a.skel.entry_bone[e] : -1;
        };
        const int hb = bone_of("SKEL_R_Hand");
        if (hb >= 0 && hb < static_cast<int>(a.rt.bind_world_pos.size())) {
            char db[768];
            const V3 hp = a.rt.bind_world_pos[hb];
            const Q hr = a.rt.bind_world_rot[hb];
            int dl = std::snprintf(db, sizeof(db),
                                   "hand_diag: right-hand bind frame in hand-local metres (hand world pos %.3f %.3f %.3f, rot %.3f %.3f %.3f %.3f):",
                                   hp.x, hp.y, hp.z, hr.x, hr.y, hr.z, hr.w);
            const char* fingers[] = {"SKEL_R_Finger00", "SKEL_R_Finger10", "SKEL_R_Finger20",
                                     "SKEL_R_Finger30", "SKEL_R_Finger40"};
            for (const char* fn : fingers) {
                const int fb = bone_of(fn);
                if (fb < 0 || fb >= static_cast<int>(a.rt.bind_world_pos.size()) || dl >= static_cast<int>(sizeof(db)) - 80)
                    continue;
                const V3 l = rotate(conj(hr), a.rt.bind_world_pos[fb] - hp);
                const char* short_name = fn + 7; // after "SKEL_R_"
                dl += std::snprintf(db + dl, sizeof(db) - dl, " %s=(%.4f,%.4f,%.4f)", short_name, l.x, l.y, l.z);
            }
            const int lb = bone_of("SKEL_L_Hand");
            if (lb >= 0 && lb < static_cast<int>(a.rt.bind_world_pos.size()) && dl < static_cast<int>(sizeof(db)) - 80) {
                const V3 l = rotate(conj(hr), a.rt.bind_world_pos[lb] - hp);
                dl += std::snprintf(db + dl, sizeof(db) - dl, " L_Hand=(%.4f,%.4f,%.4f)", l.x, l.y, l.z);
            }
            plog(VISE_LOG_INFO, "%s", db);
        }
    }

    // Collect unwritten shoulder/arm helper subtrees strictly under the 8 arm bones
    // (Clavicles, UpperArms, Forearms, Hands). Skipping `in_write[b]` keeps all 67 posed SKEL_*
    // bones untouched, and excluding chest keeps torso/hem cloth simulation 100% live.
    a.arm_helpers.clear();
    {
        auto is_arm_anchor = [&](int p) -> bool {
            if (p < 0)
                return false;
            for (int s = 0; s < 2; ++s) {
                if (p == a.rt.arm_clav[s] || p == a.rt.arm_bones[s][0] || p == a.rt.arm_bones[s][1] || p == a.rt.arm_bones[s][2])
                    return true;
            }
            return false;
        };
        std::vector<uint8_t> in_arm_hlp(n, 0);
        for (int b = 0; b < n; ++b) {
            if (a.rt.in_write[b])
                continue;
            const int p = a.skel.parent[b];
            if (is_arm_anchor(p) || (p >= 0 && in_arm_hlp[p])) {
                in_arm_hlp[b] = 1u;
                a.arm_helpers.push_back(b);
            }
        }
    }

    char buf[512];
    int len = std::snprintf(buf, sizeof(buf),
                  "%s: skel %d, %d clip bones, %zu write, pos %d (live=%d, lbasis=%d, leg=%.2fm, scale=%.2f, bias=%+.3fm), basis (%.2f %.2f %.2f %.2f) [bind %.2f %.2f %.2f %.2f]",
                  a.clip_name.c_str(), n, a.rt.mapped, a.rt.write.size(),
                  a.chosen_pos.empty() ? -1 : a.chosen_pos[0], a.rt.used_live_idle ? 1 : 0, a.rt.used_live_basis ? 1 : 0,
                  a.rt.leg_length, a.rt.scale, a.rt.ground_bias,
                  a.rt.basis.x, a.rt.basis.y, a.rt.basis.z, a.rt.basis.w,
                  a.rt.bind_basis.x, a.rt.bind_basis.y, a.rt.bind_basis.z, a.rt.bind_basis.w);
    if (a.clip->version >= 3 && len > 0 && len < static_cast<int>(sizeof(buf)))
        len += std::snprintf(buf + len, sizeof(buf) - len, ", axes: %d same, %d flip, %d turn%s%s",
                             a.rt.axes_same, a.rt.axes_flipped, a.rt.axes_turned,
                             a.rt.turned_detail.empty() ? "" : " >20d:", a.rt.turned_detail.c_str());
    if (a.clip->version >= 3 && len > 0 && len < static_cast<int>(sizeof(buf))) {
        std::snprintf(buf + len, sizeof(buf) - len, ", fa_tw=(%+.1fd,%+.1fd)",
                      a.rt.arm_fa_rest_twist[0] * 57.29578f, a.rt.arm_fa_rest_twist[1] * 57.29578f);
    }
    a.note = buf;
    return true;
}

// Instant zero-latency preparation when switching clips on an already-calibrated skeleton.
// Preserves the ped's standing idle grounding/facing so stand<->walk transitions have zero
// height jump and zero 1-frame cloth/expression pop.
bool prepare_from_cached(Active& a, const Active& old)
{
    const int n = static_cast<int>(old.skel.parent.size());
    if (n <= 0 || n > kMaxBones || old.live_lrot.size() != static_cast<size_t>(n) ||
        old.live_lpos.size() != static_cast<size_t>(n))
        return false;
    a.skel.parent = old.skel.parent;
    a.skel.bind_rot = old.skel.bind_rot;
    a.skel.bind_pos = old.skel.bind_pos;
    a.skel.entry_bone = a.entry_bone;
    for (int& b : a.skel.entry_bone)
        if (b >= n)
            b = -1;
    if (!a.rt.prepare(*a.clip, a.skel)) {
        a.note = a.rt.note;
        return false;
    }
    a.live_lrot = old.live_lrot;
    a.live_lpos = old.live_lpos;
    a.chosen_pos = old.chosen_pos;
    a.live_legs_complete = old.live_legs_complete;
    a.rt.configure_grounding(*a.clip, a.skel, a.chosen_pos, a.live_lrot, a.live_lpos, a.live_legs_complete);
    a.arm_helpers = old.arm_helpers;
    a.bind_scale = old.bind_scale;
    a.hlp_cached_records = old.hlp_cached_records;
    a.hlp_cached_rec_n = old.hlp_cached_rec_n;
    a.hlp_rot_idx = old.hlp_rot_idx;
    a.hlp_pos_idx = old.hlp_pos_idx;
    a.hlp_scl_idx = old.hlp_scl_idx;

    char buf[512];
    int len = std::snprintf(buf, sizeof(buf),
                  "%s: skel %d, %d clip bones, %zu write, pos %d (cached, live=%d, lbasis=%d, leg=%.2fm, scale=%.2f, bias=%+.3fm), basis (%.2f %.2f %.2f %.2f)",
                  a.clip_name.c_str(), n, a.rt.mapped, a.rt.write.size(),
                  a.chosen_pos.empty() ? -1 : a.chosen_pos[0], a.rt.used_live_idle ? 1 : 0, a.rt.used_live_basis ? 1 : 0,
                  a.rt.leg_length, a.rt.scale, a.rt.ground_bias,
                  a.rt.basis.x, a.rt.basis.y, a.rt.basis.z, a.rt.basis.w);
    if (a.clip->version >= 3 && len > 0 && len < static_cast<int>(sizeof(buf)))
        len += std::snprintf(buf + len, sizeof(buf) - len, ", axes: %d same, %d flip, %d turn%s%s",
                             a.rt.axes_same, a.rt.axes_flipped, a.rt.axes_turned,
                             a.rt.turned_detail.empty() ? "" : " >20d:", a.rt.turned_detail.c_str());
    if (a.clip->version >= 3 && len > 0 && len < static_cast<int>(sizeof(buf)))
        std::snprintf(buf + len, sizeof(buf) - len, ", fa_tw=(%+.1fd,%+.1fd)",
                      a.rt.arm_fa_rest_twist[0] * 57.29578f, a.rt.arm_fa_rest_twist[1] * 57.29578f);
    a.note = buf;
    return true;
}

void prepare_guarded(Active* a, void* state, const float* frame, const uint8_t* records, int fast_n)
{
    if (!a || a->state != state || a->prep.load(std::memory_order_acquire) != 0)
        return;
    a->in_use.fetch_add(1, std::memory_order_acq_rel);
    {
        std::unique_lock lock(a->mtx);
        if (a->prep.load(std::memory_order_relaxed) == 0)
            a->prep.store(prepare(*a, frame, records, fast_n) ? 1 : -1, std::memory_order_release);
    }
    a->in_use.fetch_sub(1, std::memory_order_acq_rel);
}

float compute_weight(const Active& a, double now)
{
    const float elapsed = static_cast<float>(now - a.t_created);
    float w = std::fmin(1.0f, std::fmax(0.0f, elapsed) / a.blend_in);
    const double ts = a.t_stop.load(std::memory_order_acquire);
    if (ts > 0)
        w *= std::fmin(1.0f, std::fmax(0.0f, 1.0f - static_cast<float>(now - ts) / kBlendOut));
    return w;
}

void bump_pass_counter(Active& a, PassKind pass)
{
    if (pass == kPassCloth)
        a.cloth_calls.fetch_add(1, std::memory_order_relaxed);
    else if (pass == kPassExpr)
        a.expr_calls.fetch_add(1, std::memory_order_relaxed);
    else
        a.calls.fetch_add(1, std::memory_order_relaxed);
}

void reset_arm_helpers(Active& a, float* frame, const uint8_t* records, int rec_n, size_t frame_bytes, float w, bool record_stats)
{
    if (a.arm_helpers.empty() || !is_valid_frame_ptr(frame) || !is_valid_ptr(records) || w <= 1e-4f)
        return;
    const size_t nh = a.arm_helpers.size();
    if (a.hlp_cached_records != records || a.hlp_cached_rec_n != rec_n || a.hlp_rot_idx.size() != nh) {
        a.hlp_cached_records = records;
        a.hlp_cached_rec_n = rec_n;
        a.hlp_rot_idx.assign(nh, -1);
        a.hlp_pos_idx.assign(nh, -1);
        a.hlp_scl_idx.assign(nh, -1);
        std::vector<int> raw_r(nh, 0xFFFF), raw_p(nh, 0xFFFF), raw_s(nh, 0xFFFF);
        std::vector<int> m_r(nh, 0), m_p(nh, 0), m_s(nh, 0), cnt_r(nh, 0), cnt_p(nh, 0), cnt_s(nh, 0);
        if (seh_read_records(records, rec_n, a.arm_helpers.data(), static_cast<int>(nh), 2, raw_r.data()) &&
            seh_read_records(records, rec_n, a.arm_helpers.data(), static_cast<int>(nh), 0, raw_p.data()) &&
            seh_read_records(records, rec_n, a.arm_helpers.data(), static_cast<int>(nh), 4, raw_s.data())) {
            for (size_t k = 0; k < nh; ++k) {
                m_r[k] = raw_r[k] & 0x7FFF;
                m_p[k] = raw_p[k] & 0x7FFF;
                m_s[k] = raw_s[k] & 0x7FFF;
            }
            if (seh_count_channel_readers(records, rec_n, 2, m_r.data(), static_cast<int>(nh), cnt_r.data()) &&
                seh_count_channel_readers(records, rec_n, 0, m_p.data(), static_cast<int>(nh), cnt_p.data()) &&
                seh_count_channel_readers(records, rec_n, 4, m_s.data(), static_cast<int>(nh), cnt_s.data())) {
                for (size_t k = 0; k < nh; ++k) {
                    if (!(raw_r[k] & 0x8000) && cnt_r[k] == 1)
                        a.hlp_rot_idx[k] = m_r[k];
                    if (!(raw_p[k] & 0x8000) && cnt_p[k] == 1)
                        a.hlp_pos_idx[k] = m_p[k];
                    if (!(raw_s[k] & 0x8000) && cnt_s[k] == 1)
                        a.hlp_scl_idx[k] = m_s[k];
                }
            }
        }
    }
    float mt_deg = 0.0f;
    float mt_mm = 0.0f;
    float mt_scl = 0.0f;
    const bool have_scl = a.bind_scale.size() == a.skel.bind_rot.size();
    for (size_t k = 0; k < nh; ++k) {
        const int hb = a.arm_helpers[k];
        if (hb < 0 || hb >= rec_n || (hb < static_cast<int>(a.posed_mask.size()) && !a.posed_mask[hb]))
            continue;
        const int rch = a.hlp_rot_idx[k];
        if (rch >= 0) {
            const Q bq = qnorm(a.skel.bind_rot[hb]);
            const float bind[4] = {bq.x, bq.y, bq.z, bq.w};
            if (record_stats) {
                float out[4]{};
                if (seh_read_channel(frame, rch, frame_bytes, bind, out, 4)) {
                    const Q lq = qnorm(Q{out[0], out[1], out[2], out[3]});
                    const float deg = 2.0f * std::acos(std::fmin(1.0f, std::fabs(qdot(lq, bq)))) * 57.29578f;
                    if (deg > mt_deg)
                        mt_deg = deg;
                }
            }
            seh_blend_channel(frame, rch, frame_bytes, bind, bind, w, 4);
        }
        const int pch = a.hlp_pos_idx[k];
        if (pch >= 0) {
            const V3& bp = a.skel.bind_pos[hb];
            const float bind[4] = {bp.x, bp.y, bp.z, 0.0f};
            if (record_stats) {
                float out[3]{};
                if (seh_read_channel(frame, pch, frame_bytes, bind, out, 3)) {
                    const float pmm = len(V3{out[0] - bp.x, out[1] - bp.y, out[2] - bp.z}) * 1000.0f;
                    if (pmm > mt_mm)
                        mt_mm = pmm;
                }
            }
            seh_blend_channel(frame, pch, frame_bytes, bind, bind, w, 3);
        }
        const int sch = a.hlp_scl_idx[k];
        if (sch >= 0 && have_scl && record_stats) {
            const Q& bs = a.bind_scale[hb];
            const float bind[4] = {bs.x, bs.y, bs.z, bs.w};
            float out[3]{};
            if (seh_read_channel(frame, sch, frame_bytes, bind, out, 3)) {
                const float ds = std::fmax(std::fabs(out[0] - bs.x), std::fmax(std::fabs(out[1] - bs.y), std::fabs(out[2] - bs.z)));
                if (ds > mt_scl)
                    mt_scl = ds;
            }
        }
    }
    if (record_stats) {
        a.mt_hlp_deg.store(mt_deg, std::memory_order_relaxed);
        a.mt_hlp_mm.store(mt_mm, std::memory_order_relaxed);
        a.mt_hlp_scl.store(mt_scl, std::memory_order_relaxed);
    }
}

void apply(Active& a, float* frame, uint8_t* records, int rec_count, size_t frame_bytes, PassKind pass, double now,
           int* out_marker_idx, uint32_t out_marker_bits[4], float weight_override = -1.0f, float hlp_w_override = -1.0f)
{
    std::unique_lock lock(a.mtx);
    if ((pass == kPassPose || pass == kPassFastPose) && a.prep.load(std::memory_order_relaxed) == 0)
        a.prep.store(prepare(a, frame, records, pass == kPassFastPose ? rec_count : 0) ? 1 : -1, std::memory_order_release);
    if (a.prep.load(std::memory_order_relaxed) != 1)
        return;
    if (!is_valid_frame_ptr(frame) || !is_valid_ptr(records))
        return;

    const auto* st = static_cast<const uint8_t*>(a.state);
    const int n = static_cast<int>(a.skel.parent.size());
    if (seh_bone_count(st) != n)
        return;
    const int rec_n = (rec_count > 0 && rec_count < n) ? rec_count : n;
    a.posed_mask.assign(n, 0);
    if (pass == kPassFastPose) {
        for (int b = 0; b < rec_n; ++b)
            a.posed_mask[b] = 1u;
    } else if (!seh_bone_posed_mask(st, n, a.posed_mask.data())) {
        return;
    }

    const float raw_w = compute_weight(a, now);
    const double ts = a.t_stop.load(std::memory_order_acquire);
    if (ts > 0 && raw_w <= 0.0f && weight_override < 0.0f) {
        a.finished.store(true, std::memory_order_release);
        return;
    }
    const float w = (weight_override >= 0.0f) ? weight_override : raw_w;
    const float cur_rate = a.rate.load(std::memory_order_relaxed);
    if (!a.rate_driven && std::fabs(cur_rate - 1.0f) < 1e-4f) {
        a.anim_t = std::fmax(0.0, now - a.t_start);
        a.last_eval_now = now;
    } else {
        if (!a.rate_driven) {
            a.rate_driven = true;
            a.anim_t = std::fmax(0.0, now - a.t_start);
            a.last_eval_now = now;
        }
        double dt = now - a.last_eval_now;
        if (dt > 0.0) {
            if (dt > 0.1)
                dt = 0.1;
            a.anim_t += dt * static_cast<double>(cur_rate);
            a.last_eval_now = now;
        }
    }
    a.anim_t_pub.store(std::fmax(0.0, a.anim_t), std::memory_order_relaxed);
    const int count = static_cast<int>(a.rt.write.size());
    std::vector<int>& idx = a.rot_index;
    idx.resize(count);
    if (!seh_read_records(records, rec_n, a.rt.write.data(), count, 2, idx.data()))
        return;
    std::vector<int>& readers = a.shared_check;
    readers.resize(count);
    a.masked.resize(count);
    for (int i = 0; i < count; ++i)
        a.masked[i] = idx[i] & 0x7FFF;
    if (!seh_count_channel_readers(records, rec_n, 2, a.masked.data(), count, readers.data()))
        return;

    // Read current frame's live SKEL_ROOT rotation (parent < 0) so any tilt/roll/turn on
    // SKEL_ROOT is cancelled in real time instead of tilting the dancing body.
    Q live_root_rot = a.skel.bind_rot[0];
    if (rec_n > 0 && a.posed_mask[0]) {
        int r0 = 0;
        const int b0 = 0;
        if (seh_read_records(records, rec_n, &b0, 1, 2, &r0) && !(r0 & 0x8000)) {
            const Q& bq = a.skel.bind_rot[0];
            const float bind[4] = {bq.x, bq.y, bq.z, bq.w};
            float out[4]{};
            if (seh_read_channel(frame, r0 & 0x7FFF, frame_bytes, bind, out, 4))
                live_root_rot = qnorm(Q{out[0], out[1], out[2], out[3]});
        }
    }

    // Build writability mask BEFORE evaluate() so children of missing-track LOD parents
    // compute exact local rotations relative to the parent's actual rotation in `frame`.
    a.writable.resize(count);
    a.fallback_lrot.resize(count);
    int no_track = 0, shared = 0;
    for (int i = 0; i < count; ++i) {
        const int b = a.rt.write[i];
        const bool has_track = !(idx[i] & 0x8000);
        const bool is_shared = has_track && readers[i] > 1;
        const bool ok_w = has_track && !is_shared && b >= 0 && b < rec_n && a.posed_mask[b];
        a.writable[i] = ok_w ? 1u : 0u;
        if (!has_track)
            ++no_track;
        else if (is_shared)
            ++shared;
        if (!ok_w) {
            Q actual = (b >= 0 && b < n) ? a.skel.bind_rot[b] : Q{};
            if (has_track && b >= 0 && b < rec_n && a.posed_mask[b]) {
                const float bind[4] = {actual.x, actual.y, actual.z, actual.w};
                float out[4]{};
                if (seh_read_channel(frame, a.masked[i], frame_bytes, bind, out, 4))
                    actual = qnorm(Q{out[0], out[1], out[2], out[3]});
            }
            a.fallback_lrot[i] = actual;
        }
    }

    a.rt.evaluate(*a.clip, a.skel, static_cast<float>(std::fmax(0.0, a.anim_t)), a.rot, a.pos,
                  &live_root_rot, a.writable.data(), a.fallback_lrot.data());

    int written = 0;
    for (int i = 0; i < count; ++i) {
        if (!a.writable[i])
            continue;
        const int b = a.rt.write[i];
        const Q& bq = a.skel.bind_rot[b];
        const float bind[4] = {bq.x, bq.y, bq.z, bq.w};
        const float ours[4] = {a.rot[i].x, a.rot[i].y, a.rot[i].z, a.rot[i].w};
        uint32_t wbits[4]{};
        if (seh_blend_channel(frame, a.masked[i], frame_bytes, bind, ours, w, 4, wbits)) {
            if (written == 0 && out_marker_idx && out_marker_bits) {
                *out_marker_idx = a.masked[i];
                std::memcpy(out_marker_bits, wbits, 16);
            }
            ++written;
        }
    }
    // For LOD/crowd peds whose crExpressions job never runs (expr_calls == 0), drive RB_*
    // shoulder/forearm roll bones directly from the posed UpperArm / Hand axial twist so
    // shoulders and forearms deform smoothly instead of staying frozen at idle roll.
    if (a.clip->version >= 3 && a.expr_calls.load(std::memory_order_relaxed) == 0) {
        auto twist_x_of = [](Q q) -> float {
            q = qnorm(q);
            if (q.w < 0.0f)
                q = {-q.x, -q.y, -q.z, -q.w};
            const float l = std::hypot(q.x, q.w);
            if (l < 1e-6f)
                return 0.0f;
            return 2.0f * std::atan2(q.x / l, q.w / l);
        };
        auto write_rb = [&](int rb, Q target_q) {
            if (rb < 0 || rb >= rec_n || !a.posed_mask[rb])
                return;
            int ridx = 0;
            if (!seh_read_records(records, rec_n, &rb, 1, 2, &ridx) || (ridx & 0x8000))
                return;
            const int rmasked = ridx & 0x7FFF;
            int rcnt = 0;
            if (!seh_count_channel_readers(records, rec_n, 2, &rmasked, 1, &rcnt) || rcnt != 1)
                return;
            const Q& bq = a.skel.bind_rot[rb];
            const float bind[4] = {bq.x, bq.y, bq.z, bq.w};
            const float ours[4] = {target_q.x, target_q.y, target_q.z, target_q.w};
            seh_blend_channel(frame, rmasked, frame_bytes, bind, ours, w, 4);
        };
        for (int side = 0; side < 2; ++side) {
            const int wi_u = a.rt.arm_write_idx[side][0];
            const int wi_h = a.rt.arm_write_idx[side][2];
            const int bu = a.rt.arm_bones[side][0];
            const int bf = a.rt.arm_bones[side][1];
            const int bh = a.rt.arm_bones[side][2];
            if (a.rb_arm[side] >= 0 && wi_u >= 0 && bu >= 0 && a.writable[wi_u]) {
                const Q dq = mul(conj(a.skel.bind_rot[bu]), a.rot[wi_u]);
                const float tw = twist_x_of(dq);
                const float half = -0.5f * tw;
                const Q rx{std::sin(0.5f * half), 0.0f, 0.0f, std::cos(0.5f * half)};
                if (a.skel.parent[a.rb_arm[side]] == bu) {
                    write_rb(a.rb_arm[side], qnorm(mul(a.skel.bind_rot[a.rb_arm[side]], rx)));
                }
            }
            if (a.rb_fore[side] >= 0 && wi_h >= 0 && bh >= 0 && bf >= 0 && a.writable[wi_h]) {
                const Q dq = mul(conj(a.skel.bind_rot[bh]), a.rot[wi_h]);
                const float tw = twist_x_of(dq);
                const float half = 0.5f * tw;
                const Q rx{std::sin(0.5f * half), 0.0f, 0.0f, std::cos(0.5f * half)};
                if (a.skel.parent[a.rb_fore[side]] == bf) {
                    write_rb(a.rb_fore[side], qnorm(mul(a.skel.bind_rot[a.rb_fore[side]], rx)));
                }
            }
        }
    }
    // body height / sway: SKEL_ROOT (preferred) or pelvis/spine_root, skipping shared channels
    int pos_written = 0;
    for (size_t k = 0; k < a.rt.pos_bones.size() && k < a.pos.size(); ++k) {
        int pidx = 0;
        const int pb = a.rt.pos_bones[k];
        if (pb < 0 || pb >= rec_n || !a.posed_mask[pb])
            continue;
        if (seh_read_records(records, rec_n, &pb, 1, 0, &pidx) && !(pidx & 0x8000)) {
            const int pmasked = pidx & 0x7FFF;
            int preaders = 0;
            if (seh_count_channel_readers(records, rec_n, 0, &pmasked, 1, &preaders) && preaders <= 1) {
                const V3& bp = a.skel.bind_pos[pb];
                const float bind[4] = {bp.x, bp.y, bp.z, 0};
                const float ours[4] = {a.pos[k].x, a.pos[k].y, a.pos[k].z, 0};
                if (seh_blend_channel(frame, pmasked, frame_bytes, bind, ours, w, 3))
                    ++pos_written;
            }
        }
    }
    // On kPassPose (AFTER GTA VI's 0x048B0590 expression/cloth pass and right BEFORE eval_pose
    // skins the mesh), reset dedicated arm/shoulder helper bones (rot & pos) to bind pose
    // (blended by hlp_w, kept at 1.0 during active emote-to-emote switches so idle never flashes).
    if (pass == kPassPose) {
        const float hw = (hlp_w_override >= 0.0f) ? hlp_w_override : w;
        reset_arm_helpers(a, frame, records, rec_n, frame_bytes, hw, true);
    }

    // Trigger GTA VI's cloth solver reset once after blend-in/emote switch finishes (never on
    // short 0.5s loops like Best Mates/Take The L/Floss where periodic resets could twitch hem cloth).
    if (pass == kPassPose && a.clip && w >= 0.999f && !a.blend_reset_done &&
        a.t_stop.load(std::memory_order_relaxed) == 0.0) {
        a.blend_reset_done = true;
        const int hi_s = g.slot_hi.load(std::memory_order_relaxed);
        for (int si = 0; si < hi_s; ++si) {
            if (g.slots[si].cur.load(std::memory_order_relaxed) == &a) {
                g.slots[si].reset_gen.fetch_add(1u, std::memory_order_release);
                break;
            }
        }
    }

    // Full 817-bone Loop-1 vs Loop-N diff on slot 0 (kPassPose, right before eval_pose skins the frame).
    // Pinpoints the exact bone(s) in `frame` that drift between Loop 1 and Loop 2+, or proves
    // `frame` is identical (meaning the bug is strictly post-eval_pose).
    if (pass == kPassPose && a.clip && a.clip->loop && w >= 0.999f && a.t_stop.load(std::memory_order_relaxed) == 0.0 &&
        g.slots[0].cur.load(std::memory_order_relaxed) == &a) {
        const double intro_d = static_cast<double>(a.clip->intro_duration());
        const double loop_d = (a.clip->frames > a.clip->loop_start && a.clip->fps > 0.0f)
                                  ? static_cast<double>(a.clip->frames - a.clip->loop_start) / a.clip->fps
                                  : 0.0;
        if (loop_d >= 1.5 && a.anim_t >= intro_d + 1.0) {
            const double rel = a.anim_t - intro_d;
            const int lidx = static_cast<int>(rel / loop_d);
            const double phase = std::fmod(rel, loop_d);
            if (!a.snap_taken && lidx == 0) {
                a.snap_rot.assign(n, Q{});
                a.snap_pos.assign(n, V3{});
                a.snap_has_r.assign(n, 0);
                a.snap_has_p.assign(n, 0);
                for (int b = 0; b < rec_n; ++b) {
                    if (!a.posed_mask[b])
                        continue;
                    int ridx = 0, pidx = 0;
                    if (seh_read_records(records, rec_n, &b, 1, 2, &ridx) && !(ridx & 0x8000)) {
                        const Q& bq = a.skel.bind_rot[b];
                        const float bind[4] = {bq.x, bq.y, bq.z, bq.w};
                        float out[4]{};
                        if (seh_read_channel(frame, ridx & 0x7FFF, frame_bytes, bind, out, 4)) {
                            a.snap_rot[b] = qnorm(Q{out[0], out[1], out[2], out[3]});
                            a.snap_has_r[b] = 1u;
                        }
                    }
                    if (seh_read_records(records, rec_n, &b, 1, 0, &pidx) && !(pidx & 0x8000)) {
                        const V3& bp = a.skel.bind_pos[b];
                        const float bind[4] = {bp.x, bp.y, bp.z, 0.0f};
                        float out[3]{};
                        if (seh_read_channel(frame, pidx & 0x7FFF, frame_bytes, bind, out, 3)) {
                            a.snap_pos[b] = {out[0], out[1], out[2]};
                            a.snap_has_p[b] = 1u;
                        }
                    }
                }
                a.snap_phase = phase;
                a.snap_loop_idx = 0;
                a.snap_taken = true;
            } else if (a.snap_taken && lidx > a.snap_loop_idx && std::fabs(phase - a.snap_phase) < 0.045) {
                a.snap_loop_idx = lidx;
                struct DiffItem {
                    int b, p;
                    float deg, mm;
                    bool wr;
                };
                std::vector<DiffItem> items;
                float wr_max_deg = 0.0f;
                for (int b = 0; b < rec_n; ++b) {
                    if (!a.posed_mask[b])
                        continue;
                    float deg = 0.0f, mm = 0.0f;
                    if (a.snap_has_r[b]) {
                        int ridx = 0;
                        if (seh_read_records(records, rec_n, &b, 1, 2, &ridx) && !(ridx & 0x8000)) {
                            const Q& bq = a.skel.bind_rot[b];
                            const float bind[4] = {bq.x, bq.y, bq.z, bq.w};
                            float out[4]{};
                            if (seh_read_channel(frame, ridx & 0x7FFF, frame_bytes, bind, out, 4)) {
                                const Q lq = qnorm(Q{out[0], out[1], out[2], out[3]});
                                deg = 2.0f * std::acos(std::fmin(1.0f, std::fabs(qdot(lq, a.snap_rot[b])))) * 57.29578f;
                            }
                        }
                    }
                    if (a.snap_has_p[b]) {
                        int pidx = 0;
                        if (seh_read_records(records, rec_n, &b, 1, 0, &pidx) && !(pidx & 0x8000)) {
                            const V3& bp = a.skel.bind_pos[b];
                            const float bind[4] = {bp.x, bp.y, bp.z, 0.0f};
                            float out[3]{};
                            if (seh_read_channel(frame, pidx & 0x7FFF, frame_bytes, bind, out, 3)) {
                                mm = len(V3{out[0] - a.snap_pos[b].x, out[1] - a.snap_pos[b].y, out[2] - a.snap_pos[b].z}) * 1000.0f;
                            }
                        }
                    }
                    const bool is_wr = a.rt.in_write[b] != 0;
                    if (is_wr && deg > wr_max_deg)
                        wr_max_deg = deg;
                    if (deg > 2.0f || mm > 2.0f)
                        items.push_back({b, a.skel.parent[b], deg, mm, is_wr});
                }
                std::sort(items.begin(), items.end(), [](const DiffItem& x, const DiffItem& y) {
                    return (x.deg + x.mm * 0.5f) > (y.deg + y.mm * 0.5f);
                });
                char dbuf[512];
                int dlen = std::snprintf(dbuf, sizeof(dbuf), "L1->L%d (ph=%.2fs, wr_max=%.1fd, changed=%zu):",
                                         lidx + 1, phase, wr_max_deg, items.size());
                for (size_t k = 0; k < items.size() && k < 6 && dlen > 0 && dlen < static_cast<int>(sizeof(dbuf)) - 48; ++k) {
                    dlen += std::snprintf(dbuf + dlen, sizeof(dbuf) - dlen, " %sb%d/p%d:%.1fd/%.1fmm",
                                          items[k].wr ? "*" : "", items[k].b, items[k].p, items[k].deg, items[k].mm);
                }
                a.diff_report = dbuf;
                a.diff_ready.store(true, std::memory_order_release);
            }
        }
    }
    bump_pass_counter(a, pass);
    if (written > 0 || pass == kPassPose || pass == kPassFastPose) {
        a.written.store(written, std::memory_order_relaxed);
        a.pos_written.store(pos_written, std::memory_order_relaxed);
        a.no_track.store(no_track, std::memory_order_relaxed);
        a.shared.store(shared, std::memory_order_relaxed);
    }
}

void apply_guarded(Active* a, void* state, float* frame, uint8_t* records, int rec_count, size_t frame_bytes,
                   PassKind pass, double now, int* out_marker_idx, uint32_t out_marker_bits[4],
                   float weight_override = -1.0f, float hlp_w_override = -1.0f)
{
    if (!a || a->state != state || a->finished.load(std::memory_order_acquire))
        return;
    if (pass != kPassPose && pass != kPassFastPose && a->prep.load(std::memory_order_acquire) != 1)
        return;
    a->in_use.fetch_add(1, std::memory_order_acq_rel);
    apply(*a, frame, records, rec_count, frame_bytes, pass, now, out_marker_idx, out_marker_bits,
          weight_override, hlp_w_override);
    a->in_use.fetch_sub(1, std::memory_order_acq_rel);
}

void apply_slot(Slot& sl, int slot_idx, void* state, float* frame, uint8_t* records, int rec_count, size_t frame_bytes,
                PassKind pass)
{
    Active* cur = sl.cur.load(std::memory_order_acquire);
    if (!cur || cur->state != state)
        return;
    if (pass == kPassCloth && slot_idx > 0)
        g.npc_cloth_hits.fetch_add(1, std::memory_order_relaxed);
    if ((pass == kPassPose || pass == kPassFastPose) && cur->prep.load(std::memory_order_acquire) == 0)
        prepare_guarded(cur, state, frame, records, pass == kPassFastPose ? rec_count : 0);

    std::unique_lock slot_lock(sl.frame_mtx);
    cur = sl.cur.load(std::memory_order_acquire);
    if (!cur || cur->state != state)
        return;

    const double now = anim_now_s();
    const bool cur_ready = cur->prep.load(std::memory_order_acquire) == 1;
    const float w_cur = cur_ready ? compute_weight(*cur, now) : 0.0f;
    Active* prev = sl.prev.load(std::memory_order_acquire);
    const bool prev_alive = prev && prev->state == state && !prev->finished.load(std::memory_order_acquire) &&
                            prev->prep.load(std::memory_order_acquire) == 1;
    const bool switching = cur_ready && prev_alive && w_cur < 0.999f &&
                           cur->t_stop.load(std::memory_order_acquire) == 0.0;
    const float hlp_w = switching ? 1.0f : w_cur;

    // Per-frame dedup:
    // - Always dedup repeated cloth_job passes on the same frame so concurrent cloth threads
    //   never write while another cloth solver is reading `frame`.
    // - During partial blends (w < 1.0), also dedup across expr/pose passes so slerps never
    //   compound — EXCEPT always run reset_arm_helpers on kPassPose so idle helpers never flash
    //   during the 0.30s emote-to-emote switch transition!
    const bool allow_dedup = (pass == kPassCloth) || !cur_ready || (w_cur < 0.999f);
    if (allow_dedup && sl.last_frame == frame && sl.last_ch_idx >= 0 && (now - sl.last_write_time) < 0.015) {
        uint32_t cur_bits[4]{};
        if (seh_read_raw16(frame, sl.last_ch_idx, frame_bytes, cur_bits) &&
            std::memcmp(cur_bits, sl.last_ch_bits, 16) == 0) {
            if (pass == kPassPose && cur_ready && hlp_w > 1e-4f) {
                cur->in_use.fetch_add(1, std::memory_order_acq_rel);
                {
                    std::unique_lock lk(cur->mtx);
                    const int n = static_cast<int>(cur->skel.parent.size());
                    const int rec_n = (rec_count > 0 && rec_count < n) ? rec_count : n;
                    reset_arm_helpers(*cur, frame, records, rec_n, frame_bytes, hlp_w, false);
                }
                cur->in_use.fetch_sub(1, std::memory_order_acq_rel);
            }
            bump_pass_counter(*cur, pass);
            if (pass == kPassPose || pass == kPassFastPose)
                sl.last_frame = nullptr;
            return;
        }
    }

    int marker_idx = -1;
    uint32_t marker_bits[4]{};
    if (cur_ready) {
        if (switching) {
            // Keep outgoing emote at full weight (1.0) during the switch blend so GTA VI's
            // underlying idle stance (e.g. crossed arms) can never bleed through between emotes!
            const double pts = prev->t_stop.load(std::memory_order_acquire);
            const float prev_w = (pts <= 0.0 || pts >= now - 0.05) ? 1.0f : -1.0f;
            apply_guarded(prev, state, frame, records, rec_count, frame_bytes, pass, now, &marker_idx, marker_bits, prev_w, 0.0f);
        }
        apply_guarded(cur, state, frame, records, rec_count, frame_bytes, pass, now, &marker_idx, marker_bits, -1.0f, hlp_w);
    } else if (prev_alive) {
        // Never drop clothes/expressions back to idle for a frame while cur is preparing
        apply_guarded(prev, state, frame, records, rec_count, frame_bytes, pass, now, &marker_idx, marker_bits, 1.0f, 1.0f);
    } else {
        cur->job_skips.fetch_add(1, std::memory_order_relaxed);
    }

    if (pass == kPassPose || pass == kPassFastPose) {
        sl.last_frame = nullptr;
    } else if (marker_idx >= 0) {
        sl.last_frame = frame;
        sl.last_write_time = now;
        sl.last_ch_idx = marker_idx;
        std::memcpy(sl.last_ch_bits, marker_bits, 16);
    }
}

void apply_job_frame(void* job, PassKind pass, void** out_reset_solver = nullptr)
{
    if (out_reset_solver)
        *out_reset_solver = nullptr;
    const int hi = g.slot_hi.load(std::memory_order_acquire);
    if (hi <= 0)
        return;
    void* state = nullptr;
    float* frame = nullptr;
    uint8_t* records = nullptr;
    int rec_count = 0;
    size_t frame_bytes = 0;
    bool d2_4 = false;
    bool sig_miss = false;
    void* solver = nullptr;
    const bool ok = seh_job_extract(job, g.base, pass, &state, &frame, &records, &rec_count, &frame_bytes,
                                    &d2_4, &sig_miss, &solver);
    if (!state)
        return;
    for (int i = 0; i < hi; ++i) {
        Slot& sl = g.slots[i];
        Active* cur = sl.cur.load(std::memory_order_acquire);
        if (!cur || cur->state != state)
            continue;
        if (pass == kPassCloth) {
            if (d2_4)
                g.cloth_d2_4.fetch_add(1, std::memory_order_relaxed);
            if (sig_miss)
                g.cloth_sig_miss.fetch_add(1, std::memory_order_relaxed);
        }
        if (ok)
            apply_slot(sl, i, state, frame, records, rec_count, frame_bytes, pass);
        if (pass == kPassCloth && solver && out_reset_solver) {
            const uint32_t gen = sl.reset_gen.load(std::memory_order_acquire);
            if (gen > 0) {
                void* key = reinterpret_cast<void*>(reinterpret_cast<uintptr_t>(solver) | (d2_4 ? 1u : 0u));
                std::unique_lock lk(sl.frame_mtx);
                if (sl.reset_done_gen != gen) {
                    sl.reset_done_gen = gen;
                    sl.reset_done_cnt = 0;
                }
                bool already = false;
                for (int k = 0; k < sl.reset_done_cnt; ++k) {
                    if (sl.reset_done_solvers[k] == key) {
                        already = true;
                        break;
                    }
                }
                if (!already && sl.reset_done_cnt < 8) {
                    sl.reset_done_solvers[sl.reset_done_cnt++] = key;
                    *out_reset_solver = solver;
                }
            }
        }
        break;
    }
}

uintptr_t on_eval_pose(void* state, float* frame, uint8_t* records, uintptr_t defaults)
{
    poll_engine_pause();
    const int hi = g.slot_hi.load(std::memory_order_acquire);
    if (hi > 0 && is_valid_frame_ptr(frame) && is_valid_ptr(records)) {
        for (int i = 0; i < hi; ++i) {
            Slot& sl = g.slots[i];
            Active* cur = sl.cur.load(std::memory_order_acquire);
            if (!cur || cur->state != state)
                continue;
            apply_slot(sl, i, state, frame, records, 0, 0, kPassPose);
            break;
        }
    }
    return g.original(state, frame, records, defaults);
}

uint8_t on_fast_pose_job(void* job)
{
    poll_engine_pause();
    const int hi = g.slot_hi.load(std::memory_order_acquire);
    if (hi > 0) {
        void* state = nullptr;
        float* frame = nullptr;
        uint8_t* records = nullptr;
        int fast_n = 0;
        if (seh_fast_pose_extract(job, &state, &frame, &records, &fast_n)) {
            for (int i = 0; i < hi; ++i) {
                Slot& sl = g.slots[i];
                Active* cur = sl.cur.load(std::memory_order_acquire);
                if (!cur || cur->state != state)
                    continue;
                apply_slot(sl, i, state, frame, records, fast_n, 0, kPassFastPose);
                break;
            }
        }
    }
    return g.fast_pose_original(job);
}

void clean_arm_helpers_after_cloth(void* job)
{
    const int hi = g.slot_hi.load(std::memory_order_acquire);
    if (hi <= 0)
        return;
    void* state = nullptr;
    float* frame = nullptr;
    uint8_t* records = nullptr;
    int rec_count = 0;
    size_t frame_bytes = 0;
    if (!seh_job_extract(job, g.base, kPassCloth, &state, &frame, &records, &rec_count, &frame_bytes, nullptr, nullptr) || !state)
        return;
    for (int i = 0; i < hi; ++i) {
        Slot& sl = g.slots[i];
        Active* cur = sl.cur.load(std::memory_order_acquire);
        if (!cur || cur->state != state)
            continue;
        std::unique_lock slot_lock(sl.frame_mtx);
        cur = sl.cur.load(std::memory_order_acquire);
        if (!cur || cur->state != state || cur->finished.load(std::memory_order_acquire) ||
            cur->prep.load(std::memory_order_acquire) != 1)
            break;
        cur->in_use.fetch_add(1, std::memory_order_acq_rel);
        {
            std::unique_lock lk(cur->mtx);
            const int n = static_cast<int>(cur->skel.parent.size());
            const int rec_n = (rec_count > 0 && rec_count < n) ? rec_count : n;
            const double now = anim_now_s();
            Active* prev = sl.prev.load(std::memory_order_acquire);
            const bool prev_alive = prev && prev->state == state && !prev->finished.load(std::memory_order_acquire) &&
                                    prev->prep.load(std::memory_order_acquire) == 1;
            const float w_cur = compute_weight(*cur, now);
            const bool switching = cur->t_stop.load(std::memory_order_acquire) == 0.0 && prev_alive && w_cur < 0.999f;
            const float w = switching ? 1.0f : w_cur;
            reset_arm_helpers(*cur, frame, records, rec_n, frame_bytes, w, false);
        }
        cur->in_use.fetch_sub(1, std::memory_order_acq_rel);
        break;
    }
}

uint8_t on_cloth_job(void* job)
{
    void* reset_solver = nullptr;
    apply_job_frame(job, kPassCloth, &reset_solver);
    bool had_bit = false;
    bool did_reset = false;
    if (reset_solver) {
        did_reset = seh_solver_reset_begin(reset_solver, &had_bit);
        if (did_reset)
            g.cloth_resets.fetch_add(1, std::memory_order_relaxed);
    }
    const uint8_t ret = g.cloth_original(job);
    if (did_reset)
        seh_solver_reset_end(reset_solver, had_bit);
    // Clean arm helpers immediately after each 0x048B0590 pass so subsequent cloth/collision passes
    // collide the T-shirt sleeves against the exact same clean arm geometry that eval_pose skins.
    clean_arm_helpers_after_cloth(job);
    return ret;
}

uint8_t on_expr_job(void* job)
{
    // 0x0435EC20 is crmtMotionTree::Evaluate: it builds `frame` from scratch (overwriting anything
    // written beforehand). Run our pose + arm-helper reset IMMEDIATELY AFTER it finishes so cloth,
    // expressions (0x048B0590), and eval_pose all see our clean posed frame with zero idle bleed.
    const uint8_t ret = g.expr_original(job);
    apply_job_frame(job, kPassExpr);
    return ret;
}

// ---- clip loading, event API and lifecycle -------------------------------------------------------

std::string json_str(std::string_view json, std::string_view key)
{
    const std::string pat = "\"" + std::string(key) + "\"";
    size_t p = json.find(pat);
    if (p == std::string_view::npos)
        return {};
    p = json.find(':', p + pat.size());
    if (p == std::string_view::npos)
        return {};
    p = json.find('"', p);
    if (p == std::string_view::npos)
        return {};
    const size_t e = json.find('"', p + 1);
    if (e == std::string_view::npos)
        return {};
    return std::string(json.substr(p + 1, e - p - 1));
}

std::string hex_of(const uint8_t handle[16])
{
    static const char* digits = "0123456789abcdef";
    std::string h(32, '0');
    for (int i = 0; i < 16; ++i) {
        h[2 * i] = digits[handle[i] >> 4];
        h[2 * i + 1] = digits[handle[i] & 15];
    }
    return h;
}

void status(const std::string& json)
{
    g.host.emit_event("vi_katana:pose_status", json, VISE_EVENT_EMIT_EXCLUDE_SELF);
}

bool parse_handle(const std::string& hex, uint8_t out[16])
{
    if (hex.size() != 32)
        return false;
    auto nib = [](char c) {
        return c >= '0' && c <= '9' ? c - '0' : (c >= 'a' && c <= 'f' ? c - 'a' + 10 : (c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1));
    };
    for (int i = 0; i < 16; ++i) {
        const int hi = nib(hex[2 * i]), lo = nib(hex[2 * i + 1]);
        if (hi < 0 || lo < 0)
            return false;
        out[i] = static_cast<uint8_t>(hi * 16 + lo);
    }
    return true;
}

void retire(Active* a)
{
    if (!a)
        return;
    a->retired_at = now_s();
    g.retired.push_back(a);
}

void retire_slot(Slot& sl)
{
    {
        std::unique_lock lock(sl.frame_mtx);
        sl.last_frame = nullptr;
        sl.last_ch_idx = -1;
    }
    retire(sl.prev.exchange(nullptr, std::memory_order_acq_rel));
    retire(sl.cur.exchange(nullptr, std::memory_order_acq_rel));
}

void free_retired()
{
    const double now = now_s();
    for (size_t i = 0; i < g.retired.size();) {
        Active* a = g.retired[i];
        if (now - a->retired_at > kFreeAfter && a->in_use.load(std::memory_order_acquire) == 0) {
            delete a;
            g.retired[i] = g.retired.back();
            g.retired.pop_back();
        } else {
            ++i;
        }
    }
}

std::wstring clip_path_of(const std::string& name)
{
    std::wstring rel(name.begin(), name.end());
    for (wchar_t& ch : rel)
        if (ch == L'/')
            ch = L'\\';
    return g.poses_dir + rel + L".vian";
}

std::shared_ptr<const Clip> get_clip(const std::string& name, std::string& err)
{
    if (auto it = g.clips.find(name); it != g.clips.end())
        return it->second;
    auto c = std::make_shared<Clip>();
    const std::wstring path = clip_path_of(name);
    err.clear();
    if (c->load(path.c_str(), err)) {
        g.clips[name] = c;
        return c;
    }
    return nullptr;
}

Slot* slot_of(const uint8_t handle[16])
{
    for (Slot& sl : g.slots) {
        Active* a = sl.cur.load(std::memory_order_acquire);
        if (a && std::memcmp(a->handle, handle, 16) == 0)
            return &sl;
    }
    return nullptr;
}

Slot* play(const std::string& clip_name, const uint8_t handle[16], bool from_loop, float blend_override, float rate_override)
{
    if (!vktrace::valid_clip_name(clip_name)) {
        plog(VISE_LOG_WARN, "vi-katana: bad clip name");
        return nullptr;
    }
    std::string err;
    std::shared_ptr<const Clip> clip = get_clip(clip_name, err);
    if (!clip) {
        plog(VISE_LOG_WARN, "vi-katana: %s: %s", clip_name.c_str(), err.c_str());
        status(std::string(R"({"cmd":"prepared","ok":"0","ped":")") + hex_of(handle) + R"(","clip":")" + clip_name + R"("})");
        return nullptr;
    }
    void* ped = seh_handle_to_entity(g.handle_to_entity, handle);
    void* state = ped ? seh_ped_skeleton(g.ped_skeleton, ped) : nullptr;
    if (!is_valid_ptr(state)) {
        status(std::string(R"({"cmd":"prepared","ok":"0","reason":"no_skel","ped":")") + hex_of(handle) + R"(","clip":")" + clip_name + R"("})");
        return nullptr;
    }
    Slot* sl = slot_of(handle);
    if (!sl) {
        for (Slot& candidate : g.slots) {
            if (!candidate.cur.load(std::memory_order_acquire)) {
                sl = &candidate;
                break;
            }
        }
    }
    if (!sl) {
        status(std::string(R"({"cmd":"prepared","ok":"0","reason":"full","ped":")") + hex_of(handle) + R"(","clip":")" + clip_name + R"("})");
        return nullptr;
    }
    auto* a = new Active();
    a->clip_ref = clip;
    a->clip = clip.get();
    a->clip_name = clip_name;
    std::memcpy(a->handle, handle, 16);
    a->ped = ped;
    a->state = state;
    a->skel_root_bone = seh_bone_index(g.bone_index, ped, joaat("SKEL_ROOT"));
    a->rb_arm[0] = seh_bone_index(g.bone_index, ped, joaat("RB_L_ArmRoll"));
    a->rb_arm[1] = seh_bone_index(g.bone_index, ped, joaat("RB_R_ArmRoll"));
    a->rb_fore[0] = seh_bone_index(g.bone_index, ped, joaat("RB_L_ForeArmRoll"));
    a->rb_fore[1] = seh_bone_index(g.bone_index, ped, joaat("RB_R_ForeArmRoll"));
    a->entry_bone.resize(clip->entries.size());
    int found = 0;
    for (size_t e = 0; e < clip->entries.size(); ++e) {
        int b = seh_bone_index(g.bone_index, ped, clip->entries[e].tag);
        if (b < 0 && clip->entries[e].alt_tag)
            b = seh_bone_index(g.bone_index, ped, clip->entries[e].alt_tag);
        a->entry_bone[e] = b;
        if (b >= 0)
            ++found;
    }
    const double now = anim_now_s();
    a->t_created = now;
    a->t_start = now - (from_loop ? clip->intro_duration() : 0.0);
    if (blend_override > 0.0f)
        a->blend_in = std::fmax(0.02f, std::fmin(1.0f, blend_override));
    if (rate_override > 0.0f)
        a->rate.store(std::fmax(0.25f, std::fmin(3.0f, rate_override)), std::memory_order_relaxed);
    Active* old = sl->cur.load(std::memory_order_acquire);
    if (old) {
        if (old->state == state && old->prep.load(std::memory_order_acquire) == 1) {
            std::unique_lock lock(old->mtx);
            if (prepare_from_cached(*a, *old))
                a->prep.store(1, std::memory_order_release);
        }
        a->blend_in = blend_override > 0.0f ? std::fmax(0.02f, std::fmin(1.0f, blend_override)) : kBlendSwitch;
        if (old->t_stop.load() == 0)
            old->t_stop.store(now + kBlendSwitch, std::memory_order_release);
    }
    Active* replaced_prev = nullptr;
    {
        std::unique_lock lock(sl->frame_mtx);
        if (old)
            replaced_prev = sl->prev.exchange(old, std::memory_order_acq_rel);
        sl->last_frame = nullptr;
        sl->last_ch_idx = -1;
        sl->cur.store(a, std::memory_order_release);
    }
    if (replaced_prev)
        retire(replaced_prev);
    const int index = static_cast<int>(sl - g.slots);
    if (index + 1 > g.slot_hi.load(std::memory_order_relaxed))
        g.slot_hi.store(index + 1, std::memory_order_release);
    plog(VISE_LOG_INFO, "vi-katana: play %s (%u frames, %d of %zu bones found)", clip_name.c_str(), clip->frames, found,
         clip->entries.size());
    return sl;
}

void stop_slot(Slot& sl)
{
    Active* a = sl.cur.load(std::memory_order_acquire);
    if (a && a->t_stop.load() == 0) {
        a->t_stop.store(anim_now_s(), std::memory_order_release);
        a->t_stop_wall.store(now_s(), std::memory_order_release);
    }
}

// ---- blade trace: arming + per-tick trace --------------------------------------------------------

void clear_trace(Slot* sl)
{
    if (!sl)
        return;
    g.trace[sl - g.slots] = TraceSlot{};
}

void arm_trace(Slot* sl, std::string_view json)
{
    if (!sl)
        return;
    TraceSlot& ts = g.trace[sl - g.slots];
    ts = TraceSlot{};
    const std::string tr = json_str(json, "trace");
    uint8_t propb[16];
    if (tr.empty() || !parse_handle(json_str(json, "prop"), propb))
        return;
    if (!vktrace::parse_windows(tr, ts.win))
        return;
    std::vector<vktrace::V3f> local;
    const std::string tsamples = json_str(json, "trace_samples");
    if (tsamples.empty()) {
        vktrace::default_samples(local); // older controller: keep built-in katana edge
    } else if (!vktrace::parse_samples(tsamples, local)) {
        plog(VISE_LOG_WARN, "vi-katana: trace not armed: invalid trace_samples");
        return;
    }
    ts.samples.resize(local.size());
    for (size_t i = 0; i < local.size(); ++i)
        ts.samples[i] = vise::Vec3{local[i].x, local[i].y, local[i].z};
    std::memcpy(ts.prop, propb, 16);
    ts.has_prop = true;
    ts.clip = json_str(json, "clip");
    ts.swing = json_str(json, "swing");
    ts.gore = json_str(json, "gore") != "0";
    ts.power = json_str(json, "power") == "1";
    plog(VISE_LOG_INFO, "vi-katana: trace armed %s swing=%s (%zu sample(s), %zu interval(s), gore=%d power=%d)",
         ts.clip.c_str(), ts.swing.c_str(), ts.samples.size(), ts.win.size(), ts.gore ? 1 : 0, ts.power ? 1 : 0);
}

bool native_push_ptr(vise::NativeCall& c, const void* p)
{
    if (c.ctx.arg_count >= VISE_NATIVE_MAX_ARGS)
        return false;
    c.ctx.args[c.ctx.arg_count++] = static_cast<uint64_t>(reinterpret_cast<uintptr_t>(p));
    return true;
}

void trace_emit(TraceSlot& ts, const Active* a, int sample, const char* kind, const vise::NativeHandle& ent,
                const TraceVec3& p, const TraceVec3& n, float speed, float u)
{
    char enthex[33]{};
    if (ent.valid()) {
        static const char* digits = "0123456789abcdef";
        const uint8_t* b = reinterpret_cast<const uint8_t*>(&ent);
        for (int i = 0; i < 16; ++i) {
            enthex[2 * i] = digits[b[i] >> 4];
            enthex[2 * i + 1] = digits[b[i] & 15];
        }
    }
    char buf[640];
    std::snprintf(buf, sizeof(buf),
                  R"({"cmd":"hit","swing":"%s","clip":"%s","kind":"%s","entity":"%s","x":%.3f,"y":%.3f,"z":%.3f,"nx":%.3f,"ny":%.3f,"nz":%.3f,"sample":%d,"u":%.4f,"speed":%.1f,"power":%d})",
                  ts.swing.c_str(), a->clip_name.c_str(), kind, enthex, p.x, p.y, p.z, n.x, n.y, n.z, sample, u, speed,
                  ts.power ? 1 : 0);
    g.host.emit_event("vi_katana:trace_hit", buf, VISE_EVENT_EMIT_NONE);
}

void push_stagger(const vise::NativeHandle& ent, const vktrace::V3f& from3, const vktrace::V3f& to3, float speed, bool power)
{
    if (!g.host.has_natives())
        return;
    // Apply a short knockback along the blade sweep direction. The controller's
    // `hit_ragdoll` pref owns the scripted ragdoll (`PED::_REQUEST_RAGDOLL_FOR_PED`),
    // and its `hit_reaction` pref plays the hit-react clip; this shove is always on.
    vktrace::V3f dir;
    if (!vktrace::vnorm(vktrace::vsub(to3, from3), dir))
        return;
    const float v = vktrace::knockback_speed(speed, power);
    vise::NativeCall c;
    c.push_handle(ent);
    c.push_vec3(vise::Vec3{dir.x * v, dir.y * v, vktrace::knockback_up(speed, power)});
    g.host.invoke_native(kNatSetEntityVelocity, c);
}

void arm_dismember(const TraceSlot& ts, float speed)
{
    if (!ts.gore)
        return;
    g.dismember_chance.store(vktrace::dismember_chance(speed, ts.power), std::memory_order_relaxed);
    g.dismember_until_ms.store(GetTickCount64() + 500, std::memory_order_relaxed);
    g.dismember_rolls.store(0, std::memory_order_relaxed);
    g.dismember_armed.store(1, std::memory_order_release);
}

float on_dismember_chance(const void* context, const void* weapon_key, float incoming)
{
    if (g.dismember_armed.load(std::memory_order_acquire) != 0 &&
        GetTickCount64() <= g.dismember_until_ms.load(std::memory_order_relaxed)) {
        const uint32_t key = weapon_key ? *reinterpret_cast<const uint32_t*>(weapon_key) : 0u;
        if (key != 0u) {
            const float chance = g.dismember_chance.load(std::memory_order_relaxed);
            g.dismember_rolls.fetch_add(1, std::memory_order_relaxed);
            plog(VISE_LOG_INFO, "vi-katana: dismember roll chance=%.2f incoming=%.0f", chance, incoming);
            return chance;
        }
    }
    return g.dismember_original ? g.dismember_original(context, weapon_key, incoming) : 0.0f;
}

void trace_debug_emit(const TraceSlot& ts, const Active* a, float u, const std::vector<vise::Vec3>& cur,
                      const std::vector<vise::Vec3>& prev, bool has_prev)
{
    if (cur.empty())
        return;
    char num[32];
    std::string s;
    s.reserve(96 + cur.size() * 36);
    s += R"({"cmd":"debug","swing":")";
    s += ts.swing;
    s += R"(","clip":")";
    s += a->clip_name;
    s += R"(","u":)";
    std::snprintf(num, sizeof(num), "%.4f", u);
    s += num;
    s += R"(,"has_prev":)";
    s += has_prev ? "true" : "false";
    const auto coord = [](const vise::Vec3& v, int j) { return j == 0 ? v.x : (j == 1 ? v.y : v.z); };
    s += R"(,"prev":[)";
    for (size_t i = 0; i < cur.size(); ++i) {
        const vise::Vec3& p = i < prev.size() ? prev[i] : cur[i];
        if (i)
            s += ',';
        for (int j = 0; j < 3; ++j) {
            if (j)
                s += ',';
            std::snprintf(num, sizeof(num), "%.4f", coord(p, j));
            s += num;
        }
    }
    s += R"(],"cur":[)";
    for (size_t i = 0; i < cur.size(); ++i) {
        if (i)
            s += ',';
        for (int j = 0; j < 3; ++j) {
            if (j)
                s += ',';
            std::snprintf(num, sizeof(num), "%.4f", coord(cur[i], j));
            s += num;
        }
    }
    s += "]}";
    g.host.emit_event("vi_katana:trace_debug", std::string_view(s), VISE_EVENT_EMIT_NONE);
}

void tick_trace(Slot& sl, int index)
{
    TraceSlot& ts = g.trace[index];
    Active* a = sl.cur.load(std::memory_order_acquire);
    const auto reset_run = [&ts]() {
        ts.in_window = false;
        ts.prev_valid = false;
        ts.last_wall = 0.0;
    };
    if (ts.win.empty() || !ts.has_prop || !a || !a->clip) {
        reset_run();
        return;
    }
    if (a->t_stop.load(std::memory_order_acquire) > 0.0 || a->finished.load(std::memory_order_acquire) ||
        a->prep.load(std::memory_order_acquire) != 1) {
        reset_run();
        return;
    }
    const size_t sample_count = ts.samples.size();
    if (sample_count == 0) {
        reset_run();
        return;
    }
    if (!g.host.has_natives())
        return;
    const float fps = a->clip->fps > 0.0f ? a->clip->fps : 30.0f;
    const float clip_t = static_cast<float>(std::fmax(0.0, a->anim_t_pub.load(std::memory_order_relaxed)));
    const float u = vktrace::clip_progress(clip_t, a->clip->frames, fps);
    if (!vktrace::window_active(ts.win, u)) {
        reset_run();
        return;
    }
    if (!ts.in_window) {
        ts.in_window = true;
        ts.prev_valid = false;
        ts.hit_keys.clear();
        ts.events = 0;
        ts.probes = 0;
        ts.hits = 0;
        ts.windows++;
    }
    vise::NativeHandle prop{}; std::memcpy(&prop, ts.prop, 16);
    vise::NativeHandle self{}; std::memcpy(&self, a->handle, 16);
    {
        // the prop can be deleted (weapon swap, cleanup) while a clip is still blending out:
        // never query the transform of a dead entity handle
        vise::NativeCall ec;
        ec.push_handle(prop);
        if (g.host.invoke_native(kNatDoesEntityExist, ec) != VISE_OK || !ec.return_bool(0)) {
            ts.prev_valid = false;
            return;
        }
    }
    std::vector<vise::Vec3> cur(sample_count);
    for (size_t i = 0; i < sample_count; ++i) {
        vise::NativeCall c;
        c.push_handle(prop);
        c.push_vec3(ts.samples[i]);
        if (g.host.invoke_native(kNatGetOffsetFromEntityInWorld, c) != VISE_OK) {
            ts.prev_valid = false;
            return;
        }
        cur[i] = c.return_vec3();
        if (!std::isfinite(cur[i].x) || !std::isfinite(cur[i].y) || !std::isfinite(cur[i].z)) {
            ts.prev_valid = false;
            return;
        }
    }
    // Three non-collinear prop anchors (origin, +X, +Y; metres in prop space) give the rigid
    // frame of the prop this tick so consecutive ticks can be swept along the true rotation arc.
    static constexpr float kAnchors[3][3] = {{0.0f, 0.0f, 0.0f}, {0.25f, 0.0f, 0.0f}, {0.0f, 0.25f, 0.0f}};
    vise::Vec3 cur_anchor[3];
    for (int k = 0; k < 3; ++k) {
        vise::NativeCall c;
        c.push_handle(prop);
        c.push_vec3(vise::Vec3{kAnchors[k][0], kAnchors[k][1], kAnchors[k][2]});
        if (g.host.invoke_native(kNatGetOffsetFromEntityInWorld, c) != VISE_OK) {
            ts.prev_valid = false;
            return;
        }
        cur_anchor[k] = c.return_vec3();
        if (!std::isfinite(cur_anchor[k].x) || !std::isfinite(cur_anchor[k].y) || !std::isfinite(cur_anchor[k].z)) {
            ts.prev_valid = false;
            return;
        }
    }
    const double now = now_s();
    if (!ts.prev_valid) {
        // first tick inside a window only seeds the previous blade pose (never sweep from stale data)
        ts.prev = cur;
        for (int k = 0; k < 3; ++k)
            ts.prev_anchor[k] = cur_anchor[k];
        ts.prev_valid = true;
        ts.last_wall = now;
        trace_debug_emit(ts, a, u, cur, ts.prev, false);
        return;
    }
    const double dt_wall = ts.last_wall > 0.0 ? now - ts.last_wall : 0.016;
    ts.last_wall = now;
    trace_debug_emit(ts, a, u, cur, ts.prev, true);
    const auto v3 = [](const vise::Vec3& v) { return vktrace::V3f{v.x, v.y, v.z}; };
    const vktrace::RigidFrame fp =
        vktrace::frame_from_anchors(v3(ts.prev_anchor[0]), v3(ts.prev_anchor[1]), v3(ts.prev_anchor[2]));
    const vktrace::RigidFrame fc = vktrace::frame_from_anchors(v3(cur_anchor[0]), v3(cur_anchor[1]), v3(cur_anchor[2]));
    const vktrace::ArcSweep arc = vktrace::arc_between(fp, fc);
    const int steps = arc.steps; // 1 for small rotations, up to kArcMaxSteps on fast ticks

    std::vector<vise::Vec3> p0s = ts.prev;
    ts.prev = cur;
    for (int k = 0; k < 3; ++k)
        ts.prev_anchor[k] = cur_anchor[k];

    const auto sweep_segment = [&](const vktrace::V3f& from3, const vktrace::V3f& to3, int sample, float speed) -> bool {
        const float dx = to3.x - from3.x, dy = to3.y - from3.y, dz = to3.z - from3.z;
        const float len = std::sqrt(dx * dx + dy * dy + dz * dz);
        if (!(len > 0.0001f))
            return true;
        if (ts.events >= kTraceMaxEventsPerWindow)
            return false;
        vise::NativeCall sc;
        sc.push_vec3(vise::Vec3{from3.x, from3.y, from3.z});
        sc.push_vec3(vise::Vec3{to3.x, to3.y, to3.z});
        sc.push_i32(-1);      // collision flags: all (VISE sdk World::raycast default)
        sc.push_handle(self); // ignore the swinging ped
        sc.push_i32(4);       // options (VISE sdk World::raycast default)
        ts.probes++;
        if (g.host.invoke_native(kNatStartSyncLosProbe, sc) != VISE_OK) {
            if (!g.trace_warned) {
                g.trace_warned = true;
                plog(VISE_LOG_WARN, "vi-katana: blade trace: shape test start failed");
            }
            return true;
        }
        const int32_t shape = sc.return_i32(0);
        if (shape == 0)
            return true;
        int32_t hit = 0;
        TraceVec3 coords{}, normal{};
        vise::NativeHandle ent{};
        vise::NativeCall rc;
        rc.push_i32(shape);
        native_push_ptr(rc, &hit);
        native_push_ptr(rc, &coords);
        native_push_ptr(rc, &normal);
        native_push_ptr(rc, &ent);
        rc.push_bool(false);
        if (g.host.invoke_native(kNatGetShapeTestResult, rc) != VISE_OK)
            return true;
        if (rc.return_u32(0) != 2u || hit == 0)
            return true;
        if (ent.valid() && (ent == self || ent == prop))
            return true;
        std::string key;
        if (ent.valid()) {
            key.assign(reinterpret_cast<const char*>(&ent), 16);
        } else {
            char kb[64];
            std::snprintf(kb, sizeof(kb), "w%.1f,%.1f,%.1f", coords.x * 2.0f, coords.y * 2.0f, coords.z * 2.0f);
            key = kb;
        }
        bool seen = false;
        for (const auto& k : ts.hit_keys)
            if (k == key) {
                seen = true;
                break;
            }
        if (seen)
            return true;
        const char* kind = "world";
        uint32_t et = 0;
        if (ent.valid()) {
            vise::NativeCall tc;
            tc.push_handle(ent);
            if (g.host.invoke_native(kNatGetEntityType, tc) == VISE_OK)
                et = tc.return_u32(0);
            kind = et == 1 ? "ped" : et == 2 ? "vehicle" : "object";
            if (et == 1 || et == 2) {
                vise::NativeCall dc;
                dc.push_handle(ent);
                if (g.host.invoke_native(kNatIsEntityDead, dc) == VISE_OK && dc.return_bool(0)) {
                    ts.hit_keys.push_back(key); // ignore corpses for the rest of this window
                    return true;
                }
            }
        }
        ts.hit_keys.push_back(key);
        ts.hits++;
        ts.events++;
        const bool is_ped = kind[0] == 'p' && kind[1] == 'e' && kind[2] == 'd';
        const bool power = ts.power;
        if (is_ped) {
            // arm dismemberment + impulse before the synchronous trace_hit event: the
            // controller's APPLY_DAMAGE_TO_PED runs inside trace_emit and the engine
            // roll (if the hit reaches the weapon-hit response) happens right there.
            push_stagger(ent, from3, to3, speed, power);
            arm_dismember(ts, speed);
        }
        trace_emit(ts, a, sample, kind, ent, coords, normal, speed, u);
        return ts.events < kTraceMaxEventsPerWindow;
    };

    bool keep_going = true;
    for (size_t i = 0; i < sample_count && keep_going; ++i) {
        const vise::Vec3 p0 = p0s[i];
        const vise::Vec3 p1 = cur[i];
        const float fdx = p1.x - p0.x, fdy = p1.y - p0.y, fdz = p1.z - p0.z;
        const float full_len = std::sqrt(fdx * fdx + fdy * fdy + fdz * fdz);
        if (!(full_len > 0.0001f))
            continue;
        const float speed = static_cast<float>(full_len / std::fmax(0.004, dt_wall));
        const vktrace::V3f prev3 = v3(p0), cur3 = v3(p1);
        vktrace::V3f seg_a = prev3;
        for (int k = 1; k <= steps; ++k) {
            const float s = static_cast<float>(k) / static_cast<float>(steps);
            const vktrace::V3f seg_b = (k == steps) ? cur3 : vktrace::arc_point(arc, prev3, s);
            if (!sweep_segment(seg_a, seg_b, static_cast<int>(i), speed)) {
                keep_going = false;
                break;
            }
            seg_a = seg_b;
        }
    }
}

void VISE_CALL on_event(void*, vise_str_view_t, vise_str_view_t payload)
{
    const std::string_view json(payload.data ? payload.data : "", payload.len);
    const std::string cmd = json_str(json, "cmd");
    if (cmd == "hello") {
        status(R"({"cmd":"ready","version":"1.5.0","trace":"1","trace_samples":"1","api":"2"})");
        return;
    }
    if (cmd == "play") {
        uint8_t handle[16];
        if (parse_handle(json_str(json, "ped"), handle)) {
            const std::string bs = json_str(json, "blend");
            const std::string rs = json_str(json, "rate");
            Slot* sl = play(json_str(json, "clip"), handle, json_str(json, "loop") == "1",
                            bs.empty() ? 0.0f : std::strtof(bs.c_str(), nullptr),
                            rs.empty() ? 0.0f : std::strtof(rs.c_str(), nullptr));
            arm_trace(sl, json);
        }
        return;
    }
    if (cmd == "rate") {
        uint8_t handle[16];
        if (parse_handle(json_str(json, "ped"), handle)) {
            if (Slot* sl = slot_of(handle)) {
                if (Active* cur = sl->cur.load(std::memory_order_acquire)) {
                    const float r = std::strtof(json_str(json, "rate").c_str(), nullptr);
                    if (r > 0.0f && r == r)
                        cur->rate.store(std::fmax(0.25f, std::fmin(3.0f, r)), std::memory_order_relaxed);
                }
            }
        }
        return;
    }
    if (cmd == "stop") {
        uint8_t handle[16];
        if (parse_handle(json_str(json, "ped"), handle)) {
            if (Slot* sl = slot_of(handle)) {
                stop_slot(*sl);
                clear_trace(sl);
            }
        } else {
            for (Slot& sl : g.slots) {
                stop_slot(sl);
                clear_trace(&sl);
            }
        }
        return;
    }
    if (cmd == "slowmo") {
        if (json_str(json, "active") == "1") {
            float scale = std::strtof(json_str(json, "scale").c_str(), nullptr);
            if (!(scale >= 0.05f && scale <= 1.0f))
                scale = 0.05f;
            float dur = std::strtof(json_str(json, "duration").c_str(), nullptr);
            if (!(dur > 0.0f && dur <= 8.0f))
                dur = 3.0f;
            g.slowmo_scale.store(scale, std::memory_order_relaxed);
            g.slowmo_until_ms.store(GetTickCount64() + static_cast<uint64_t>(dur * 1000.0f), std::memory_order_relaxed);
            g.slowmo_want.store(1, std::memory_order_release);
        } else {
            g.slowmo_want.store(0, std::memory_order_release);
            g.slowmo_until_ms.store(0, std::memory_order_relaxed);
        }
        return;
    }
}

void tick_slot(Slot& sl, int index)
{
    const double anow = anim_now_s();
    const double wnow = now_s();
    Active* prev = sl.prev.load(std::memory_order_acquire);
    if (prev && (prev->finished.load() || (prev->t_stop.load() > 0 && anow - prev->t_stop.load() > 2.0) ||
                 (prev->t_stop_wall.load() > 0 && wnow - prev->t_stop_wall.load() > 1.5)))
        retire(sl.prev.exchange(nullptr, std::memory_order_acq_rel));
    Active* a = sl.cur.load(std::memory_order_acquire);
    if (!a)
        return;
    if (a->finished.load(std::memory_order_acquire) || (a->t_stop.load() > 0 && anow - a->t_stop.load() > 2.0) ||
        (a->t_stop_wall.load() > 0 && wnow - a->t_stop_wall.load() > 1.5)) {
        retire_slot(sl);
        return;
    }
    void* ped = seh_handle_to_entity(g.handle_to_entity, a->handle);
    void* st = ped ? seh_ped_skeleton(g.ped_skeleton, ped) : nullptr;
    if (st != a->state) {
        const bool stopping = a->t_stop.load(std::memory_order_acquire) > 0;
        if (!stopping && is_valid_ptr(ped) && is_valid_ptr(st) && a->clip_ref) {
            auto* nb = new Active();
            nb->clip_ref = a->clip_ref;
            nb->clip = a->clip;
            nb->clip_name = a->clip_name;
            std::memcpy(nb->handle, a->handle, 16);
            nb->ped = ped;
            nb->state = st;
            nb->skel_root_bone = seh_bone_index(g.bone_index, ped, joaat("SKEL_ROOT"));
            nb->rb_arm[0] = seh_bone_index(g.bone_index, ped, joaat("RB_L_ArmRoll"));
            nb->rb_arm[1] = seh_bone_index(g.bone_index, ped, joaat("RB_R_ArmRoll"));
            nb->rb_fore[0] = seh_bone_index(g.bone_index, ped, joaat("RB_L_ForeArmRoll"));
            nb->rb_fore[1] = seh_bone_index(g.bone_index, ped, joaat("RB_R_ForeArmRoll"));
            nb->entry_bone.resize(nb->clip->entries.size());
            for (size_t e = 0; e < nb->clip->entries.size(); ++e) {
                int b = seh_bone_index(g.bone_index, ped, nb->clip->entries[e].tag);
                if (b < 0 && nb->clip->entries[e].alt_tag)
                    b = seh_bone_index(g.bone_index, ped, nb->clip->entries[e].alt_tag);
                nb->entry_bone[e] = b;
            }
            nb->t_start = a->t_start;
            nb->t_created = anow;
            nb->blend_in = 0.08f;
            nb->rate.store(a->rate.load(std::memory_order_relaxed), std::memory_order_relaxed);
            {
                std::unique_lock lock(sl.frame_mtx);
                sl.last_frame = nullptr;
                sl.last_ch_idx = -1;
            }
            retire(sl.prev.exchange(nullptr, std::memory_order_acq_rel));
            retire(sl.cur.exchange(nb, std::memory_order_acq_rel));
            return;
        }
        retire_slot(sl);
        return;
    }
    const int pv = a->prep.load(std::memory_order_acquire);
    if (!a->reported.load() && (a->calls.load() > 0 || a->cloth_calls.load() > 0 || a->expr_calls.load() > 0 || anow - a->t_created > 1.5)) {
        std::unique_lock lock(a->mtx, std::try_to_lock);
        if (lock.owns_lock() && pv != 0) {
            a->reported.store(true, std::memory_order_release);
            if (pv != 1)
                plog(VISE_LOG_WARN, "vi-katana: %s: %s", a->clip_name.c_str(), a->note.c_str());
            else
                plog(VISE_LOG_INFO, "vi-katana: slot %d: %s", index, a->note.c_str());
            status(std::string(R"({"cmd":"prepared","ok":")") + (pv == 1 ? "1" : "0") + R"(","ped":")" + hex_of(a->handle) +
                   R"(","clip":")" + a->clip_name + R"("})");
        } else if (anow - a->t_created > 1.5 && a->calls.load() == 0 && pv == 0) {
            a->reported.store(true, std::memory_order_release);
            plog(VISE_LOG_WARN, "vi-katana: slot %d: the pose pass never ran for this skeleton", index);
            status(std::string(R"({"cmd":"prepared","ok":"0","reason":"no_pass","ped":")") + hex_of(a->handle) +
                   R"(","clip":")" + a->clip_name + R"("})");
        }
    }
}

void motion_warn_native(vise_status_t st)
{
    if (!g.motion_warned) {
        g.motion_warned = true;
        plog(VISE_LOG_WARN, "vi-katana: root motion paused: native invoke failed (status %d)", static_cast<int>(st));
    }
}

vise::NativeHandle handle_of(const uint8_t bytes[16])
{
    vise::NativeHandle nh{};
    std::memcpy(&nh, bytes, 16);
    return nh;
}

// Advances the ped capsule by the current clip's v4 root-motion curve on the script tick thread.
// Uses the pose clock (anim_t_pub) so playback rate, slow-mo and clip switches match the pose; the
// curve is in clip model space (x right, y forward) and projected onto the ped facing captured at
// clip start. Writes coords incrementally so game movement/teleports compose instead of snapping,
// and holds (never moves) while the clip is stopping, the ped is dead, or the ped is in a vehicle.
void tick_root_motion(Slot& sl)
{
    Active* a = sl.cur.load(std::memory_order_acquire);
    if (!a)
        return;
    const Clip* clip = a->clip;
    if (!clip || !clip->has_root_motion())
        return;
    if (a->t_stop.load(std::memory_order_acquire) > 0.0 || a->finished.load(std::memory_order_acquire))
        return;
    if (a->prep.load(std::memory_order_acquire) != 1) // rt.scale ready, pose clock running
        return;
    if (!g.host)
        return;
    const float clip_t = static_cast<float>(std::fmax(0.0, a->anim_t_pub.load(std::memory_order_relaxed)));
    float lx = 0.0f, ly = 0.0f;
    clip->sample_root(clip_t, lx, ly);
    const float scale = a->rt.scale > 0.0f ? a->rt.scale : 1.0f;
    const float tx = lx * scale, ty = ly * scale;
    auto hold = [&]() {
        a->motion_applied_x = tx;
        a->motion_applied_y = ty;
    };
    const vise::NativeHandle ph = handle_of(a->handle);
    {
        vise::NativeCall c;
        c.push_handle(ph);
        const vise_status_t st = g.host.invoke_native(kNatDoesEntityExist, c);
        if (st != VISE_OK) {
            motion_warn_native(st);
            return;
        }
        if (!c.return_bool(0)) {
            hold();
            return;
        }
    }
    {
        vise::NativeCall d;
        d.push_handle(ph);
        const vise_status_t st = g.host.invoke_native(kNatIsEntityDead, d);
        if (st != VISE_OK) {
            motion_warn_native(st);
            return;
        }
        if (d.return_bool(0)) {
            hold();
            return;
        }
        vise::NativeCall v;
        v.push_handle(ph);
        v.push_bool(false);
        if (g.host.invoke_native(kNatIsPedInAnyVehicle, v) == VISE_OK && v.return_bool(0)) {
            hold();
            return;
        }
    }
    if (!a->motion_started) {
        vise::NativeCall f;
        f.push_handle(ph);
        const vise_status_t st = g.host.invoke_native(kNatGetEntityForward, f);
        if (st != VISE_OK) {
            motion_warn_native(st);
            return;
        }
        const vise::Vec3 fw = f.return_vec3();
        const float fl = std::hypot(fw.x, fw.y);
        if (!(fl > 0.25f) || !std::isfinite(fl))
            return; // wait for a valid horizontal facing without losing early curve travel
        const float fx = fw.x / fl, fy = fw.y / fl;
        a->motion_fx = fx;
        a->motion_fy = fy;
        a->motion_rx = fy; // right = forward rotated -90 deg (forward +Y -> right +X)
        a->motion_ry = -fx;
        a->motion_started = true;
    }
    float dlx = tx - a->motion_applied_x;
    float dly = ty - a->motion_applied_y;
    const float dl = std::hypot(dlx, dly);
    if (!(dl > 1e-5f))
        return;
    constexpr float kMaxStep = 0.60f; // metres per tick; guards glitches only (fast clips step ~0.25)
    if (dl > kMaxStep) {
        const float k = kMaxStep / dl;
        dlx *= k;
        dly *= k;
    }
    const float wx = a->motion_rx * dlx + a->motion_fx * dly;
    const float wy = a->motion_ry * dlx + a->motion_fy * dly;
    float cx = 0.0f, cy = 0.0f, cz = 0.0f;
    {
        vise::NativeCall c;
        c.push_handle(ph);
        c.push_bool(true);
        const vise_status_t st = g.host.invoke_native(kNatGetEntityCoords, c);
        if (st != VISE_OK) {
            motion_warn_native(st);
            return;
        }
        const vise::Vec3 p = c.return_vec3();
        if (!std::isfinite(p.x) || !std::isfinite(p.y) || !std::isfinite(p.z))
            return;
        cx = p.x;
        cy = p.y;
        cz = p.z;
    }
    if (!a->motion_ground_ref) {
        a->motion_base_z = cz;
        a->motion_ground_ref = true;
        vise::NativeCall h;
        h.push_handle(ph);
        h.push_bool(true);
        if (g.host.invoke_native(kNatGetEntityHeightAboveGround, h) == VISE_OK) {
            const float hh = h.return_f32(0);
            if (std::isfinite(hh)) {
                a->motion_base_h = hh;
                a->motion_has_height = true;
            }
        }
    }
    // Repeated SET_ENTITY_COORDS_NO_OFFSET writes must not ratchet the capsule
    // downward: never target below the start z.
    float target_z = cz;
    bool clamped = false;
    if (target_z < a->motion_base_z) {
        target_z = a->motion_base_z;
        clamped = true;
    }
    const float world_x = cx + wx;
    const float world_y = cy + wy;
    const auto write_coords = [&](float z) -> bool {
        vise::NativeCall c;
        c.push_handle(ph);
        c.push_vec3(vise::Vec3{world_x, world_y, z});
        c.push_bool(false);
        c.push_bool(false);
        c.push_bool(false);
        c.push_f32(0.0f);
        const vise_status_t st = g.host.invoke_native(kNatSetEntityCoordsNoOffset, c);
        if (st != VISE_OK) {
            motion_warn_native(st);
            return false;
        }
        return true;
    };
    if (!write_coords(target_z))
        return;
    // Rising terrain (or a small engine nudge into the ground) shows up as less
    // height above ground than at clip start; lift the capsule by that delta.
    if (a->motion_has_height && !clamped) {
        vise::NativeCall h;
        h.push_handle(ph);
        h.push_bool(true);
        if (g.host.invoke_native(kNatGetEntityHeightAboveGround, h) == VISE_OK) {
            const float hh = h.return_f32(0);
            if (std::isfinite(hh) && hh < a->motion_base_h - 0.002f) {
                const float lift = std::fmin(0.5f, a->motion_base_h - hh);
                if (!write_coords(target_z + lift))
                    return;
            }
        }
    }
    a->motion_applied_x += dlx;
    a->motion_applied_y += dly;
}

bool set_time_scale_native(float scale)
{
    if (!g.host.has_natives())
        return false;
    vise::NativeCall nc;
    nc.push_f32(scale);
    return g.host.invoke_native(kNatSetTimeScale, nc) == VISE_OK;
}

float get_time_scale_native()
{
    if (!g.host.has_natives())
        return 1.0f;
    vise::NativeCall nc;
    if (g.host.invoke_native(kNatGetScriptTimeScale, nc) != VISE_OK)
        return 1.0f;
    const float v = nc.return_f32();
    return (v >= 0.05f && v <= 1.0f) ? v : 1.0f;
}

void tick_focus_slowmo()
{
    const uint64_t now = GetTickCount64();
    bool want = g.slowmo_want.load(std::memory_order_acquire) != 0;
    if (want && now >= g.slowmo_until_ms.load(std::memory_order_relaxed)) {
        g.slowmo_want.store(0, std::memory_order_release);
        want = false;
    }
    if (want) {
        const float scale = std::clamp(g.slowmo_scale.load(std::memory_order_relaxed), 0.05f, 1.0f);
        if (!g.slowmo_applied) {
            if (!g.slowmo.ensure_installed(g.base, g.image_size)) {
                if (!g.slowmo_warned) {
                    g.slowmo_warned = true;
                    plog(VISE_LOG_WARN,
                         "vi-katana: focus slow-mo unavailable (physics hooks conflict or unsupported build); world not slowed");
                }
                g.slowmo_want.store(0, std::memory_order_release);
                return;
            }
            const float prev = get_time_scale_native();
            if (!set_time_scale_native(scale)) {
                if (!g.slowmo_warned) {
                    g.slowmo_warned = true;
                    plog(VISE_LOG_WARN, "vi-katana: focus slow-mo native unavailable; world not slowed");
                }
                g.slowmo_want.store(0, std::memory_order_release);
                return;
            }
            g.slowmo_prev_scale = prev;
            g.slowmo_applied = true;
            g.slowmo_next_apply_ms = now + 100u;
            plog(VISE_LOG_INFO, "vi-katana: focus slow-mo start scale=%.2f", scale);
        }
        if (!g.slowmo.update(true, scale)) {
            g.slowmo.deactivate();
            (void)set_time_scale_native(g.slowmo_prev_scale);
            g.slowmo_applied = false;
            g.slowmo_want.store(0, std::memory_order_release);
            if (!g.slowmo_warned) {
                g.slowmo_warned = true;
                plog(VISE_LOG_WARN, "vi-katana: focus slow-mo compensation unavailable; world not slowed");
            }
            return;
        }
        if (now >= g.slowmo_next_apply_ms) {
            (void)set_time_scale_native(scale);
            g.slowmo_next_apply_ms = now + 100u;
        }
    } else if (g.slowmo_applied) {
        g.slowmo.deactivate();
        (void)set_time_scale_native(g.slowmo_prev_scale);
        g.slowmo_applied = false;
        plog(VISE_LOG_INFO, "vi-katana: focus slow-mo end (restored scale=%.2f)", g.slowmo_prev_scale);
    }
}

void VISE_CALL on_tick(void*, double)
{
    int new_hi = 0;
    for (int i = 0; i < kSlots; ++i) {
        tick_slot(g.slots[i], i);
        tick_root_motion(g.slots[i]);
        tick_trace(g.slots[i], i);
        if (g.slots[i].cur.load(std::memory_order_relaxed))
            new_hi = i + 1;
    }
    g.slot_hi.store(new_hi, std::memory_order_release);
    if (g.dismember_armed.load(std::memory_order_acquire) != 0 &&
        GetTickCount64() > g.dismember_until_ms.load(std::memory_order_relaxed)) {
        g.dismember_armed.store(0, std::memory_order_release);
        if (g.dismember_rolls.load(std::memory_order_relaxed) == 0 && !g.dismember_miss_warned) {
            g.dismember_miss_warned = true;
            plog(VISE_LOG_INFO, "vi-katana: dismember roll not reached for the last ped hit");
        }
    }
    tick_focus_slowmo();
    free_retired();
}

bool check_fn(const GameFn& f, const char* name)
{
    if (std::memcmp(reinterpret_cast<const void*>(g.base + f.rva), f.start, sizeof(f.start)) != 0) {
        plog(VISE_LOG_WARN, "vi-katana: %s does not match game build 1.0.2.1", name);
        return false;
    }
    return true;
}

} // namespace

VISE_PLUGIN_ENTRY(const vise_host_api_v1* host, vise_plugin_info_v1* info)
{
    const vise::Host api(host);
    if (const auto st = api.check(); st != VISE_OK)
        return st;
    if (g.host)
        return VISE_ERR_ALREADY_REGISTERED;
    if (const auto st = vise::fill_info(info, "vi-katana", "1.5.0", "VI Katana"); st != VISE_OK)
        return st;
    g.host = api;
    if (!api.has_hooks()) {
        api.log(VISE_LOG_INFO, "vi-katana: this host has no function hooks; nothing to do");
        return VISE_OK;
    }
    vise_target_image_info_v1 img{};
    img.size = sizeof(img);
    if (api.target_image(&img) != VISE_OK || !img.base_address) {
        api.log(VISE_LOG_WARN, "vi-katana: target image base unavailable");
        return VISE_OK;
    }
    g.base = img.base_address;
    g.image_size = static_cast<std::size_t>(img.image_size);
    if (!check_fn(kHandleToEntity, "handle_to_entity") || !check_fn(kPedSkeleton, "ped_skeleton") ||
        !check_fn(kBoneIndex, "bone_index") || !check_fn(kParentOf, "parent_of") || !check_fn(kEnqueuePose, "enqueue_pose")) {
        return VISE_OK;
    }
    g.handle_to_entity = reinterpret_cast<HandleToEntityFn*>(g.base + kHandleToEntity.rva);
    g.ped_skeleton = reinterpret_cast<PedSkeletonFn*>(g.base + kPedSkeleton.rva);
    g.bone_index = reinterpret_cast<BoneIndexFn*>(g.base + kBoneIndex.rva);
    g.parent_of = reinterpret_cast<ParentOfFn*>(g.base + kParentOf.rva);

    HMODULE self = nullptr;
    wchar_t path[MAX_PATH]{};
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       reinterpret_cast<LPCWSTR>(&on_tick), &self);
    GetModuleFileNameW(self, path, MAX_PATH);
    std::wstring dir(path);
    for (int up = 0; up < 2; ++up)
        dir = dir.substr(0, dir.find_last_of(L"\\/"));
    g.poses_dir = dir + L"\\scripts\\vi_katana\\poses\\";

    const auto st = api.register_hook(kEvalPoseRva, &on_eval_pose, &g.original, &g.hook, kEvalPoseStart);
    if (st != VISE_OK) {
        plog(VISE_LOG_WARN, "vi-katana: could not hook the pose pass (status %d)", static_cast<int>(st));
        return VISE_OK;
    }
    bool fast_ok = false, cloth_ok = false, expr_ok = false;
    if (api.register_hook(kFastPoseJobRva, &on_fast_pose_job, &g.fast_pose_original, &g.fast_pose_hook, kFastPoseJobStart) == VISE_OK)
        fast_ok = true;
    else
        plog(VISE_LOG_WARN, "vi-katana: fast pose job not hooked");
    if (api.register_hook(kClothJobRva, &on_cloth_job, &g.cloth_original, &g.cloth_hook, kClothJobStart) == VISE_OK)
        cloth_ok = true;
    else
        plog(VISE_LOG_WARN, "vi-katana: cloth job not hooked");
    if (api.register_hook(kExprJobRva, &on_expr_job, &g.expr_original, &g.expr_hook, kExprJobStart) == VISE_OK)
        expr_ok = true;
    else
        plog(VISE_LOG_WARN, "vi-katana: expression job not hooked");
    bool dismember_ok = false;
    if (api.register_hook(kDismemberChanceRva, &on_dismember_chance, &g.dismember_original, &g.dismember_hook,
                          kDismemberChanceStart) == VISE_OK)
        dismember_ok = true;
    else
        plog(VISE_LOG_WARN, "vi-katana: dismemberment chance not hooked");

    // Temporary hit-reaction diagnostics (remove once the engine reaction path is verified live).
    int dbg_hooks = 0;
    {
        vise_handle_t h{};
        if (api.register_hook(kDbgHitResponseRva, &dbg_on_hit_response, &g_dbg_hit_response_original, &h,
                              kDbgHitResponseStart) == VISE_OK)
            ++dbg_hooks;
        if (api.register_hook(kDbgWeaponEventRva, &dbg_on_weapon_event, &g_dbg_weapon_event_original, &h,
                              kDbgWeaponEventStart) == VISE_OK)
            ++dbg_hooks;
        if (api.register_hook(kDbgHitCheckRva, &dbg_on_hit_check, &g_dbg_hit_check_original, &h,
                              kDbgHitCheckStart) == VISE_OK)
            ++dbg_hooks;
        if (api.register_hook(kDbgPedEventRva, &dbg_on_ped_event, &g_dbg_ped_event_original, &h,
                              kDbgPedEventStart) == VISE_OK)
            ++dbg_hooks;
        if (api.register_hook(kDbgReaction620Rva, &dbg_on_reaction620, &g_dbg_reaction620_original, &h,
                              kDbgReaction620Start) == VISE_OK)
            ++dbg_hooks;
        if (api.register_hook(kDbgReaction7c0Rva, &dbg_on_reaction7c0, &g_dbg_reaction7c0_original, &h,
                              kDbgReaction7c0Start) == VISE_OK)
            ++dbg_hooks;
        plog(VISE_LOG_INFO, "vi-katana: hit-reaction debug hooks registered (%d/6)", dbg_hooks);
    }

    api.register_tick(&on_tick, nullptr, &g.tick);
    api.subscribe_event("vi_katana:pose", &on_event, nullptr, &g.sub);
    plog(VISE_LOG_INFO, "vi-katana: ready (pose pass hooked, fast=%s cloth=%s expr=%s dismember=%s, clips=%ls)",
         fast_ok ? "1" : "0", cloth_ok ? "1" : "0", expr_ok ? "1" : "0", dismember_ok ? "1" : "0",
         g.poses_dir.c_str());
    return VISE_OK;
}

VISE_PLUGIN_SHUTDOWN(void*)
{
    g.slowmo.shutdown();
    if (g.host)
        g.host.log(VISE_LOG_INFO, "vi-katana: shutdown");
}
