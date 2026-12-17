"""Offline self-checks for the prototype fixed pool + drawable (writes nothing)."""
import argparse
import importlib
import json
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import rhash  # noqa: E402
import rsc8  # noqa: E402
import zdr  # noqa: E402
import drawable_write as dw  # noqa: E402

T = importlib.import_module("ttpf" + "_pool")
PARAMS = {0xC8E8C282: "basecolor", 0xC6F46E79: "specular", 0x1E77BF4C: "normal"}


def rows_of(b):
    cc = struct.unpack_from("<I", b, 4)[0]
    return cc, list(struct.unpack_from(f"<{cc}Q", b, 16))


def row_parts(w):
    return {"off": (w & 0x3FFFFFF) * 256, "codec": (w >> 26) & 15, "va": ((w >> 30) & 0x3FFFFF) * 4096,
            "pad": (w >> 52) & 0xFFF}


def check_layouts():
    for fmt, w, h, mips in ((71, 64, 64, 7), (72, 1024, 1024, 9), (83, 1024, 1024, 9), (77, 1024, 1024, 9)):
        for tile in (4096, 65536):
            lay = T.Layout(w, h, mips, fmt, tile)
            levels = [bytes((j * 31 + i * 7) % 251 for j in range(lv.across * lv.down * lay.element))
                      for i, lv in enumerate(lay.levels)]
            raw = lay.tiled(levels)
            assert len(raw) == lay.size
            for i, expected in enumerate(levels):
                assert lay.untile(i, raw) == expected, (fmt, tile, w, h, i)


def slot_map(zdr_bytes):
    magic, _ver, sf, _gf = struct.unpack_from("<4I", zdr_bytes, 0)
    assert magic == rsc8.MAGIC
    r = zdr.Resource(zdr_bytes[rsc8.HEADER_SIZE:], sf & rsc8.SYSTEM_SIZE_MASK)
    dr = zdr.Drawable(r)
    recs = dw.texture_records(r, r.sp(r.sp(dr.group + 16)))
    out = {}
    for param, asset in recs.items():
        if asset is None:
            continue
        assert zdr.u32(r.sys, asset - 16) == 6 and zdr.u32(r.sys, asset - 4) == 0
        out[param] = (zdr.u64(r.sys, asset + 8), zdr.u32(r.sys, asset - 8))
    return r, dr, out


def check(stock_path, prod_path, prod_zdr_path, out_dir):
    stock = Path(stock_path).read_bytes()
    prod = Path(prod_path).read_bytes()
    fixed = (out_dir / "platform.ttpf").read_bytes()
    info = json.loads((out_dir / "rename_map.json").read_text(encoding="utf-8"))

    # ---- stock ----
    scc, srows = rows_of(stock)
    setpf = 0x100
    m, ver, sn, spool = struct.unpack_from("<IIII", stock, setpf)
    assert (m.to_bytes(4, "little"), ver, sn) == (b"ETPF", 634, 1) and spool == 16
    skey = struct.unpack_from("<Q", stock, setpf + 32)[0]
    srec = stock[setpf + 16:setpf + 32]
    svsize, schunks, sdescs, skeys = T.parse_pool(stock)
    sfields = T.descriptor_fields(sdescs[0])
    slay = T.Layout(sfields["width"], sfields["height"], sfields["mips"], sfields["format"], 65536)
    sraw = T.raw_allocation_of(schunks, sfields["base"], slay.size)

    # ---- fixed pool ----
    cc, rows = rows_of(fixed)
    assert cc == scc + 3 == 6
    assert rows[0] == srows[0], "row 0 (ETPF directory descriptor) changed"
    assert rows[1] == srows[1], "stock body row changed"
    etpf = (24 + (cc - 1) * 8 + 255) // 256 * 256
    assert etpf == 0x100 and fixed[etpf:etpf + 4] == b"ETPF"
    magic, ver, n, pool_field = struct.unpack_from("<IIII", fixed, etpf)
    assert ver == 634 and n == 4
    assert pool_field == spool + 256 * 3 == 784, "ETPF 4th field must be stock + 256 per add"
    assert (fixed[etpf + 16:etpf + 32]) == srec, "stock record bytes must be untouched (index 0)"
    keys = list(struct.unpack_from(f"<{n}Q", fixed, etpf + 16 + 16 * n))
    assert keys[0] == skey and keys == sorted(keys) and len(set(keys)) == n, "keys not sorted/stock not index 0"
    assert all(k > skey for k in keys[1:]), "added keys must sort after stock last key"
    added_info = {int(d["key"], 16): d for d in info["added"]}
    assert set(added_info) == set(keys[1:])
    expected_names = {0xA5FDBA96622F42B5: "vi_katana_specular", 0xBADB6B941CA61BB3: "vi_katana_basecolor_3",
                      0xC9FE68C2D2A39597: "vi_katana_normal_5"}
    for k, nm in expected_names.items():
        assert rhash.mm3_64(nm) == k and added_info[k]["name"] == nm
        assert added_info[k]["name_hash"] == f"{rhash.joaat(nm):08X}"
    # sentinel & chunk-table expectations (same checks as texswap.cpp / OpenRAGE)
    sw = struct.unpack_from("<Q", fixed, 8)[0]
    vsize = sw & 0x00FFFFFFFFFFFFFF
    assert sw >> 56 == 22
    last = row_parts(rows[-1])
    prev = row_parts(rows[-2])
    assert last["codec"] == prev["codec"] == 8 and last["pad"] == prev["pad"], "sentinel must repeat last codec/pad"
    assert last["off"] == len(fixed), "sentinel file offset must equal file length"
    assert last["va"] == vsize and vsize % 4096 == 0, "sentinel VA must equal header virtual size"
    pres = [row_parts(w) for w in rows[:-1]]
    for i in range(1, len(pres)):
        assert pres[i]["off"] > pres[i - 1]["off"] and pres[i]["va"] > pres[i - 1]["va"], f"row {i} not increasing"
    # directory room & stated size
    n_new = n
    stated = 16 + 32 * n_new + pool_field
    room = pres[1]["off"] - etpf
    dir_end = etpf + 16 + 16 * n_new + 8 * n_new
    assert stated <= room and dir_end <= pres[1]["off"]
    # parse with the original OpenRAGE-style reader
    vs2, fchunks, fdescs, fkeys = T.parse_pool(fixed)
    assert vs2 == vsize and fkeys == keys
    ff = [T.descriptor_fields(d) for d in fdescs]
    assert ff[0] == sfields and fdescs[0][2] == sdescs[0][2]
    # stock texture bytes unchanged, raw identical
    fraw = T.raw_allocation_of(fchunks, ff[0]["base"], slay.size)
    assert fraw == sraw and len(fraw) == 524288, "stock texture data changed"
    # added textures byte-identical to the raw allocations in the production pool
    _, pchunks, pdescs, pkeys = T.parse_pool(prod)
    pf = {k: (T.descriptor_fields(pdescs[i]), pdescs[i]) for i, k in enumerate(pkeys)}
    for k in keys[1:]:
        d = added_info[k]
        f = ff[keys.index(k)]
        assert (f["width"], f["height"], f["mips"], f["format"], f["mode"], f["dimension"], f["depth"]) == (
            d["width"], d["height"], d["mips"], d["format"], d["mode"], 1, 1)
        assert f["base"] == d["base"] and f["base"] >= svsize and f["base"] % 4096 == 0
        tile = 65536 if ((f["mode"] >> 1) & 0xF) == 0 else 4096
        lay = T.Layout(f["width"], f["height"], f["mips"], f["format"], tile)
        raw = T.raw_allocation_of(fchunks, f["base"], lay.size)
        pflds, pdesc = pf[int(d["old_key"], 16)]
        assert (pflds["width"], pflds["height"], pflds["mips"], pflds["format"], pflds["mode"]) == (
            f["width"], f["height"], f["mips"], f["format"], f["mode"])
        praw = T.raw_allocation_of(pchunks, pflds["base"], lay.size)
        assert raw == praw and len(raw) == d["raw_bytes"], f"{k:016X}: raw bytes differ from production pool"
    # record address field matches base for appended records
    recs_raw = fixed[etpf + 16 + 16:etpf + 16 + 16 * n]
    for i, k in enumerate(keys[1:]):
        c = struct.unpack_from("<I", recs_raw, i * 16 + 8)[0]
        assert (c & 0x1FFFFF) * 4096 == ff[i + 1]["base"]

    # ---- zdr ----
    fixed_zdr = (out_dir / "prop_am_camera_action_01a.zdr").read_bytes()
    prod_zdr = Path(prod_zdr_path).read_bytes()
    r, dr, slots = slot_map(fixed_zdr)
    _,_, pslots = slot_map(prod_zdr)
    expect = {0xC8E8C282: (0xBADB6B941CA61BB3, rhash.joaat("vi_katana_basecolor_3")),
              0xC6F46E79: (0xA5FDBA96622F42B5, rhash.joaat("vi_katana_specular")),
              0x1E77BF4C: (0xC9FE68C2D2A39597, rhash.joaat("vi_katana_normal_5"))}
    for p, (k, nh) in expect.items():
        assert slots[p] == (k, nh), (hex(p), [hex(x) for x in slots[p]])
        assert k in keys, hex(k)
    # untouched donor slots keep their production values
    for p in set(slots) - set(expect):
        assert slots[p] == pslots[p], hex(p)
    lod0 = dr.lods[0]
    assert lod0 and lod0[0].shaders and lod0[0].shaders[0] == 0
    assert any(g.vertices >= 2169 for g in lod0[0].geometries)
    return info


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--stock", default=r"C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\ui\platform.ttpf.vikatana-orig")
    ap.add_argument("--prod", default=str(HERE.parents[2] / "VI-Katana" / "mods" / "ttdb" / "platform.ttpf"))
    ap.add_argument("--prod-zdr", default=str(HERE.parents[2] / "VI-Katana" / "mods" / "stream" / "prop_am_camera_action_01a.zdr"))
    ap.add_argument("--out-dir", default=str(HERE / "out"))
    a = ap.parse_args()
    check_layouts()
    info = check(a.stock, a.prod, a.prod_zdr, Path(a.out_dir))
    print("PROTO SELF-CHECKS OK")
    print(f"  stock: count {info['stock']['count']} pool_field {info['stock']['pool']} key {info['stock']['key']} VA {info['stock']['vsize']:#x}")
    print(f"  fixed: count {info['fixed_pool']['count']} pool_field {info['fixed_pool']['pool_field']} "
          f"stated_dir_bytes {info['fixed_pool']['stated_dir_bytes']} room {info['fixed_pool']['directory_room']} "
          f"size {info['fixed_pool']['size']} vsize {info['fixed_pool']['vsize']:#x}")
    for d in info["added"]:
        print(f"  + {d['logical']}: {d['name']} key {d['key']} joaat {d['name_hash']} VA {d['base']:#x} "
              f"fmt {d['format']} mode {d['mode']} {d['width']}x{d['height']}x{d['mips']} raw {d['raw_bytes']} stored {d['stored_bytes']}")
    print("  stock texture bytes, appended raw allocations and zdr slots verified")


if __name__ == "__main__":
    main()
