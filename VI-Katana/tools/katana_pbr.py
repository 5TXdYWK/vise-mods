"""Build the katana's full PBR texture set from the source Third-Era maps and OBJ material masks.

Inputs (in assets/katana):
  textures/frost_spirit_d.png   original diffuse atlas (1024x1024)
  textures/frost_spirit_n.png   original tangent-space normal map
  frost_spirit.obj              UVs + grip/guard/blade material groups

Outputs (textures/):
  frost_spirit_basecolor.png    RGB albedo
  frost_spirit_normal.png       RGB OpenGL-style tangent normal (as authored, reuse)
  frost_spirit_roughness.png    grayscale roughness
  frost_spirit_metallic.png     grayscale metallic
  frost_spirit_ao.png           grayscale ambient occlusion
  frost_spirit_orm.png          R=AO, G=roughness, B=metallic (glTF-style packed)
  frost_spirit_specular.png     GTA-style RGBA specular (RGB F0/spec colour, A gloss=1-roughness)

The source `_m.dds` spec/gloss mask is used for micro-variation. The skyrim source
map lives in `_work/assets/weapons/textures/74_w/nodachis/daenodachi_m.dds` or next
to the source DDS files when present; if it is absent the PBR maps still build
from the material masks and diffuse luminance.
"""
import argparse
import os
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
ASSETS = ROOT / "assets" / "katana"
TEX = ASSETS / "textures"
DEFAULT_SOURCE_M = ROOT.parent / "_work" / "assets" / "weapons" / "textures" / "74_w" / "nodachis" / "daenodachi_m.dds"

# Material groups used by frost_spirit.obj (assigned by katana_obj.py).
MATERIALS = ("frost_spirit_blade", "frost_spirit_guard", "frost_spirit_grip")


def read_obj_material_masks(obj_path: Path, size: int) -> dict:
    """Rasterise each material's UV triangles into a 0..1 mask."""
    verts, uvs = [], []
    faces = {m: [] for m in MATERIALS}
    cur = None
    for line in obj_path.read_text(encoding="utf-8", errors="replace").splitlines():
        p = line.split()
        if not p:
            continue
        if p[0] == "v":
            verts.append(tuple(float(x) for x in p[1:4]))
        elif p[0] == "vt":
            uvs.append(tuple(float(x) for x in p[1:3]))
        elif p[0] == "usemtl" and len(p) > 1:
            cur = p[1]
        elif p[0] == "f" and cur in faces:
            corners = []
            for tok in p[1:]:
                parts = tok.split("/")
                vi = int(parts[0]) - 1
                ti = int(parts[1]) - 1 if len(parts) > 1 and parts[1] else vi
                corners.append((vi, ti))
            for k in range(1, len(corners) - 1):
                faces[cur].append((corners[0], corners[k], corners[k + 1]))

    # The OBJ loader flips v (v_image = 1 - v_obj); match read_obj.
    def uv_px(ti):
        u, v = uvs[ti]
        return (u * size, (1.0 - v) * size)

    masks = {}
    for mat, tris in faces.items():
        im = Image.new("L", (size, size), 0)
        dr = ImageDraw.Draw(im)
        for tri in tris:
            pts = [uv_px(t[1]) for t in tri]
            dr.polygon(pts, fill=255)
        # Slight dilation so material IDs cover seams / bilinear filtering.
        arr = np.asarray(im.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.GaussianBlur(0.7)), dtype=np.float32) / 255.0
        masks[mat] = arr
    return masks


def normalize_masks(masks: dict) -> dict:
    total = sum(masks.values())
    total = np.where(total > 1e-5, total, 1.0)
    return {k: v / total for k, v in masks.items()}


def srgb_to_linear(c: np.ndarray) -> np.ndarray:
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def linear_to_srgb(c: np.ndarray) -> np.ndarray:
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1.0 / 2.4) - 0.055)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def load_source_m(path: Path | None, size: int) -> np.ndarray:
    if path is not None and path.is_file():
        im = Image.open(path).convert("RGB").resize((size, size), Image.LANCZOS)
        arr = np.asarray(im, dtype=np.float32) / 255.0
        # The Skyrim _m map is a spec/gloss mask; use its luminance.
        return arr.mean(axis=2)
    return np.zeros((size, size), dtype=np.float32)


def build(out_dir: Path = TEX, source_m: Path | None = DEFAULT_SOURCE_M) -> dict:
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    diffuse_path = TEX / "frost_spirit_d.png"
    normal_path = TEX / "frost_spirit_n.png"
    obj_path = ASSETS / "frost_spirit.obj"

    diff = Image.open(diffuse_path).convert("RGB")
    size = diff.size[0]
    if diff.size != (size, size):
        raise SystemExit(f"diffuse texture must be square, got {diff.size}")
    base_srgb = np.asarray(diff, dtype=np.float32) / 255.0
    base_lin = srgb_to_linear(base_srgb)

    normal_im = Image.open(normal_path).convert("RGB").resize((size, size), Image.LANCZOS)
    normal = np.asarray(normal_im, dtype=np.float32) / 255.0

    raw_masks = read_obj_material_masks(obj_path, size)
    masks = normalize_masks(raw_masks)
    blade, guard, grip = masks["frost_spirit_blade"], masks["frost_spirit_guard"], masks["frost_spirit_grip"]
    metal = np.clip(blade + guard, 0.0, 1.0)

    # The Source atlas is almost monochrome charcoal (mean ~21/255), which reads as flat grey
    # in game. Keep its engraved detail but relight the materials into readable metal/leather.
    lum = base_srgb.mean(axis=2)
    def detail_of(mask):
        sel = mask > 0.05
        if not sel.any():
            return np.zeros_like(lum)
        lo, hi = np.percentile(lum[sel], [8, 92])
        return np.clip((lum - lo) / max(float(hi - lo), 1e-4), 0.0, 1.0)
    d_blade, d_guard, d_grip = detail_of(blade), detail_of(guard), detail_of(grip)
    def ramp(d, lo, hi):
        lo, hi = np.array(lo, dtype=np.float32), np.array(hi, dtype=np.float32)
        return lo + (hi - lo) * d[..., None]
    base_lin = (
        blade[..., None] * ramp(d_blade, (0.06, 0.07, 0.09), (0.56, 0.64, 0.74))
        + guard[..., None] * ramp(d_guard, (0.10, 0.06, 0.025), (0.62, 0.43, 0.12))
        + grip[..., None] * ramp(d_grip, (0.018, 0.014, 0.012), (0.16, 0.11, 0.075))
    )
    base_srgb = linear_to_srgb(base_lin)

    m = load_source_m(source_m, size)
    m_norm = np.clip((m - m.min()) / max(1e-6, (m.max() - m.min())), 0.0, 1.0)
    # Source _m highlights engraved details / edges; use them to sharpen those areas.
    detail_boost = smoothstep(0.10, 0.65, m_norm)

    # Roughness: polished steel blade, slightly rougher brass guard, matte wrapped grip.
    rough = (
        blade * (0.26 - 0.14 * detail_boost)
        + guard * (0.34 - 0.12 * detail_boost)
        + grip * (0.74 - 0.10 * detail_boost)
    )
    # Tiny breakup from diffuse luminance keeps large flat surfaces from looking synthetic.
    lum = base_lin.mean(axis=2)
    rough += (0.5 - lum) * 0.05
    rough = np.clip(rough, 0.04, 0.97)

    # AO: subtle cavity darkening from the source mask + normal map's blue channel.
    nz = np.clip(normal[..., 2], 0.0, 1.0)
    ao = 1.0 - 0.18 * (1.0 - detail_boost) * metal - 0.10 * (1.0 - nz) * grip
    ao = np.clip(ao, 0.65, 1.0)

    # Metallic: blade/guard are metal, grip is dielectric.
    metallic = np.clip(blade * 0.98 + guard * 0.94, 0.0, 1.0)
    # Soften the material transition only where UV islands touch.
    metallic = np.clip(metallic, 0.0, 1.0)

    gloss = 1.0 - rough
    # Specular colour (F0):
    #  - metals: tinted by base colour, lifted with the _m highlight mask so dark steel still reflects
    #  - dielectric grip: ~4% grey
    metal_f0 = np.clip(base_lin * 1.25 + (0.10 + 0.38 * detail_boost)[..., None] * np.array([1.0, 1.0, 1.04], dtype=np.float32), 0.0, 1.0)
    dielectric_f0 = np.broadcast_to(np.array([0.04, 0.04, 0.04], dtype=np.float32), base_lin.shape).copy()
    spec_lin = dielectric_f0 * (1.0 - metallic[..., None]) + metal_f0 * metallic[..., None]
    spec_lin = np.clip(spec_lin, 0.0, 1.0)

    # Save standard PBR maps (sRGB for colour, linear for data maps).
    Image.fromarray(np.round(linear_to_srgb(base_lin) * 255.0).astype(np.uint8), "RGB").save(out_dir / "frost_spirit_basecolor.png")
    normal_im.save(out_dir / "frost_spirit_normal.png")
    Image.fromarray(np.round(rough * 255.0).astype(np.uint8), "L").save(out_dir / "frost_spirit_roughness.png")
    Image.fromarray(np.round(metallic * 255.0).astype(np.uint8), "L").save(out_dir / "frost_spirit_metallic.png")
    Image.fromarray(np.round(ao * 255.0).astype(np.uint8), "L").save(out_dir / "frost_spirit_ao.png")

    orm = np.stack([ao, rough, metallic], axis=-1)
    Image.fromarray(np.round(np.clip(orm, 0, 1) * 255.0).astype(np.uint8), "RGB").save(out_dir / "frost_spirit_orm.png")

    # GTA's SpecularTex convention: RGB = specular/F0 colour, A = gloss (smoothness).
    spec_rgba = np.concatenate([spec_lin, gloss[..., None]], axis=-1)
    Image.fromarray(np.round(np.clip(spec_rgba, 0, 1) * 255.0).astype(np.uint8), "RGBA").save(out_dir / "frost_spirit_specular.png")

    return {
        "size": size,
        "maps": ["basecolor", "normal", "roughness", "metallic", "ao", "orm", "specular"],
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", default=str(TEX), help="output texture directory")
    ap.add_argument("--source-m", default=str(DEFAULT_SOURCE_M), help="Skyrim _m spec/gloss DDS (optional)")
    a = ap.parse_args()
    sm = Path(a.source_m) if a.source_m else None
    r = build(Path(a.out), sm)
    print(f"wrote PBR maps ({r['size']}px) to {a.out}: " + ", ".join(r["maps"]))


if __name__ == "__main__":
    main()
