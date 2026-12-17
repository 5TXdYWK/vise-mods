"""Minimal Skyrim SE (NIF 20.2.0.7, user 12, stream 100) BSTriShape -> OBJ/MTL converter.

Self-contained reader for the subset used by Weapons of the Third-Era weapons:
BSFadeNode/BSTriShape/BSLightingShaderProperty/BSEffectShaderProperty/BSShaderTextureSet.
Does not handle skinning, collision, or other stream versions.

usage: python nif_to_obj.py <in.nif> <out_dir> <textures_root> [--name base]
       python nif_to_obj.py --inspect <in.nif>
"""
import json
import os
import struct
import sys

from PIL import Image

UV_FLIP = True  # NIF/Gamebryo UV origin is top-left; OBJ texture origin is bottom-left.


class Bin:
    def __init__(self, d, p=0):
        self.d = d; self.p = p

    def u8(self): v = self.d[self.p]; self.p += 1; return v
    def u16(self): v = struct.unpack_from("<H", self.d, self.p)[0]; self.p += 2; return v
    def i32(self): v = struct.unpack_from("<i", self.d, self.p)[0]; self.p += 4; return v
    def u32(self): v = struct.unpack_from("<I", self.d, self.p)[0]; self.p += 4; return v
    def u64(self): v = struct.unpack_from("<Q", self.d, self.p)[0]; self.p += 8; return v
    def f32(self): v = struct.unpack_from("<f", self.d, self.p)[0]; self.p += 4; return v
    def h(self): v = struct.unpack_from("<e", self.d, self.p)[0]; self.p += 2; return v
    def vec(self, n): return [self.f32() for _ in range(n)]
    def nistr(self, sz=4):
        fmt = {1: "<B", 2: "<H", 4: "<I"}[sz]
        n = struct.unpack_from(fmt, self.d, self.p)[0]; self.p += sz
        if n == 0: return ""
        b = self.d[self.p:self.p + n]; self.p += n
        return b.rstrip(b"\0").decode("utf-8", "replace")
    def nistr_ref(self): return self.u32()


def parse_nif(path):
    d = open(path, "rb").read()
    b = Bin(d, 0)
    nl = d.index(b"\n") + 1
    magic = d[:nl].decode("ascii", "replace").strip()
    b.p = nl
    version = b.u32(); endian = b.u8(); user = b.u32(); num_blocks = b.u32(); stream = b.u32()
    assert version == 0x14020007, hex(version)
    assert endian == 1 and user == 12 and stream == 100, (endian, user, stream)
    creator = b.nistr(1); exp1 = b.nistr(1); exp2 = b.nistr(1)
    if stream == 130: exp3 = b.nistr(1)
    num_types = b.u16()
    types = [b.nistr(4) for _ in range(num_types)]
    type_idx = [b.u16() for _ in range(num_blocks)]
    sizes = [b.u32() for _ in range(num_blocks)]
    num_strings = b.u32(); max_len = b.u32()
    strings = [b.nistr(4) for _ in range(num_strings)]
    num_groups = b.u32()
    groups = [b.u32() for _ in range(num_groups)]
    starts = []
    p = b.p
    for s in sizes:
        starts.append(p); p += s
    assert p <= len(d) and len(d) - p <= 1024, (p, len(d))  # trailing root refs footer
    blocks = [{"index": i, "type": types[type_idx[i]], "start": starts[i], "size": sizes[i]} for i in range(num_blocks)]
    return {"magic": magic, "version": version, "user": user, "stream": stream, "creator": creator,
            "blocks": blocks, "strings": strings, "data": d}


def string_at(nif, idx):
    s = nif["strings"]
    return s[idx] if 0 <= idx < len(s) else ""


def parse_texture_set(nif, blk):
    # stream 100 stores the 9 texture paths inline as u32-length-prefixed strings.
    b = Bin(nif["data"], blk["start"])
    n = b.u32()
    return [b.nistr(4) for _ in range(n)]


def parse_lighting(nif, blk):
    """BSLightingShaderProperty for user 12 / stream 100 (flags + UV fields are present)."""
    b = Bin(nif["data"], blk["start"])
    shader_type = b.u32()
    name = string_at(nif, b.u32())
    extra = [b.i32() for _ in range(b.u32())]
    b.i32()  # controller
    flags = b.u32(); sf2 = b.u32()  # 0x82400301, 0x00008001
    uv_offset = b.vec(2); uv_scale = b.vec(2)
    tex_ref = b.i32()
    emissive = b.vec(3); emissive_mult = b.f32(); clamp = b.u32()
    alpha = b.f32(); refraction = b.f32(); gloss = b.f32(); spec = b.vec(3)
    spec_str = b.f32(); soft = b.f32(); rim = b.f32()
    return {"shaderType": shader_type, "name": name, "shaderFlags1": flags, "shaderFlags2": sf2,
            "uvOffset": uv_offset, "uvScale": uv_scale, "textureSetRef": tex_ref,
            "emissiveColor": emissive, "emissiveMultiple": emissive_mult, "textureClampMode": clamp,
            "alpha": alpha, "glossiness": gloss, "specularColor": spec, "specularStrength": spec_str,
            "rimlightPower": rim}


def parse_effect(nif, blk):
    # BSEffectShaderProperty in these files embeds a 30-byte inline source texture; exact field tail is
    # not needed for the opaque base mesh, so only recover inline .dds paths.
    import re
    raw = nif["data"][blk["start"]:blk["start"] + blk["size"]]
    out = {"inlineTextures": [m.group().decode("ascii", "replace") for m in re.finditer(rb"[A-Za-z0-9_\\/.: -]+\.dds", raw)]}
    return out


def parse_tri_shape(nif, blk, tex_sets, shaders, effects):
    raw = nif["data"][blk["start"]:blk["start"] + blk["size"]]
    b = Bin(raw, 0)
    name = string_at(nif, b.u32())
    n_extra = b.u32(); extra = [b.i32() for _ in range(n_extra)]
    controller = b.i32()
    flags = b.u32()
    translation = b.vec(3)
    rotation = b.vec(9)  # 3x3 row-major
    scale = b.f32()
    collision = b.i32()
    center = b.vec(3); radius = b.f32()
    skin_ref = b.i32()
    shader_ref = b.i32()
    alpha_ref = b.i32()
    vdesc = b.u64()
    vflags = (vdesc >> 44) & 0xFFFF
    main_size = ((vdesc & 0xFF00) >> 8) * 4
    num_tri = b.u16(); num_vert = b.u16(); data_size = b.u32()
    has_uv = bool(vflags & 0x2); has_normal = bool(vflags & 0x8); has_tangent = bool(vflags & 0x10)
    has_color = bool(vflags & 0x20); skinned = bool(vflags & 0x40); eye = bool(vflags & 0x100)
    assert vflags & 0x1, "no positions"
    assert not skinned, "skinned BSTriShape not supported by this minimal converter"
    verts0 = b.p
    vdata = []
    for _ in range(num_vert):
        main_start = b.p
        if main_size <= 16:
            pos = b.vec(3); b.f32()  # bitangentX
        else:
            pos = b.vec(3)
            extra_n = (main_size - 16) // 4
            for _ in range(extra_n): b.f32()
            b.f32()
        assert b.p - main_start == main_size, (b.p - main_start, main_size)
        uv = (b.h(), b.h()) if has_uv else (0.0, 0.0)
        if has_normal:
            nx, ny, nz, by = b.u8(), b.u8(), b.u8(), b.u8()
            normal = (nx / 255.0 * 2 - 1, ny / 255.0 * 2 - 1, nz / 255.0 * 2 - 1)
        else:
            normal = (0.0, 0.0, 1.0)
        if has_tangent:
            b.p += 4
        color = tuple(b.u8() for _ in range(4)) if has_color else (255, 255, 255, 255)
        if eye: b.p += 4
        vdata.append((pos, uv, normal, color))
    tris = []
    for _ in range(num_tri):
        tris.append((b.u16(), b.u16(), b.u16()))
    particle_size = b.u32() if (nif["user"] == 12 and nif["stream"] == 100) else 0
    end = b.p + particle_size
    assert end == len(raw), (name, end, len(raw), hex(b.p), hex(len(raw)))
    shader = shaders.get(shader_ref)
    texs = []
    if shader is not None:
        texs = tex_sets.get(shader["textureSetRef"], [])
    elif shader_ref in effects:
        texs = effects[shader_ref].get("inlineTextures", [])
    return {"name": name, "flags": flags, "translation": translation, "rotation": rotation, "scale": scale,
            "shaderRef": shader_ref, "alphaRef": alpha_ref, "vdesc": hex(vdesc), "vflags": hex(vflags),
            "numTriangles": num_tri, "numVertices": num_vert, "dataSize": data_size,
            "vertices": vdata, "triangles": tris, "shader": shader, "textures": texs}


def parse_all(path):
    nif = parse_nif(path)
    nblocks = len(nif["blocks"])
    tex_sets = {}; shaders = {}; effects = {}
    for blk in nif["blocks"]:
        if blk["type"] == "BSShaderTextureSet":
            tex_sets[blk["index"]] = parse_texture_set(nif, blk)
    for blk in nif["blocks"]:
        if blk["type"] == "BSLightingShaderProperty":
            shaders[blk["index"]] = parse_lighting(nif, blk)
        elif blk["type"] == "BSEffectShaderProperty":
            try:
                effects[blk["index"]] = parse_effect(nif, blk)
            except Exception as ex:
                effects[blk["index"]] = {"error": str(ex)}
    shapes = [parse_tri_shape(nif, blk, tex_sets, shaders, effects) for blk in nif["blocks"] if blk["type"] == "BSTriShape"]
    return nif, shapes, tex_sets, shaders, effects


def xform(p, tr, rot, sc):
    x, y, z = p
    # row-major rotation; scale applied to local vertex first.
    return (sc * (rot[0] * x + rot[1] * y + rot[2] * z) + tr[0],
            sc * (rot[3] * x + rot[4] * y + rot[5] * z) + tr[1],
            sc * (rot[6] * x + rot[7] * y + rot[8] * z) + tr[2])


def rot_dir(n, rot):
    x, y, z = n
    return (rot[0] * x + rot[1] * y + rot[2] * z,
            rot[3] * x + rot[4] * y + rot[5] * z,
            rot[6] * x + rot[7] * y + rot[8] * z)


def safe_name(s):
    return "".join(c if c.isalnum() or c in "._-" else "_" for c in s) or "tex"


def find_texture(tex_root, rel):
    rel = rel.replace("/", "\\").strip().strip('"')
    if not rel: return None
    cand = os.path.join(tex_root, rel)
    return cand if os.path.isfile(cand) else None


def convert_dds(src, dst_png):
    os.makedirs(os.path.dirname(dst_png), exist_ok=True)
    Image.open(src).save(dst_png)


def main():
    args = sys.argv[1:]
    if args and args[0] == "--inspect":
        nif, shapes, tex_sets, shaders, effects = parse_all(args[1])
        print("nif", args[1], "blocks", len(nif["blocks"]), "strings", len(nif["strings"]))
        for i, blk in enumerate(nif["blocks"]):
            print(f"  {i:2d} {blk['type']:32s} size={blk['size']}")
        for k, v in tex_sets.items(): print("textureSet", k, v)
        for k, v in shaders.items(): print("lighting", k, json.dumps(v))
        for k, v in effects.items(): print("effect", k, json.dumps(v))
        for s in shapes:
            xs = [xform(v[0], s["translation"], s["rotation"], s["scale"]) for v in s["vertices"]]
            mn = [min(p[i] for p in xs) for i in range(3)]; mx = [max(p[i] for p in xs) for i in range(3)]
            print("shape", json.dumps({k: s[k] for k in ("name", "flags", "shaderRef", "vflags", "numTriangles", "numVertices", "dataSize", "textures")}))
            print("   bbox min", [round(v, 4) for v in mn], "max", [round(v, 4) for v in mx])
        return
    nif_path, out_dir, tex_root = args[:3]
    base = "katana_steel"
    if "--name" in args: base = args[args.index("--name") + 1]
    nif, shapes, tex_sets, shaders, effects = parse_all(nif_path)
    os.makedirs(out_dir, exist_ok=True)
    png_dir = os.path.join(out_dir, "textures"); os.makedirs(png_dir, exist_ok=True)
    obj = [f"# {os.path.basename(nif_path)} -> Wavefront OBJ (raw NIF model space, converted local->world by shape transform)",
           f"mtllib {base}.mtl"]
    mtl = [f"# materials for {os.path.basename(nif_path)}"]
    voff = 0
    tex_done = {}
    stats = {"shapes": [], "textures": []}
    mat_i = 0
    for si, s in enumerate(shapes):
        if not s["triangles"]:
            continue
        # skip blood-overlay duplicates (BSEffectShaderProperty / additive blood edge layers)
        diffuse = (s["textures"][0] if s["textures"] else "").lower()
        if s["shader"] is None or "blood" in diffuse:
            continue
        sname = safe_name(f"{base}_{s['name'] or si}")
        mat = sname + "_mat"
        obj.append(f"o {sname}")
        voff = 0
        for v in s["vertices"]:
            p = xform(v[0], s["translation"], s["rotation"], s["scale"])
            obj.append("v %.6f %.6f %.6f" % p)
        for v in s["vertices"]:
            u, vv = v[1]
            obj.append("vt %.6f %.6f" % (u, 1.0 - vv if UV_FLIP else vv))
        for v in s["vertices"]:
            obj.append("vn %.6f %.6f %.6f" % rot_dir(v[2], s["rotation"]))
        # material + textures: NIF slots are diffuse, normal, glow, detail, height, environment, envmask, ...
        slots = s["textures"]
        used = []
        for ti, rel in enumerate(slots[:2]):  # diffuse + normal are enough for OBJ; others stay in report
            src = find_texture(tex_root, rel)
            if not src:
                stats["textures"].append({"referenced": rel, "status": "missing"})
                continue
            png_name = safe_name(os.path.basename(rel).rsplit(".", 1)[0]) + ".png"
            if png_name not in tex_done:
                convert_dds(src, os.path.join(png_dir, png_name)); tex_done[png_name] = src
            used.append((ti, png_name, rel))
        if not any(t[0] == 0 for t in used):
            mat = sname + "_mat"
        mtl.append(f"newmtl {mat}")
        mtl.append("Kd 1.000 1.000 1.000")
        mtl.append("Ka 0.000 0.000 0.000")
        mtl.append("Ks %.4f %.4f %.4f" % tuple(s["shader"]["specularColor"]) if s.get("shader") else "Ks 0.0 0.0 0.0")
        mtl.append("d 1.0")
        mtl.append("illum 2")
        for ti, png_name, rel in used:
            if ti == 0:
                mtl.append(f"map_Kd textures/{png_name}")
                stats["textures"].append({"slot": "diffuse", "referenced": rel, "png": f"textures/{png_name}"})
            elif ti == 1:
                mtl.append(f"map_Bump -bm 1.0 textures/{png_name}")
                stats["textures"].append({"slot": "normal", "referenced": rel, "png": f"textures/{png_name}"})
        obj.append(f"usemtl {mat}")
        obj.append("s 1")
        for a, b_, c in s["triangles"]:
            obj.append(f"f {voff + a + 1}/{voff + a + 1}/{voff + a + 1} {voff + b_ + 1}/{voff + b_ + 1}/{voff + b_ + 1} {voff + c + 1}/{voff + c + 1}/{voff + c + 1}")
        stats["shapes"].append({"object": sname, "material": mat, "vertices": s["numVertices"], "triangles": s["numTriangles"],
                                "referenced_textures": slots, "shaderRef": s["shaderRef"],
                                "shader": s.get("shader")})
    with open(os.path.join(out_dir, base + ".obj"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(obj) + "\n")
    with open(os.path.join(out_dir, base + ".mtl"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(mtl) + "\n")
    # dedupe texture status list
    seen = set(); st = []
    for t in stats["textures"]:
        key = (t.get("slot"), t.get("referenced"), t.get("status"))
        if key not in seen: seen.add(key); st.append(t)
    stats["textures"] = st
    with open(os.path.join(out_dir, base + "_info.json"), "w", encoding="utf-8") as f:
        json.dump(stats, f, indent=2)
    print("wrote", os.path.join(out_dir, base + ".obj"), "shapes", len(stats["shapes"]),
          "triangles", sum(s["triangles"] for s in stats["shapes"]),
          "png", len(tex_done), "missing", sum(1 for t in st if t.get("status") == "missing"))


if __name__ == "__main__":
    main()
