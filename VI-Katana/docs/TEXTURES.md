# Making custom textures work on GTA VI models (VI Katana, build 1.0.2.1 / VISE 0.7.x)

This is the working recipe for custom model textures on GTA VI 1.0.2.1 with VISE. It is the path that made the katana render with its PBR maps after earlier attempts stayed plain grey. Use it for any future custom weapon/prop.

## The short version

For each texture an existing donor model slot already uses:

1. **Clone the donor model under a new model name** (do not replace the stock model).
2. **Add each new texture with `texswap.asi` + `.dgtex`**, targeting the **same stock `.ttpf` pool as the slot's original texture**.
3. Use the **slot's original stock texture as the template** for the `.dgtex` (same size, format, mips, tile mode, record).
4. Make sure the new texture key is **greater than the target pool's last key** and, for a sharded pool `*_i_n.ttpf`, **satisfies `key & n == i`**.
5. Patch the cloned model's shader texture record with the final name's `joaat(name)` (32-bit hash) and `mm3_64(name)` (64-bit store key).
6. Spawn the cloned model from the script at runtime.

Do not add prop textures to `ttdb_weapons.ttpf` just because it is unsharded; the donor slot's own pool/shard is the proven placement.

## Why each part matters

### 1. Runtime texture add plugin

`texswap.asi` (from `extralifemike/gta6-texture-swap`, GPL-3.0; bundled at `third_party/texswap/texswap.asi`) hooks DirectStorage and serves:

- the extended `ETPF` index (header, records, keys),
- a longer chunk table,
- the new texture bytes from memory.

No game file is modified. Install:

```
<runner>/plugins/texswap.asi
<runner>/plugins/texswap/*.dgtex
<runner>/plugins/texswap/LICENSE
<runner>/plugins/texswap/NOTICE.md
```

`texswap.asi` looks for the game at `<runner-parent>/game`. On this machine the runner is `C:\Vidya\vodka` so create a junction:

```powershell
New-Item -ItemType Junction -Path C:\Vidya\game -Target C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK
```

Its log is `<runner>/plugins/texswap/texswap.log`.

### 2. Clone the model; do not replace the stock model

Use VISE's `stream-prop` tool:

```powershell
python -I <VISE>\scripts\stream-prop\stream_prop.py `
  --obj <model.obj> --name <new_model_name> --stock-typ `
  --out <Vodka>\mods\stream `
  --donor-dr <donor.#dr> --donor-typ <donor.#typ> --donor-model <donor_model_name>
```

This writes:

- `mods/stream/addon/<new_model_name>.zdr` — the cloned drawable, and
- `mods/stream/<donor_typ_stem>.ztyp` — the stock archetype file with an extra archetype for the new model.

The script must spawn `<new_model_name>` (see `PROP_MODELS` in `scripts/vi_katana.luau`), not the donor model name. An add-on `.ztyp` in `mods/stream/addon/` was not reliable on VODKA 0.7.1; the stock-file override (`--stock-typ`) is the route used by `gta6-texture-swap` and works.

### 3. Use the slot's original texture as the `.dgtex` template

Every donor shader slot names an existing stock texture. For a shader parameter such as:

- `0xC8E8C282` `DiffuseTex` (base colour, sRGB)
- `0x1E77BF4C` `BumpTex` (normal map; the stock donor template is BC1)
- `0xC6F46E79` `SpecularTex` (specular/gloss pack)
- `0x739E3D0D` `SpecularTex2`
- `0x2C8D7182` `TintPaletteTex`

find the key it currently names in the donor model (use `dgtex.py slots <model.zdr>` / `where <model.zdr>` from the repo, or parse the drawable with VISE's `zdr.py` / `drawable_write.texture_records`). Then inspect that stock texture:

```powershell
$env:DGTEX_GAME = "C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK"
python dgtex.py info <OLD_SLOT_KEY>
```

`info` prints:

- which store/pool holds it (e.g. `data\ttdb\props\ttdb_props_1_3.ttpf`),
- its size, DXGI format, mip count, tile mode,
- its stock chunk split (pieces).

Use that **exact old slot texture key** as the template when adding a new texture:

```powershell
python dgtex.py make add <NEW_NAME> <OLD_SLOT_KEY> <image.png> <out.dgtex>
```

This copies the template's record (size/format/mips/tile mode) and uses the template pool as the target. The katana's working setup was:

| Slot | Parameter | Old stock template key | Target pool | Template shape | Final name / key |
|---|---|---|---|---|---|
| DiffuseTex | `0xC8E8C282` | `E4311782DAE8CAB1` | `data\ttdb\props\ttdb_props_1_3.ttpf` | 256×256 BC1_SRGB, 7 mips, mode 4 | `vi_katana_basecolor_5787` / `FFFD7B4241EA6011` |
| BumpTex | `0x1E77BF4C` | `4F0E7BD68C5AD561` | `data\ttdb\props\ttdb_props_1_3.ttpf` | 256×256 BC1, 7 mips, mode 4 | `vi_katana_normal_2160` / `FFFDAAB2D0FB3989` |
| SpecularTex | `0xC6F46E79` | `FB9893DAE764618E` | `data\ttdb\props\ttdb_props_2_3.ttpf` | 256×256 BC1, 7 mips, mode 4 | `vi_katana_specular_55280` / `FFFEA29315C416DE` |

Custom templates (for example 1024×1024 BC7 from another pool) produced `.dgtex` files that the plugin served and the game even read, but the sword still rendered grey. Match the donor slot's own stock template exactly.

### 4. Key ordering and shard rule (important)

A pool's `ETPF` keys are sorted ascending. `texswap.asi` only accepts an `ADD` key that is strictly greater than the pool's last key. `dgtex.py make add` appends `_1`, `_2`, ... to `NEW_NAME` until `mm3_64(name) > pool_last_key` and the key is not already used.

**Sharded pools** (`ttdb_props_0_3`, `ttdb_props_1_3`, `ttdb_props_2_3`, `ttdb_props_3_3`, etc.) have a further rule. For a file `*_i_n.ttpf`, every key in the stock pool satisfies:

```text
key & n == i
```

For example `ttdb_props_1_3.ttpf` holds only keys where `key & 3 == 1`; `ttdb_props_2_3.ttpf` only `key & 3 == 2`. Rename with `_N` until **all three** hold: `key > last_key`, `key` unused, and `key & n == i`. The repo's current `dgtex.py make add` only checks the first two, so verify or use a builder that checks the shard (our `build_katana_pbr.py` does).

You can also put a texture in an unsharded pool that holds a suitable template, but for a prop use the donor slot's pool/shard; moving the katana textures to `ttdb_weapons.ttpf` caused zero texture reads in game.

### 5. Patch the cloned model shader slots

In a GTA VI drawable, a shader texture parameter leads to a texture object whose name record has:

- `+0x08`: `u64` store key (`mm3_64(final_name)`),
- `-0x08` (`u32`): 32-bit name hash (`joaat(final_name)`),
- `-0x10`: `u64 6` (texture-of-the-pool kind).

Patch those slots in `mods/stream/addon/<new_model>.zdr` to the final names/keys printed by `make add` (including any `_N` suffix from shard/order renaming). Our `build_katana_pbr.patch_zdr_texture_keys` does this for shader 0's `DiffuseTex`, `SpecularTex`, `BumpTex`.

The model, its shader, archetype, vertex data, and other slots stay from the donor.

### 6. Active source, not a near-black map

Don't ship a near-black monochrome source atlas unchanged. Our first RAR source (`daenodachi.dds`) was essentially dark charcoal (mean ~21/255); combined with the game only streaming low mips at first, it looked flat grey even once the texture loaded. `tools/katana_pbr.py` now keeps the engraved luminance detail but relights the material masks into readable steel / bronze / dark leather. For a future weapon, either start from a real coloured albedo or relight the source atlas by material mask the same way.

## Reproducing the katana build

```powershell
cd VI-Katana
python -I tools\katana_pbr.py                         # regenerate PBR maps
python -I tools\build_katana_pbr.py --game "C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK"
python -I tools\test_katana_pbr.py                   # dgtex header/pool/shard/decode + zdr slot checks
```

Outputs:

```
mods/stream/addon/vi_katana_prop.zdr
mods/stream/am_electronics.ztyp
plugins/texswap/basecolor.dgtex
plugins/texswap/normal.dgtex
plugins/texswap/specular.dgtex
```

Then copy those to the runner (`mods/stream/...` and `plugins/texswap/`) and package with `tools/package_katana.py`. The installed test machine has the junction `C:\Vidya\game`, `texswap.asi`, the three `.dgtex` files, the cloned `.zdr`, `am_electronics.ztyp`, and the script `PROP_MODELS = { "vi_katana_prop" }`.

## Validating a new weapon

1. `tools/test_katana_pbr.py` (adapted for the new weapon): checks each `.dgtex` header/record matches its stock template, key > pool last key, shard rule, piece sizes sum to the texture data, mip 0 decodes to the source image, and the `.zdr` slots carry the expected key and `joaat(name)`.
2. Optional: compare the generated `.dgtex` 512-byte header byte-for-byte with `dgtex.py make add` output; they should match exactly. Data differs only by BC1 compressor choices if you use Pillow instead of the repo encoder.
3. Launch through VISE and check `plugins/texswap/texswap.log`:
   - startup lines `adding <key> ... from <slot>.dgtex` for each target pool,
   - `the game opened ...ttpf`,
   - `swapped the chunk table`,
   - `served the texture records` / `served the keys`,
   - after spawning/rendering the model: `the game read new texture data` and `read <key>: bytes ...`.
   - If there are no `read` lines, the model/pool/slot binding is wrong; if the bytes are read but the model is still grey, suspect the texture record/data or shader material, not plugin loading.

## Pitfalls discovered (quick list)

- Patching `platform.ttpf` statically or with wrong `ETPF` metadata gave offline-valid pools that the game did not bind. Use `texswap.asi` and real stock-template `.dgtex` files.
- Stock-model replacement (`<donor>.zdr`) did not resolve custom textures. Clone the model (`--stock-typ`) and spawn the new model name at runtime.
- `ttdb_weapons.ttpf` is not the right pool for a prop's textures even though keys load; use the donor's original pool/shard (`ttdb_props_1_3` / `_2_3`).
- A key that sorts after the pool's last key can still be in the wrong shard; check `key & n == i` for `*_i_n.ttpf`.
- Custom 1024 BC7 templates that differed from the slot's stock template produced reads but no visible texture; use the slot's own original stock template.
- Near-black monochrome source atlases look untextured in game; check the actual albedo pixels and relight/colourise if needed.
- `texswap.asi` is GPL-3.0; keep its LICENSE/NOTICE alongside the binary. The repo's Python tools also carry GPL-3.0 from OpenRAGE (`dgtex_layout.py`); our own `tools/ttpf_pool.py` writer was written from the format description, not copied.

## Reference files and tools

- `tools/build_katana_pbr.py` — clone build, template selection, shard-aware naming, `.dgtex` writing, ZDR slot patch.
- `tools/ttpf_pool.py` — stock pool reader, descriptor helper, Gfx10 layout, BC7 encoder, `.dgtex` writer.
- `tools/test_katana_pbr.py` — offline checks.
- `tools/katana_pbr.py` — material-mask PBR map generation and colourisation.
- `third_party/texswap/` — `texswap.asi` binary + GPL-3.0 LICENSE/NOTICE.
- Upstream reference: https://github.com/extralifemike/gta6-texture-swap (`tool/dgtex.py`, `plugin/src/texswap.cpp`).
- Format references: `vicerpf` `docs/FORMAT.md` ("Texture stores"), OpenRAGE `rage-formats/src/texture/ttpf`.
