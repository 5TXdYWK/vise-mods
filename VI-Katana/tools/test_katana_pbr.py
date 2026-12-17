"""Offline self-checks for the PBR prop, runtime .dgtex textures and Gfx10 tiling."""
import importlib
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image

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

EXPECTED = {
    "basecolor": ("vi_katana_basecolor_5787", 0xFFFD7B4241EA6011, 0x6D13B353, 72),
    "normal": ("vi_katana_normal_2160", 0xFFFDAAB2D0FB3989, 0x64904EF2, 71),
    "specular": ("vi_katana_specular_55280", 0xFFFEA29315C416DE, 0x73BF8331, 71),
}
DGTX_HEAD = 512


def check_layouts():
    for fmt, elem in ((71, 8), (72, 8), (77, 16), (83, 16), (98, 16), (99, 16)):
        for tile in (4096, 65536):
            lay = T.Layout(256, 256, 9, fmt, tile)
            levels = [
                bytes((j * 31 + i * 7) % 251 for j in range(lv.across * lv.down * elem))
                for i, lv in enumerate(lay.levels)
            ]
            raw = lay.tiled(levels)
            assert len(raw) == lay.size
            for i, expected in enumerate(levels):
                assert lay.untile(i, raw) == expected, (fmt, tile, i)


def check_dgtex():
    pools = {}
    for spec in B.TEXTURES.values():
        rel = spec[7]
        if rel not in pools:
            pool_path = Path(B.DEFAULT_GAME) / rel
            assert pool_path.is_file(), f"stock template pool not found: {pool_path}"
            pools[rel] = T.read_stock_pool(pool_path, rel)
    for logical, (name, key, nh, fmt) in EXPECTED.items():
        assert B.hashes(VISE, name) == (key, nh), f"{logical}: name/hash expectations are stale"
        rel = B.TEXTURES[logical][7]
        pool = pools[rel]
        assert key > pool["keys"][-1], f"{logical}: added key must sort after the pool's last key"
        import re
        m = re.search(r"_(\d+)_(\d+)\.[^.]+$", Path(rel).name)
        if m:
            assert (key & int(m.group(2))) == int(m.group(1)), f"{logical}: key does not belong to shard {rel}"
        path = ROOT / "plugins" / "texswap" / f"{logical}.dgtex"
        d = path.read_bytes()
        assert d[:4] == b"DGTX" and len(d) >= DGTX_HEAD
        version, action, align, hkey = struct.unpack_from("<IIIQ", d, 4)
        assert (version, action, align, hkey) == (2, 2, 4096, key), (logical, version, action, align, hex(hkey))
        rec = d[24:40]
        tkey = B.TEXTURES[logical][6]
        template = pool["records"][pool["index_of"][tkey]]
        tinfo = T.descriptor_fields(struct.unpack_from("<III", template))
        info = T.descriptor_fields(struct.unpack_from("<III", rec))
        assert (info["width"], info["height"], info["mips"], info["format"], info["dimension"], info["depth"], info["mode"]) == (
            256, 256, 7, fmt, 1, 1, 4
        )
        assert info["base"] is None, "dgtex record must have its address cleared"
        expected_rec = bytearray(template)
        struct.pack_into("<I", expected_rec, 8, struct.unpack_from("<I", expected_rec, 8)[0] & ~0x1FFFFF)
        assert rec == bytes(expected_rec), f"{logical}: record does not match stock template"
        size, npieces = struct.unpack_from("<II", d, 40)
        pieces = list(struct.unpack_from(f"<{npieces}I", d, 48))
        plen = struct.unpack_from("<H", d, 176)[0]
        rel_dgtex = d[178:178 + plen].decode("ascii")
        assert rel_dgtex == rel and 1 <= npieces <= 32
        assert all(p > 0 and p % 4096 == 0 for p in pieces)
        assert sum(pieces) == size == len(d) - DGTX_HEAD
        lay = T.Layout(256, 256, 7, fmt, align)
        assert size == lay.size == 45056
        # Decode the largest mip (BC1) and compare RGB with the resized source PNG.
        raw = d[DGTX_HEAD:]
        lv0 = lay.untile(0, raw)
        img = np.asarray(Image.frombuffer("RGBA", (256, 256), lv0, "bcn", 1).convert("RGB"), dtype=float)
        src = np.asarray(Image.open(B.TEX_DIR / B.TEXTURES[logical][1]).convert("RGB").resize((256, 256), Image.LANCZOS), dtype=float)
        mae = float(np.abs(img - src).mean())
        assert mae < 24.0, f"{logical}: decoded level 0 differs too much from source (MAE {mae:.2f})"


def check_zdr():
    zdr_path = ROOT / "mods" / "stream" / "addon" / "vi_katana_prop.zdr"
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
        _name, key, nh, _fmt = EXPECTED[logical]
        assert zdr.u64(r.sys, asset + 8) == key, logical
        assert zdr.u32(r.sys, asset - 8) == nh, logical
    lod0 = dr.lods[0]
    assert lod0 and lod0[0].shaders and lod0[0].shaders[0] == 0
    assert any(g.vertices >= 2169 for g in lod0[0].geometries)


def main():
    check_layouts()
    check_dgtex()
    check_zdr()
    print("katana PBR self-checks OK: layout roundtrip, dgtex template/key/pieces/BC7 decode, zdr shader slots")


if __name__ == "__main__":
    main()
