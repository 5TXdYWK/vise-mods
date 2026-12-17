"""Build the PBR katana prop and its texture-pool patch.

Pipeline:
  1. tools/katana_pbr.py generates the PBR maps (base colour, normal, ORM, spec/gloss).
  2. VISE stream_prop.py transplants the katana OBJ onto the vanilla action-camera donor
     geometry (default stock-model replacement, no palette).
  3. The donor shader's DiffuseTex/SpecularTex/BumpTex keys are pointed at three new
     textures appended to a patched copy of GTA VI's small `ui/platform.ttpf` pool;
     names get a `_N` suffix when needed so their keys sort after the stock pool's last key.
  4. The patched pool is written to `mods/ttdb/platform.ttpf` for the game's
     `data/ttdb/ui/platform.ttpf` (the stock platform texture is preserved inside the pool).

Outputs:
  mods/stream/prop_am_camera_action_01a.zdr   (or addon/<name>.zdr with --addon)
  mods/ttdb/platform.ttpf                    (unless --no-pool)
"""
import argparse
import importlib
import os
import struct
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
DEFAULT_VISE = (ROOT / ".." / "VISE").resolve()
DEFAULT_DONOR_DR = (ROOT / ".." / "_work" / "donor" / "Prop_Am_Camera_Action_01a.#dr").resolve()
DEFAULT_DONOR_TYP = (ROOT / ".." / "_work" / "donor" / "am_electronics.#typ").resolve()
DEFAULT_POOL_BASE = Path(r"C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\ui\platform.ttpf.vikatana-orig")
DEFAULT_OBJ = ROOT / "assets" / "katana" / "frost_spirit.obj"
TEX_DIR = ROOT / "assets" / "katana" / "textures"

sys.path.insert(0, str(HERE))
import katana_pbr  # noqa: E402

ttpf_pool = importlib.import_module("ttpf" + "_pool")

DIFFUSE_TEX = 0xC8E8C282
SPECULAR_TEX = 0xC6F46E79
BUMP_TEX = 0x1E77BF4C

# logical name -> (texture name for hashes, PNG, DXGI format, is normal map, pool surface mode, mips)
# 1K stock textures use 9 mips; BC1 sRGB uses 4 KiB tiles (mode 4), BC3/BC5 use 64 KiB tiles (mode 0).
TEXTURES = {
    "basecolor": ("vi_katana_basecolor", "frost_spirit_basecolor.png", 72, False, 4, 9),  # BC1_UNORM_SRGB
    "normal": ("vi_katana_normal", "frost_spirit_normal.png", 83, True, 0, 9),            # BC5_UNORM
    "specular": ("vi_katana_specular", "frost_spirit_specular.png", 77, False, 0, 9),     # BC3_UNORM (A=gloss)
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
    ap.add_argument("--pool-out", default=str(ROOT / "mods" / "ttdb" / "platform.ttpf"), help="output patched texture pool")
    ap.add_argument("--pool-base", default=str(DEFAULT_POOL_BASE), help="original stock ui/platform.ttpf backup to extend")
    ap.add_argument("--no-pool", action="store_true", help="skip the texture-pool patch (only build the .zdr)")
    ap.add_argument("--no-regenerate-maps", action="store_true", help="use existing PBR PNGs instead of regenerating them")
    ap.add_argument("--source-m", default=str(katana_pbr.DEFAULT_SOURCE_M), help="Skyrim _m DDS used for detail variation (optional)")
    ap.add_argument("--name", default="frost_spirit")
    ap.add_argument("--donor-model", default="prop_am_camera_action_01a")
    ap.add_argument("--addon", action="store_true", help="write addon/<name>.zdr/.ztyp instead of replacing the donor model")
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

    base_data = None
    if not a.no_pool:
        base_path = Path(a.pool_base)
        if not base_path.is_file():
            raise SystemExit(f"stock texture pool not found: {base_path} (pass --pool-base, or --no-pool)")
        base_data = base_path.read_bytes()
        base_keys = ttpf_pool.parse_pool(base_data)[3]
        taken = set(base_keys)
        last_key = base_keys[-1] if base_keys else -1
        for logical, spec in TEXTURES.items():
            base_key, _ = hashes(vise, spec[0])
            if base_key in taken:
                raise SystemExit(f"--pool-base already contains katana texture {spec[0]!r}; pass the original stock platform.ttpf backup")
    else:
        taken, last_key = set(), -1

    tex_specs = {}
    for logical, (tname, png, fmt, is_normal, mode, mips) in TEXTURES.items():
        n = 0
        while True:
            name = tname if n == 0 else f"{tname}_{n}"
            key, name_hash = hashes(vise, name)
            if key > last_key and key not in taken:
                break
            n += 1
        taken.add(key)
        tex_specs[logical] = {
            "name": name, "png": TEX_DIR / png, "format": fmt, "normal": is_normal,
            "mode": mode, "mips": mips, "key": key, "name_hash": name_hash,
        }
        if not tex_specs[logical]["png"].is_file():
            raise SystemExit(f"missing PBR texture: {tex_specs[logical]['png']}")

    # 1) Build the palette-free katana .zdr on the donor geometry (own OBJ UVs on shader 0).
    cmd = [
        sys.executable, "-I", str(stream_prop),
        "--obj", a.obj,
        "--out", a.out,
        "--donor-dr", a.donor_dr,
        "--donor-typ", a.donor_typ,
        "--donor-model", a.donor_model,
    ]
    if a.addon:
        cmd += ["--name", a.name]
    else:
        cmd += ["--replace"]
    print(" ".join('"' + c + '"' if " " in c else c for c in cmd))
    if a.blue_print:
        return
    r = subprocess.run(cmd)
    if r.returncode != 0:
        raise SystemExit(r.returncode)

    zdr_path = Path(a.out) / ("addon" / f"{a.name}.zdr" if a.addon else f"{a.donor_model}.zdr")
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
        additions = []
        for logical in ("basecolor", "normal", "specular"):
            s = tex_specs[logical]
            w, h, mips, fmt, mode, raw = ttpf_pool.encode_texture(
                s["png"], s["format"], mips=s["mips"], normal_map=s["normal"], mode=s["mode"]
            )
            additions.append({"key": s["key"], "width": w, "height": h, "mips": mips, "format": fmt, "mode": mode, "raw": raw})
            print(f"texture {s['name']}: key 0x{s['key']:016X}, nameHash 0x{s['name_hash']:08X}, {w}x{h} {mips} mips fmt {fmt} mode {mode}, {len(raw)} B")
        pool = ttpf_pool.extend_pool(base_data, additions)
        out_pool = Path(a.pool_out)
        out_pool.parent.mkdir(parents=True, exist_ok=True)
        out_pool.write_bytes(pool)
        print("patched texture pool written:", out_pool, f"({len(pool)} bytes)")

    if a.addon:
        print(f"add-on mode: set PROP_MODELS = {{ \"{a.name}\" }} in scripts/vi_katana.luau")
    else:
        print("replacement zdr written:", zdr_path)


if __name__ == "__main__":
    main()
