"""Offline self-checks for the PBR prop, texture-pool patch and Gfx10 tiling."""
import importlib
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
VISE = (ROOT / ".." / "VISE").resolve()
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(VISE / "scripts" / "stream-prop"))

T = importlib.import_module("ttpf" + "_pool")
import build_katana_pbr as B  # noqa: E402
import drawable_write as dw  # noqa: E402
import rsc8  # noqa: E402
import zdr  # noqa: E402

EXPECTED_NAMES = {
    "basecolor": "vi_katana_basecolor_3",
    "normal": "vi_katana_normal_5",
    "specular": "vi_katana_specular",
}


def row_parts(w):
    return {
        "off": (w & 0x3FFFFFF) * 256,
        "codec": (w >> 26) & 0xF,
        "va": ((w >> 30) & 0x3FFFFF) * 4096,
        "pad": (w >> 52) & 0xFFF,
    }


def check_layouts():
    for fmt, w, h, mips in ((71, 64, 64, 7), (72, 1024, 1024, 11), (83, 1024, 1024, 11), (77, 1024, 1024, 11)):
        for tile in (4096, 65536):
            lay = T.Layout(w, h, mips, fmt, tile)
            levels = [
                bytes((j * 31 + i * 7) % 251 for j in range(lv.across * lv.down * lay.element))
                for i, lv in enumerate(lay.levels)
            ]
            raw = lay.tiled(levels)
            assert len(raw) == lay.size
            for i, expected in enumerate(levels):
                assert lay.untile(i, raw) == expected, (fmt, tile, w, h, i)


def check_pool():
    # ---- stock pool baseline ----
    stock = B.DEFAULT_POOL_BASE.read_bytes()
    s_cc = struct.unpack_from("<I", stock, 4)[0]
    s_rows = list(struct.unpack_from(f"<{s_cc}Q", stock, 16))
    s_etpf = (s_rows[0] & 0x3FFFFFF) * 256
    assert s_etpf == 256 and stock[s_etpf:s_etpf + 4] == b"ETPF"
    s_magic, s_ver, s_n, s_pool = struct.unpack_from("<4sIII", stock, s_etpf)
    assert (s_magic, s_ver, s_n, s_pool) == (b"ETPF", 634, 1, 16)
    s_rec = stock[s_etpf + 16:s_etpf + 16 + 16 * s_n]
    s_keys = list(struct.unpack_from(f"<{s_n}Q", stock, s_etpf + 16 + 16 * s_n))
    s_vsize, s_chunks, s_descs, s_keys2 = T.parse_pool(stock)
    assert s_keys2 == s_keys
    s_fields = [T.descriptor_fields(d) for d in s_descs]
    stock_key = s_keys[-1]
    assert stock_key == 0xA55E8BE9366FB118

    expected = {}
    for logical, final_name in EXPECTED_NAMES.items():
        key, nh = B.hashes(VISE, final_name)
        expected[logical] = (key, nh)
    n_added = len(expected)

    # ---- production pool ----
    pool = ROOT / "mods" / "ttdb" / "platform.ttpf"
    data = pool.read_bytes()
    vsize, chunks, descs, keys = T.parse_pool(data)
    fields = [T.descriptor_fields(d) for d in descs]
    row_count = struct.unpack_from("<I", data, 4)[0]
    assert row_count == s_cc + n_added == 6, "RDS5 row count must be stock rows + added bodies"
    rows = list(struct.unpack_from(f"<{row_count}Q", data, 16))
    row0 = rows[0]
    etpf = (row0 & 0x3FFFFFF) * 256
    assert etpf == 256 and data[etpf:etpf + 4] == b"ETPF"
    assert etpf == (24 + (row_count - 1) * 8 + 255) // 256 * 256
    assert ((row0 >> 26) & 0xF) == 0, "ETPF directory row must be stored (codec 0)"
    assert ((row0 >> 30) & 0x3FFFFF) == 0, "ETPF directory row must decode at VA 0"
    assert (row0 >> 52) == 0, "ETPF directory row has no padding"

    magic, ver, n, pool_field = struct.unpack_from("<4sIII", data, etpf)
    assert magic == b"ETPF" and ver == 634 and n == s_n + n_added == 4
    assert pool_field == s_pool + 256 * n_added == 16 + 256 * 3 == 784, (
        f"ETPF header 4th field must be stock + 256 per add, got {pool_field}"
    )
    stated = 16 + 32 * n + pool_field
    row1_off = (rows[1] & 0x3FFFFFF) * 256
    dir_end = etpf + 16 + 16 * n + 8 * n
    assert stated <= row1_off - etpf and dir_end <= row1_off, "ETPF directory exceeds its allocation"

    # Stock rows/records/keys stay untouched at their original positions.
    assert rows[:s_cc - 1] == s_rows[:-1], "stock directory/body chunk rows changed"
    assert data[etpf + 16:etpf + 16 + 16 * s_n] == s_rec, "stock record bytes changed"
    assert keys[:s_n] == s_keys, "stock keys changed or reordered"
    assert keys == sorted(keys), "ETPF keys must be sorted ascending for binary search lookup"
    assert len(set(keys)) == len(keys), "duplicate texture key"
    assert all(k > stock_key for k in keys[s_n:]), "added keys must sort after stock last key"

    first_body = rows[1]
    assert (first_body & 0x3FFFFFF) * 256 == etpf + 4096, "first body must follow the 4 KiB directory"
    assert ((first_body >> 30) & 0x3FFFFF) * 4096 == 4096, "first body VA must be 4096"
    assert ((first_body >> 26) & 0xF) == 8, "texture bodies must be zlib chunks"
    assert fields[0]["base"] == 4096, "first texture allocation must start at VA 4096"

    # Stock texture descriptor/data unchanged and decodable.
    sf = fields[0]
    assert sf == s_fields[0], "stock texture descriptor changed"
    assert sf["width"] == 1024 and sf["height"] == 512 and sf["format"] == 98
    s_tile = 65536 if (sf["mode"] >> 1 & 0xF) == 0 else 4096
    s_lay = T.Layout(sf["width"], sf["height"], sf["mips"], sf["format"], s_tile)
    s_raw = T.raw_allocation_of(s_chunks, s_fields[0]["base"], s_lay.size)
    f_raw = T.raw_allocation_of(chunks, sf["base"], s_lay.size)
    assert f_raw == s_raw and len(f_raw) == 524288, "stock texture bytes changed"

    # Sentinel repeats the last body's codec/pad and closes file/virtual size.
    sw = struct.unpack_from("<Q", data, 8)[0]
    vsize_hdr = sw & 0x00FFFFFFFFFFFFFF
    assert vsize_hdr == vsize and sw >> 56 == 22
    last = row_parts(rows[-1])
    prev = row_parts(rows[-2])
    assert last["codec"] == prev["codec"] == 8 and last["pad"] == prev["pad"], "sentinel must repeat last codec/pad"
    assert last["off"] == len(data), "sentinel file offset must equal file length"
    assert last["va"] == vsize_hdr and vsize_hdr % 4096 == 0, "sentinel VA must equal header virtual size"
    pres = [row_parts(w) for w in rows[:-1]]
    for i in range(1, len(pres)):
        assert pres[i]["off"] > pres[i - 1]["off"] and pres[i]["va"] > pres[i - 1]["va"], f"row {i} not increasing"

    # Added textures: expected final names/keys, descriptors, tiling, no overlap.
    added_ranges = []
    for logical in ("basecolor", "normal", "specular"):
        key, nh = expected[logical]
        assert key in keys, (logical, hex(key))
        i = keys.index(key)
        assert i >= s_n
        f = fields[i]
        tname, _png, fmt, _normal, mode, mips = B.TEXTURES[logical]
        assert (f["width"], f["height"], f["mips"], f["format"], f["dimension"], f["depth"], f["mode"]) == (
            1024, 1024, mips, fmt, 1, 1, mode
        )
        assert f["base"] >= s_vsize and f["base"] % 4096 == 0
        assert (descs[i][2] & 0x1FFFFF) * 4096 == f["base"]
        tile = 65536 if ((mode >> 1) & 0xF) == 0 else 4096
        lay = T.Layout(1024, 1024, mips, fmt, tile)
        raw = T.raw_allocation_of(chunks, f["base"], lay.size)
        assert len(raw) == lay.size
        added_ranges.append((f["base"], f["base"] + lay.size))
    added_ranges.sort()
    for (a0, a1), (b0, _b1) in zip(added_ranges, added_ranges[1:]):
        assert a1 <= b0, "added texture allocations overlap"
    return expected


def check_zdr(expected):
    zdr_path = ROOT / "mods" / "stream" / "prop_am_camera_action_01a.zdr"
    data = zdr_path.read_bytes()
    magic, _ver, sys_flags, _gfx = struct.unpack_from("<4I", data, 0)
    assert magic == rsc8.MAGIC
    r = zdr.Resource(data[rsc8.HEADER_SIZE:], sys_flags & rsc8.SYSTEM_SIZE_MASK)
    dr = zdr.Drawable(r)
    shaders = r.sp(dr.group + 16)
    sh0 = r.sp(shaders)
    recs = dw.texture_records(r, sh0)
    for param, logical in B.SLOTS.items():
        asset = recs[param]
        assert zdr.u32(r.sys, asset - 16) == 6
        key, nh = expected[logical]
        assert zdr.u64(r.sys, asset + 8) == key, logical
        assert zdr.u32(r.sys, asset - 8) == nh, logical
    # geometry uses shader 0 (the patched shader)
    lod0 = dr.lods[0]
    assert lod0 and lod0[0].shaders and lod0[0].shaders[0] == 0
    assert any(g.vertices >= 2169 for g in lod0[0].geometries)


def main():
    check_layouts()
    expected = check_pool()
    check_zdr(expected)
    print("katana PBR self-checks OK: layout roundtrip, stock pool preserved, ETPF header/keys/sentinel, zdr shader slots")


if __name__ == "__main__":
    main()
