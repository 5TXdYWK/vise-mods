"""Build the PBR katana prop and its runtime texture files (.dgtex).

Pipeline:
  1. tools/katana_pbr.py generates the PBR maps (base colour, normal, ORM, spec/gloss).
  2. VISE stream_prop.py transplants the katana OBJ onto the vanilla action-camera donor
     geometry (default stock-model replacement, no palette).
  3. Each texture becomes a .dgtex ADD file for the texswap VISE plugin, using a stock
     `ttdb_weapons.ttpf` texture as the record template. Names get a `_N` suffix until
     their 64-bit key sorts after the target pool's last key.
  4. The donor shader's DiffuseTex/SpecularTex/BumpTex keys are pointed at those textures.

Outputs:
  mods/stream/prop_am_camera_action_01a.zdr   (or addon/<name>.zdr with --addon)
  plugins/texswap/{basecolor,normal,specular}.dgtex  (unless --no-pool)
"""
import argparse
import importlib
import os
import re
import struct
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
DEFAULT_VISE = (ROOT / ".." / "VISE").resolve()
DEFAULT_DONOR_DR = (ROOT / ".." / "_work" / "donor" / "Prop_Am_Camera_Action_01a.#dr").resolve()
DEFAULT_DONOR_TYP = (ROOT / ".." / "_work" / "donor" / "am_electronics.#typ").resolve()
DEFAULT_GAME = Path(r"C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK")
PROPS_POOL_1 = r"data\ttdb\props\ttdb_props_1_3.ttpf"
PROPS_POOL_2 = r"data\ttdb\props\ttdb_props_2_3.ttpf"
DEFAULT_OBJ = ROOT / "assets" / "katana" / "frost_spirit.obj"
TEX_DIR = ROOT / "assets" / "katana" / "textures"

sys.path.insert(0, str(HERE))
import katana_pbr  # noqa: E402

ttpf_pool = importlib.import_module("ttpf" + "_pool")

DIFFUSE_TEX = 0xC8E8C282
SPECULAR_TEX = 0xC6F46E79
BUMP_TEX = 0x1E77BF4C

# logical name -> (name base, PNG, DXGI format, is normal map, surface mode, mips, template key, target pool)
# Use the donor slots' own original stock texture records as templates (exactly like
# gta6-texture-swap's `make add SEL=IMAGE` default): 256x256, 7 mips, BC1, mode 4 in
# ttdb_props_1_3 (DiffuseTex/BumpTex) and ttdb_props_2_3 (SpecularTex). Renamed keys must
# also satisfy the store shard: key & shard_n == shard_i.
TEXTURES = {
    "basecolor": ("vi_katana_basecolor", "frost_spirit_basecolor.png", 72, False, 4, 7, 0xE4311782DAE8CAB1, PROPS_POOL_1),
    "normal": ("vi_katana_normal", "frost_spirit_normal.png", 71, True, 4, 7, 0x4F0E7BD68C5AD561, PROPS_POOL_1),
    "specular": ("vi_katana_specular", "frost_spirit_specular.png", 71, False, 4, 7, 0xFB9893DAE764618E, PROPS_POOL_2),
}
SLOTS = {
    DIFFUSE_TEX: "basecolor",
    SPECULAR_TEX: "specular",
    BUMP_TEX: "normal",
}


def hashes(vise: Path, name: str):
    sys.path.insert(0, str(vise / "scripts" / "stream-prop"))
    import rhash  # noqa: E402
    return rhash.mm3_64(name), rhash.joaat(name)


def patch_zdr_texture_keys(data: bytes, mapping: dict) -> bytes:
    """Point shader 0's texture slots at the given keys. mapping: {param_hash: (key64, name_hash32)}."""
    import rsc8
    import zdr
    import drawable_write as dw

    magic, version, sys_flags, gfx_flags = struct.unpack_from("<4I", data, 0)
    if magic != rsc8.MAGIC:
        raise SystemExit("not an RSC8 drawable")
    sys_size = sys_flags & rsc8.SYSTEM_SIZE_MASK
    r = zdr.Resource(data[rsc8.HEADER_SIZE:], sys_size)
    dr = zdr.Drawable(r)
    shaders = r.sp(dr.group + 16)
    shader0 = r.sp(shaders)
    recs = dw.texture_records(r, shader0)
    for param, (key, name_hash) in mapping.items():
        asset = recs.get(param)
        if asset is None:
            raise SystemExit(f"shader 0 has no filled texture slot {param:08X}")
        if zdr.u32(r.sys, asset - 16) != 6 or zdr.u32(r.sys, asset - 4) != 0:
            raise SystemExit(f"slot {param:08X}: unexpected texture asset header")
        # TextureReference: asset-8 is the 32-bit name hash (joaat), asset+8 the 64-bit pool key.
        struct.pack_into("<I", r.sys, asset - 8, name_hash)
        struct.pack_into("<Q", r.sys, asset + 8, key)
    return bytes(data[:rsc8.HEADER_SIZE]) + bytes(r.sys) + bytes(r.gfx)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--donor-dr", default=str(DEFAULT_DONOR_DR), help="decoded stock prop drawable (Prop_Am_Camera_Action_01a.#dr)")
    ap.add_argument("--donor-typ", default=str(DEFAULT_DONOR_TYP), help="decoded donor archetype file (am_electronics.#typ)")
    ap.add_argument("--vise", default=str(DEFAULT_VISE), help="VISE repository root (contains scripts/stream-prop)")
    ap.add_argument("--obj", default=str(DEFAULT_OBJ), help="katana OBJ")
    ap.add_argument("--out", default=str(ROOT / "mods" / "stream"), help="stream output folder for the .zdr")
    ap.add_argument("--game", default=str(DEFAULT_GAME), help="GTA VI game folder (for the stock template pool)")
    ap.add_argument("--dgtex-out", default=str(ROOT / "plugins" / "texswap"), help="output folder for .dgtex texture files")
    ap.add_argument("--no-pool", action="store_true", help="skip writing .dgtex texture files (only build the .zdr)")
    ap.add_argument("--no-regenerate-maps", action="store_true", help="use existing PBR PNGs instead of regenerating them")
    ap.add_argument("--source-m", default=str(katana_pbr.DEFAULT_SOURCE_M), help="Skyrim _m DDS used for detail variation (optional)")
    ap.add_argument("--name", default="vi_katana_prop", help="new cloned model name (written under mods/stream/addon/)")
    ap.add_argument("--donor-model", default="prop_am_camera_action_01a")
    ap.add_argument("--blue-print", action="store_true", help="print the stream_prop.py command and exit")
    a = ap.parse_args()

    vise = Path(a.vise).resolve()
    stream_prop = vise / "scripts" / "stream-prop" / "stream_prop.py"
    if not stream_prop.is_file():
        raise SystemExit("stream_prop.py not found at " + str(stream_prop))
    for label, p in (("donor drawable", Path(a.donor_dr)), ("donor archetype", Path(a.donor_typ)), ("katana OBJ", Path(a.obj))):
        if not p.is_file():
            raise SystemExit(f"{label} not found: {p}")

    if not a.no_regenerate_maps:
        katana_pbr.build(TEX_DIR, Path(a.source_m) if a.source_m else None)
        print("PBR maps regenerated in", TEX_DIR)

    pools = {}
    if not a.no_pool:
        for rel in sorted({spec[7] for spec in TEXTURES.values()}):
            pool_path = Path(a.game) / rel
            if not pool_path.is_file():
                raise SystemExit(f"stock texture pool not found: {pool_path} (pass --game, or --no-pool)")
            pools[rel] = ttpf_pool.read_stock_pool(pool_path, rel)
        for logical, spec in TEXTURES.items():
            tkey, rel = spec[6], spec[7]
            pool = pools[rel]
            if tkey not in pool["index_of"]:
                raise SystemExit(f"template texture {tkey:016X} for {logical} is not in {rel}")
            rec = pool["records"][pool["index_of"][tkey]]
            info = ttpf_pool.descriptor_fields(struct.unpack_from("<III", rec))
            want = (256, 256, spec[5], spec[2], spec[4], 1, 1)
            got = (info["width"], info["height"], info["mips"], info["format"], info["mode"], info["dimension"], info["depth"])
            if got != want:
                raise SystemExit(f"template {tkey:016X} shape {got} does not match {logical} spec {want}")

    def shard_of(rel):
        m = re.search(r"_(\d+)_(\d+)\.[^.]+$", Path(rel).name)
        return (int(m.group(1)), int(m.group(2))) if m else None

    tex_specs = {}
    for logical, (tname, png, fmt, is_normal, mode, mips, tkey, rel) in TEXTURES.items():
        pool = pools.get(rel)
        taken = set(pool["keys"]) if pool else set()
        last_key = pool["keys"][-1] if pool and pool["keys"] else -1
        shard = shard_of(rel)
        n = 0
        while True:
            name = tname if n == 0 else f"{tname}_{n}"
            key, name_hash = hashes(vise, name)
            if key > last_key and key not in taken and (shard is None or (key & shard[1]) == shard[0]):
                break
            n += 1
        tex_specs[logical] = {
            "name": name, "png": TEX_DIR / png, "format": fmt, "normal": is_normal,
            "mode": mode, "mips": mips, "key": key, "name_hash": name_hash,
            "template_key": tkey, "pool_rel": rel, "pool": pool,
        }
        if not tex_specs[logical]["png"].is_file():
            raise SystemExit(f"missing PBR texture: {tex_specs[logical]['png']}")

    # 1) Build a cloned palette-free katana .zdr named <name>, with the donor archetype
    # file overridden to add <name> (mods/stream/am_electronics.ztyp). A new model name
    # avoids the stock prop's preloaded/cached bindings.
    cmd = [
        sys.executable, "-I", str(stream_prop),
        "--obj", a.obj,
        "--out", a.out,
        "--donor-dr", a.donor_dr,
        "--donor-typ", a.donor_typ,
        "--donor-model", a.donor_model,
        "--name", a.name,
        "--stock-typ",
    ]
    print(" ".join('"' + c + '"' if " " in c else c for c in cmd))
    if a.blue_print:
        return
    r = subprocess.run(cmd)
    if r.returncode != 0:
        raise SystemExit(r.returncode)

    zdr_path = Path(a.out) / "addon" / f"{a.name}.zdr"
    if not zdr_path.is_file():
        raise SystemExit("stream_prop.py did not write " + str(zdr_path))

    # 2) Point shader 0 texture slots at our pool keys.
    patched = patch_zdr_texture_keys(
        zdr_path.read_bytes(),
        {param: (tex_specs[logical]["key"], tex_specs[logical]["name_hash"]) for param, logical in SLOTS.items()},
    )
    zdr_path.write_bytes(patched)
    print("patched texture slots in", zdr_path)

    if not a.no_pool:
        dgtex_out = Path(a.dgtex_out)
        for logical in ("basecolor", "normal", "specular"):
            s = tex_specs[logical]
            pool = s["pool"]
            rec = pool["records"][pool["index_of"][s["template_key"]]]
            w, h, mips, fmt, mode, raw = ttpf_pool.encode_texture(
                s["png"], s["format"], mips=s["mips"], normal_map=s["normal"], mode=s["mode"], size=(256, 256)
            )
            tile = 65536 if ((mode >> 1) & 0xF) == 0 else 4096
            lay = ttpf_pool.Layout(w, h, mips, fmt, tile)
            if len(raw) != lay.size:
                raise SystemExit(f"{logical}: encoded size {len(raw)} != layout size {lay.size}")
            pieces = ttpf_pool.template_pieces(pool, rec, lay.size) or ttpf_pool.level_pieces(lay)
            out = dgtex_out / f"{logical}.dgtex"
            ttpf_pool.write_dgtex(out, s["key"], rec, lay.tile, s["pool_rel"], raw, pieces)
            print(f"{out}: adds {s['name']} key 0x{s['key']:016X} nameHash 0x{s['name_hash']:08X} "
                  f"{w}x{h} {mips} mips fmt {fmt} mode {mode} pieces {pieces} ({len(raw)} B)")

    print(f"cloned model written: {zdr_path} (set PROP_MODELS = {{ \"{a.name}\" }} in scripts/vi_katana.luau)")


if __name__ == "__main__":
    main()
