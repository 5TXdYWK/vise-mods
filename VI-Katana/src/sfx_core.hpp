// Minimal RIFF/WAVE reader for the katana sound packs (no game/VISE deps).
// Only formats XAudio2 source voices take directly are accepted: 16-bit PCM,
// mono or stereo, 8-192 kHz. Chunk bodies are bounds-checked against the file.
#pragma once

#include <cstddef>
#include <cstdint>
#include <cstring>

namespace vksfx {

struct WavInfo {
    const uint8_t* fmt = nullptr; // points into the parsed buffer
    uint32_t fmt_size = 0;
    const uint8_t* data = nullptr;
    uint32_t data_size = 0;
    uint16_t format_tag = 0;
    uint16_t channels = 0;
    uint32_t sample_rate = 0;
    uint16_t block_align = 0;
    uint16_t bits = 0;
};

inline uint16_t rd16(const uint8_t* p)
{
    return static_cast<uint16_t>(p[0] | (p[1] << 8));
}

inline uint32_t rd32(const uint8_t* p)
{
    return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

inline bool parse_wav(const uint8_t* buf, size_t len, WavInfo& out)
{
    out = WavInfo{};
    if (!buf || len < 12 || std::memcmp(buf, "RIFF", 4) != 0 || std::memcmp(buf + 8, "WAVE", 4) != 0)
        return false;
    const uint8_t* fmt = nullptr;
    uint32_t fmt_size = 0;
    const uint8_t* data = nullptr;
    uint32_t data_size = 0;
    size_t pos = 12;
    while (pos + 8 <= len) {
        const uint8_t* hdr = buf + pos;
        const uint32_t sz = rd32(hdr + 4);
        const size_t body = pos + 8;
        if (sz > len - body) {
            // Tolerate a truncated final data chunk (players do), but not a truncated fmt chunk.
            if (std::memcmp(hdr, "data", 4) == 0 && len > body) {
                data = buf + body;
                data_size = static_cast<uint32_t>(len - body);
            }
            break;
        }
        if (std::memcmp(hdr, "fmt ", 4) == 0) {
            fmt = buf + body;
            fmt_size = sz;
        } else if (std::memcmp(hdr, "data", 4) == 0) {
            data = buf + body;
            data_size = sz;
        }
        const size_t next = body + sz + (sz & 1u);
        if (next <= pos)
            break;
        pos = next;
    }
    if (!fmt || fmt_size < 16 || !data || data_size == 0)
        return false;
    const uint16_t tag = rd16(fmt);
    const uint16_t ch = rd16(fmt + 2);
    const uint32_t rate = rd32(fmt + 4);
    const uint16_t block = rd16(fmt + 12);
    const uint16_t bits = rd16(fmt + 14);
    bool pcm = tag == 1;
    if (tag == 0xFFFE) {
        if (fmt_size < 40)
            return false;
        pcm = rd16(fmt + 24) == 1; // WAVE_FORMAT_EXTENSIBLE: SubFormat GUID starts with the tag
    }
    if (!pcm || bits != 16 || (ch != 1 && ch != 2) || rate < 8000 || rate > 192000)
        return false;
    if (block != ch * 2u || data_size < block)
        return false;
    out.fmt = fmt;
    out.fmt_size = fmt_size;
    out.data = data;
    out.data_size = data_size;
    out.format_tag = tag;
    out.channels = ch;
    out.sample_rate = rate;
    out.block_align = block;
    out.bits = bits;
    return true;
}

} // namespace vksfx
