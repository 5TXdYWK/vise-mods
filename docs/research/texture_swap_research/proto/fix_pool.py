"""Prototype offline fix: append the katana PBR textures to the stock platform.ttpf the
way gta6-texture-swap's plugin does in memory, but as a valid on-disk RDS5/ETPF pool.

Compared with VI-Katana/tools/ttpf_pool.py + build_katana_pbr.py:
  1. Starts from the stock pool and KEEPS its texture (record, key, chunk bytes, VA, index 0).
  2. Appends new records/keys after the stock last key (renames a new texture with _N when
     its mm3_64 key would sort before the stock last key, like dgtex.py make add).
  3. Writes the ETPF header's 4th number (pool/record_bytes) as stock_pool + 256 per add.
  4. The RDS5 sentinel row repeats the last body's codec (8) and pad.

Reads production files only; writes only into proto/out/.
"""
import argparse
import importlib
import json
import struct
import sys
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import rhash  # noqa: E402
import rsc8  # noqa: E402
import zdr  # noqa: E402
import drawable_write as dw  # noqa: E402

T = importlib.import_module("ttpf" + "_pool")
ADD_POOL_BYTES = 256  # texswap.cpp kRecordBytesPerAdd
PARAMS = {0xC8E8C282: "basecolor", 0xC6F46E79: "specular", 0x1E77BF4C: "normal"}
LOGICAL = ("basecolor", "normal", "specular")
DEFAULT_NAMES = {
    "basecolor": "vi_katana_basecolor",
    "normal": "vi_katana_normal",
    "specular": "vi_katana_specular",
}


def align256(n):
    return (n + 255) // 256 * 256


def parse_stock(b):
    if b[:4] != b"RDS5":
        raise SystemExit("stock pool: no RDS5")
    cc = struct.unpack_from("<I", b, 4)[0]
    size_word = struct.unpack_from("<Q", b, 8)[0]
    vsize = size_word & 0x00FFFFFFFFFFFFFF
    rows = list(struct.unpack_from(f"<{cc}Q", b, 16))
    etpf = align256(24 + (cc - 1) * 8)
    if b[etpf:etpf + 4] != b"ETPF":
        raise SystemExit("stock pool: no ETPF at expected offset")
    magic, ver, n, pool = struct.unpack_from("<IIII", b, etpf)
    if ver != 634 or n != 1:
        raise SystemExit(f"stock pool: unexpected ETPF version/count {ver}/{n}")
    rec = b[etpf + 16:etpf + 32]
    key = struct.unpack_from("<Q", b, etpf + 32)[0]
    end = (rows[-1] & 0x3FFFFFF) * 256
    if end != len(b):
        raise SystemExit("stock pool: sentinel end is not file length")
    # chunk_words in stock: rows[0] dir, rows[1] stock body, rows[2] sentinel
    return {"cc": cc, "size_word": size_word, "vsize": vsize, "rows": rows, "etpf": etpf,
            "count": n, "pool": pool, "rec": rec, "key": key, "end": end}


def zdr_patch(zdr_bytes, mapping, zdr_in_slots=None):
    """mapping: {param: (new_key, new_namehash)}. Returns (new_bytes, old_slots, new_slots)."""
    magic, ver, sf, gf = struct.unpack_from("<4I", zdr_bytes, 0)
    if magic != rsc8.MAGIC:
        raise SystemExit("not an RSC8 drawable")
    r = zdr.Resource(zdr_bytes[rsc8.HEADER_SIZE:], sf & rsc8.SYSTEM_SIZE_MASK)
    dr = zdr.Drawable(r)
    shaders = r.sp(dr.group + 16)
    shard0 = r.sp(shaders)
    recs = dw.texture_records(r, shard0)
    old_slots, new_slots = {}, {}
    for param, (key, nh) in mapping.items():
        asset = recs.get(param)
        if asset is None:
            raise SystemExit(f"shader 0 has no filled texture slot {param:08X}")
        if zdr.u32(r.sys, asset - 16) != 6 or zdr.u32(r.sys, asset - 4) != 0:
            raise SystemExit(f"slot {param:08X}: unexpected texture asset header")
        old_slots[param] = (zdr.u64(r.sys, asset + 8), zdr.u32(r.sys, asset - 8))
        struct.pack_into("<I", r.sys, asset - 8, nh)
        struct.pack_into("<Q", r.sys, asset + 8, key)
        new_slots[param] = (key, nh)
    return bytes(zdr_bytes[:rsc8.HEADER_SIZE]) + bytes(r.sys) + bytes(r.gfx), old_slots, new_slots


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--stock", default=r"C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\ui\platform.ttpf.vikatana-orig")
    ap.add_argument("--current", default=str(HERE.parents[2] / "VI-Katana" / "mods" / "ttdb" / "platform.ttpf"))
    ap.add_argument("--zdr-in", default=str(HERE.parents[2] / "VI-Katana" / "mods" / "stream" / "prop_am_camera_action_01a.zdr"))
    ap.add_argument("--out-dir", default=str(HERE / "out"))
    a = ap.parse_args()
    out_dir = Path(a.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    stock = Path(a.stock).read_bytes()
    cur = Path(a.current).read_bytes()
    zdr_in = Path(a.zdr_in).read_bytes()
    S = parse_stock(stock)

    # ---- current production pool: locate the 3 old textures and their raw allocations ----
    _, cur_chunks, cur_descs, cur_keys = T.parse_pool(cur)
    cur_fields = [T.descriptor_fields(d) for d in cur_descs]
    cur_by_key = {k: (cur_fields[i], cur_descs[i]) for i, k in enumerate(cur_keys)}

    # old slot keys in the current production zdr (to tie param -> texture name)
    _, _, sf, _ = struct.unpack_from("<4I", zdr_in, 0)
    r = zdr.Resource(zdr_in[rsc8.HEADER_SIZE:], sf & rsc8.SYSTEM_SIZE_MASK)
    dr = zdr.Drawable(r)
    recs = dw.texture_records(r, r.sp(r.sp(dr.group + 16)))
    zdr_slots = {param: zdr.u64(r.sys, recs[param] + 8) for param in PARAMS}

    taken = {S["key"]}
    adds = []
    for logical in LOGICAL:
        old_name = DEFAULT_NAMES[logical]
        old_key = rhash.mm3_64(old_name)
        param = next(p for p, lg in PARAMS.items() if lg == logical)
        if zdr_slots[param] != old_key:
            raise SystemExit(f"{logical}: current zdr slot {param:08X} key {zdr_slots[param]:016X} != mm3_64({old_name}) {old_key:016X}")
        if old_key not in cur_by_key:
            raise SystemExit(f"{logical}: {old_key:016X} not in current pool")
        f, raw_desc = cur_by_key[old_key]
        if f["dimension"] != 1 or f["depth"] != 1:
            raise SystemExit(f"{logical}: not a plain 2D texture")
        tile = 65536 if (f["mode"] >> 1 & 0xF) == 0 else 4096
        lay = T.Layout(f["width"], f["height"], f["mips"], f["format"], tile)
        raw = T.raw_allocation_of(cur_chunks, f["base"], lay.size)
        if len(raw) != lay.size or len(raw) % 4096:
            raise SystemExit(f"{logical}: bad allocation size {len(raw)}")
        # dgtex.py make add rule: new key must sort after the pool's last key (and be unique)
        n, name = 0, old_name
        while True:
            name = old_name if n == 0 else f"{old_name}_{n}"
            key = rhash.mm3_64(name)
            if key > S["key"] and key not in taken:
                break
            n += 1
        taken.add(key)
        adds.append({"logical": logical, "param": param, "old_name": old_name, "old_key": old_key,
                     "name": name, "key": key, "name_hash": rhash.joaat(name),
                     "width": f["width"], "height": f["height"], "mips": f["mips"],
                     "format": f["format"], "mode": f["mode"], "raw": raw,
                     "src_raw_sha256": __import__("hashlib").sha256(raw).hexdigest()})
    adds.sort(key=lambda d: d["key"])  # appended keys stay ascending after stock key

    # ---- build the fixed pool: stock bytes [0 .. stock end) + new zlib chunks ----
    out = bytearray(stock[:S["end"]])
    n_add = len(adds)
    cc_new = S["cc"] + n_add  # 3 + 3 = 6 (replaces old sentinel with rows for new bodies + sentinel)
    etpf = align256(24 + (cc_new - 1) * 8)
    if etpf != S["etpf"]:
        raise SystemExit(f"ETPF would move ({S['etpf']:#x} -> {etpf:#x}); this prototype expects it to stay")
    rows = [S["rows"][0], S["rows"][1]]
    va = S["vsize"]
    last_pad = 0
    new_recs = []
    for d in adds:
        raw = d["raw"]
        packed = zlib.compress(raw, 9)
        off = len(out)
        pad = (-(off + len(packed))) % 256
        if off % 256 or pad > 0xFFF:
            raise SystemExit("offset/pad out of range")
        d["base"] = va
        d["stored_size"] = len(packed)
        row = ((off // 256) & 0x3FFFFFF) | (8 << 26) | (((va // 4096) & 0x3FFFFF) << 30) | ((pad & 0xFFF) << 52)
        rows.append(row)
        out += packed + bytes(pad)
        rec = T.make_descriptor(d["width"], d["height"], d["mips"], d["format"], va, mode=d["mode"])
        new_recs.append(struct.pack("<IIII", *rec, 0))
        va += len(raw)
        last_pad = pad
    new_vsize = va
    sentinel = ((len(out) // 256) & 0x3FFFFFF) | (8 << 26) | (((new_vsize // 4096) & 0x3FFFFF) << 30) | ((last_pad & 0xFFF) << 52)
    rows.append(sentinel)
    assert len(rows) == cc_new
    # RDS5 header + chunk table
    out[0:4] = b"RDS5"
    struct.pack_into("<I", out, 4, cc_new)
    struct.pack_into("<Q", out, 8, (0x16 << 56) | new_vsize)
    for i, w in enumerate(rows):
        struct.pack_into("<Q", out, 16 + i * 8, w)
    # ETPF directory (stays at 0x100): stock record first, then appended records/keys in key order
    pool_new = S["pool"] + ADD_POOL_BYTES * n_add
    n_new = 1 + n_add
    stated = 16 + 32 * n_new + pool_new
    dir_end = etpf + 16 + 16 * n_new + 8 * n_new
    row1_off = (rows[1] & 0x3FFFFFF) * 256
    if dir_end > row1_off or stated > (row1_off - etpf):
        raise SystemExit(f"directory does not fit: stated {stated}, dir_end {dir_end:#x}, room {row1_off - etpf:#x}")
    out[etpf:etpf + 4] = b"ETPF"
    struct.pack_into("<III", out, etpf + 4, 634, n_new, pool_new)
    out[etpf + 16:etpf + 32] = S["rec"]
    out[etpf + 32:etpf + 32 + 16 * n_add] = b"".join(new_recs)
    kp = etpf + 16 + 16 * n_new
    out[kp:kp + 8] = struct.pack("<Q", S["key"])
    for i, d in enumerate(adds):
        struct.pack_into("<Q", out, kp + 8 + i * 8, d["key"])
    out[dir_end:row1_off] = bytes(row1_off - dir_end)  # trailing metadata/pool area zeroed
    pool_path = out_dir / "platform.ttpf"
    pool_path.write_bytes(bytes(out))

    # ---- patch the zdr slots to the (possibly renamed) keys and name hashes ----
    mapping = {d["param"]: (d["key"], d["name_hash"]) for d in adds}
    new_zdr, old_slots, new_slots = zdr_patch(zdr_in, mapping)
    zdr_path = out_dir / "prop_am_camera_action_01a.zdr"
    zdr_path.write_bytes(new_zdr)

    info = {
        "stock": {"path": a.stock, "count": S["count"], "pool": S["pool"], "key": f"{S['key']:016X}",
                  "vsize": S["vsize"], "size": len(stock), "cc": S["cc"]},
        "fixed_pool": {"path": str(pool_path), "size": len(out), "cc": cc_new, "count": n_new,
                       "pool_field": pool_new, "stated_dir_bytes": stated,
                       "directory_room": row1_off - etpf, "vsize": new_vsize,
                       "etpf": etpf, "file_end": len(out)},
        "added": [{"logical": d["logical"], "param": f"{d['param']:08X}", "old_name": d["old_name"],
                   "old_key": f"{d['old_key']:016X}", "name": d["name"], "key": f"{d['key']:016X}",
                   "name_hash": f"{d['name_hash']:08X}", "base": d["base"], "width": d["width"],
                   "height": d["height"], "mips": d["mips"], "format": d["format"], "mode": d["mode"],
                   "raw_bytes": len(d["raw"]), "stored_bytes": d["stored_size"],
                   "raw_sha256": d["src_raw_sha256"]} for d in adds],
        "zdr": {"in": a.zdr_in, "out": str(zdr_path),
                "slots": {f"{p:08X}": [f"{old_slots[p][0]:016X}", f"{old_slots[p][1]:08X}"] for p in PARAMS}},
    }
    (out_dir / "rename_map.json").write_text(json.dumps(info, indent=2), encoding="utf-8")
    print(f"stock: count {S['count']} pool {S['pool']} key {S['key']:016X} size {len(stock)}")
    for d in adds:
        print(f"  {d['logical']:9s}: {d['old_name']} ({d['old_key']:016X}) -> {d['name']} ({d['key']:016X}) "
              f"joaat {d['name_hash']:08X}; VA {d['base']:#x}, raw {len(d['raw'])}, stored {d['stored_size']}")
    print(f"fixed pool: {len(out)} bytes, chunks {cc_new}, count {n_new}, pool field {pool_new}, "
          f"stated {stated} <= room {row1_off - etpf}, vsize {new_vsize:#x}, end {len(out):#x}")
    print(f"wrote {pool_path}")
    print(f"wrote {zdr_path}")


if __name__ == "__main__":
    main()
