// Offline validator for the imported katana sound packs (src/sfx_core.hpp).
// Run from the VI-Katana root: tests\test_sfx.exe [sounds dir]
#include "../src/sfx_core.hpp"

#include <cstdio>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;

static bool load(const fs::path& p, std::vector<uint8_t>& out)
{
    std::ifstream f(p, std::ios::binary);
    if (!f)
        return false;
    f.seekg(0, std::ios::end);
    const auto n = f.tellg();
    if (n <= 0)
        return false;
    f.seekg(0, std::ios::beg);
    out.resize(static_cast<size_t>(n));
    return static_cast<bool>(f.read(reinterpret_cast<char*>(out.data()), n));
}

static bool rejected(const std::vector<uint8_t>& b)
{
    vksfx::WavInfo info{};
    return !vksfx::parse_wav(b.data(), b.size(), info);
}

int main(int argc, char** argv)
{
    const fs::path root = argc > 1 ? fs::path(argv[1]) : fs::path("scripts/vi_katana/sounds");
    int files = 0, bad = 0;
    uint64_t bytes = 0;
    for (const auto& e : fs::recursive_directory_iterator(root)) {
        if (!e.is_regular_file() || e.path().extension() != ".wav")
            continue;
        ++files;
        std::vector<uint8_t> buf;
        vksfx::WavInfo info{};
        if (!load(e.path(), buf) || !vksfx::parse_wav(buf.data(), buf.size(), info)) {
            std::printf("FAIL %s\n", e.path().string().c_str());
            ++bad;
            continue;
        }
        bytes += info.data_size;
    }
    std::printf("wav files: %d, rejected: %d, pcm bytes: %llu\n", files, bad, static_cast<unsigned long long>(bytes));
    if (files < 57 || bad != 0)
        return 1;

    // malformed inputs must be rejected
    std::vector<uint8_t> good;
    if (!load(root / "blade1h" / "swing_01.wav", good)) {
        std::printf("FAIL missing sample for negative tests\n");
        return 1;
    }
    int bad_cases = 0;
    auto check = [&](const char* name, bool ok) {
        if (!ok) {
            std::printf("FAIL negative case %s was accepted\n", name);
            ++bad_cases;
        }
    };
    {
        auto b = good;
        b[0] = 'X';
        check("bad RIFF magic", rejected(b));
    }
    {
        auto b = good;
        b[8] = 'X';
        check("bad WAVE magic", rejected(b));
    }
    {
        std::vector<uint8_t> b(good.begin(), good.begin() + 20);
        check("truncated header", rejected(b));
    }
    {
        auto b = good;
        // sample width 24-bit (bits per sample at offset 34 in a canonical 44-byte header)
        b[34] = 24;
        check("24-bit pcm", rejected(b));
    }
    {
        auto b = good;
        // format tag 3 (IEEE float) at offset 20
        b[20] = 3;
        b[21] = 0;
        check("float format", rejected(b));
    }
    {
        auto b = good;
        // channel count 0 at offset 22
        b[22] = 0;
        b[23] = 0;
        check("zero channels", rejected(b));
    }
    {
        std::vector<uint8_t> b(12, 0);
        std::memcpy(b.data(), "RIFF", 4);
        std::memcpy(b.data() + 8, "WAVE", 4);
        check("no chunks", rejected(b));
    }
    if (bad_cases != 0)
        return 1;
    std::printf("test_sfx: ALL PASS\n");
    return 0;
}
