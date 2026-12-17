# gta6-texture-swap research and katana grey-texture diagnosis

Date: 2026-12-17. Scope: read-only research plus an offline prototype under `_work/texture_swap_research/proto/`.
No production file (`VI-Katana/`, `C:\Vidya\vodka`, game files) was modified; no plugin was installed; no game was launched.

Research inputs:

- Repo cloned at `_work/texture_swap_research/repo/` (`03c7502 Update README.md`, parent `3f3e77a Add files via upload`, tag `v0.7.2`).
- GitHub API: one release (`gta6-texture-swap 0.7.2`, created `2026-12-17T17:30:30Z`, asset `gta6-texture-swap-0.7.2.zip`), zero issues/PRs. Full history has only those two commits and the tag, so there are no older versions or changelog beyond `README.md`.
- Local production files, read only:
  - `VI-Katana/mods/ttdb/platform.ttpf` (sha256 `CCA0EE85...7F75B6B9`, 1,907,200 bytes) and its installed copy `C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\ui\platform.ttpf` (identical hash).
  - `VI-Katana/mods/stream/prop_am_camera_action_01a.zdr` (sha256 `D7DB2352...D5A652AFAA`, 482,736 bytes) and its installed copy `C:\Vidya\vodka\mods\stream\prop_am_camera_action_01a.zdr` (identical hash).
  - `C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\ui\platform.ttpf.vikatana-orig` (sha256 `3E64D01E...8D4B5E5C`, 222,976 bytes) -- the stock backup.
  - `VI-Katana/tools/{ttpf_pool.py,build_katana_pbr.py,test_katana_pbr.py,katana_pbr.py}`; `VISE/scripts/stream-prop/`; `C:\Vidya\vodka\vise.log`; `C:\Vidya\VISE\docs\vfs-modding-guide.md`.

---

## 1. TL;DR

**How the repo works.** `gta6-texture-swap` is a real runtime texture-replacement system for GTA VI PC build **1.0.2.1 under Vodka + VISE**: a native VISE plugin (`plugin/bin/texswap.asi`, source `plugin/src/texswap.cpp`) plus a Python desktop tool (`tool/dgtex.py`), a Luau in-game picker/swapper (`scripts/texswap.luau`), and `vicerpf.exe` to read `levels.rpf`. The plugin does **not** patch game files. It hooks DirectStorage's `OpenFile` and queue `Enqueue` methods, serves the `.ttpf` (RDS5) **ETPF index** (header, records, keys) for a pool from memory with added/replaced entries, relocates the game's private in-memory chunk-table record to a longer table, and serves added/replaced texture bytes from memory when the game reads them (`texswap.cpp:1-18, 432-500, 527-623`). The tool builds `.dgtex` texture blobs and (optionally) a cloned model `.zdr`/`.zft` + `.ztyp` archetype whose shader texture slots point at new keys, plus a `.dgtex` per new texture; the Luau script hides a marked object within 120 m and spawns its clone in place (`dgtex.py:613-643`, `texswap.luau:108-144`).

**What our katana is missing (primary, evidence-backed suspect).** Our production pool sets the **ETPF header's 4th number (`pool` / "record_bytes") to `n*16 = 64`** (`ttpf_pool.py:352`). The stock pool has `16` for one texture, and the only known-working add implementation adds **256 per added texture** (`texswap.cpp:52, 328-330`): the expected value for stock + 3 adds is `16 + 3*256 = 784`. Our pool also differs from the stock/proven layout in three secondary ways: it re-sorts the stock texture from index 0 to index 2 and re-encodes its record through `make_descriptor` (losing bits 0-2 of the second record word, `0x00200311 -> 0x00200310`), it zeroes the stock trailing directory metadata, and its RDS5 sentinel row does not repeat the last body's codec/pad (we write codec 0/pad 0; stock and the plugin's `new_chunks` repeat the last body's codec/pad; `texswap.cpp:327`). The keys being sorted and the formats/modes (`BC1_SRGB mode4 9 mips`, `BC5 mode0`, `BC3 mode0`) are **not** the problem: those descriptors are common in stock pools (18,519 / 1,740 / 7 records) and sorted keys are required.

**Exact next fix (offline, no runtime plugin needed).** Start from the stock backup, keep the stock record/key/body bytes at index 0 untouched, append the 3 new textures after the stock **last** key (the repo's `dgtex.py make add` rule renames a new texture with `_N` until its key sorts after the last stock key), set the ETPF 4th field to `16 + 256*3 = 784`, and make the sentinel repeat codec 8/pad of the last body. That yields final texture names/keys/slot hashes:

| logical | stock name -> final name | old key | final key | joaat (zdr name hash) | format/mode | VA in fixed pool |
|---|---|---|---|---|---|---|
| basecolor (`DiffuseTex` 0xC8E8C282) | `vi_katana_basecolor` -> `vi_katana_basecolor_3` | `7AA3E8FBF59F9041` | `BADB6B941CA61BB3` | `E34A2C07` | BC1_SRGB 72, mode 4, 9 mips, 1024x1024 | `0x1e1000` |
| normal (`BumpTex` 0x1E77BF4C) | `vi_katana_normal` -> `vi_katana_normal_5` | `34B18A4744EE8D65` | `C9FE68C2D2A39597` | `16B0B96C` | BC5 83, mode 0, 9 mips, 1024x1024 | `0x28c000` |
| specular (`SpecularTex` 0xC6F46E79) | `vi_katana_specular` (unchanged) | `A5FDBA96622F42B5` | `A5FDBA96622F42B5` | `26884A5D` | BC3 77, mode 0, 9 mips, 1024x1024 | `0x81000` |
| stock platform texture | index 0 unchanged | `A55E8BE9366FB118` | `A55E8BE9366FB118` | -- | BC7 98, mode 0, 1 mip, 1024x512 | `0x1000` |

The prototype `proto/fix_pool.py` already produces `proto/out/platform.ttpf` (1,904,896 bytes, sha256 `39043895...B5FF9615`) and `proto/out/prop_am_camera_action_01a.zdr` (sha256 `B2F93DCD...A923B916`); both pass the repo's own `dgtex.py check/where/export`, OpenRAGE `ttpf` export, and `proto/test_proto.py`. `proto/out/rename_map.json` records the mapping. Details, commands and how to fold this into production tools are in sections 4-6.

**Do we need their runtime tool?** Not in principle: the plugin works by making the game read a longer ETPF directory, a longer chunk table and extra texture data from memory. A self-consistent on-disk RDS5 file gives the game the same three things from disk (the stock pool already uses the same zlib codec-8 chunk mechanism we use). The plugin is only required if we want runtime-only changes without editing the game file, or if the on-disk route still fails for a reason not visible offline. Caveats/risks are listed in section 6.

---

## 2. `gta6-texture-swap` mechanism (cited)

### 2.1 Target, requirements, build, release, licence

- Target: **GTA VI for PC, build 1.0.2.1, run through Vodka, with VISE**, tested with VISE 0.7.1 on the author's PC (`README.md:9-18`). The plugin only does anything on that game image: it scans for a PE image with `SizeOfImage == 0x0B06D000` and timestamp `0x6AF783D4` (`texswap.cpp:43-45, 120-143, 742-746`). Our `vise.log:4` shows `image_size=184995840` (`= 0x0B06D000`) and `coff_timestamp=0x6AF783D4`, so the plugin version matches our machine's build.
- Expected layout: `...\Grand Theft Auto VI\game` and `...\Grand Theft Auto VI\Vodka` next to each other, or edit `texswap_build.bat`'s `GAME`/`VODKA` lines (`README.md:11-18, 31-33`). **Note for this machine:** `C:\Vidya\vodka` is not next to `C:\Vidya\game`; the game is `C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK`. `prepare()` resolves `plugins\..\..\..\game` and otherwise falls back to `C:\Games\Grand Theft Auto VI\game` (`texswap.cpp:344-346`), so the unmodified plugin would not find our pools (it would log `cannot open the pool` / `doing nothing`). `dgtex.py` instead uses `DGTEX_GAME` (`dgtex.py:39, 1060-1062`).
- Build: CMake 3.24+, MSVC x64; `plugin/CMakeLists.txt`, `README.md:94-104`; a prebuilt `plugin/bin/texswap.asi` (270,336 bytes) is in the repo.
- License: **GPL-3.0-only**, Copyright (C) 2026 extralifemike (`README.md:106-109`, `LICENSE`, `NOTICE.md:1-2`). `NOTICE.md:6-15`: `tool/dgtex_layout.py` is a line-for-line GPL-3.0 port of OpenRAGE's `rage-formats/src/texture/ttpf/layout.rs`; pool format follows OpenRAGE's `ttpf.rs`; OpenRAGE credits Leonida (ItsNotRexed/Leonida, GPL-3.0) docs; VISE SDK headers and `tool/stream-prop` helpers are MIT; `vicerpf.exe` (MIT) is downloaded separately, not shipped (tested with vicerpf 0.3.3).
- Release/history: single public release `v0.7.2` (2026-12-17), asset `gta6-texture-swap-0.7.2.zip` (206,014 bytes); only commits `3f3e77a` ("Add files via upload") and `03c7502` ("Update README.md"); GitHub issues API returns `[]`. `README.md:7` calls it an early version tested on the author's PC only.

### 2.2 What it changes at runtime: DirectStorage interception

`plugin/src/texswap.cpp` (VISE plugin entry `VISE_PLUGIN_ENTRY`, lines 719-754):

1. **Load `.dgtex` files** from `plugins\texswap\` sorted by name (`prepare()`, lines 336-391; `load_item()`, lines 201-232). Each `.dgtex` (header `DGTX`, version 2, 512-byte header) contains: action (`1` replace / `2` add), alignment (4096 or 65536), 64-bit texture key, a 16-byte ETPF record template (address field cleared), data size, 1-32 piece sizes (each a multiple of 4096), wide pool relative path (e.g. `data\ttdb\props\ttdb_props_0_3.ttpf`), and the raw tiled texture bytes (`texswap.cpp:51, 201-232`; writer `dgtex.py:370-432`). If the same key+pool appears twice, the later filename wins (`texswap.cpp:361-367`).
2. **Plan per pool** (`plan_pool()`, lines 234-334) against the stock game file on disk:
   - Parse RDS5 header (`chunk_count` at +4, virtual size low 56 bits at +8), chunk table at +16, ETPF offset `etpf = (24 + (chunk_count-1)*8 + 255)/256*256`, ETPF header, 16-byte records, sorted 8-byte keys (`texswap.cpp:242-270`).
   - Validate the last chunk-table word is the file/virtual end and keys are strictly ascending (`texswap.cpp:265-269`).
   - Replace action: key must already exist in the pool; it keeps the slot index and its record (with the file's size/format if different) and points the record's address at a new VA (`texswap.cpp:285-294, 306-312`).
   - Add action: **the new key must be greater than the pool's last key** or it is skipped (`texswap.cpp:296-299`). Added records/keys are appended in key order at the end. `dgtex.py` enforces this by renaming the new texture with `_1`, `_2`, ... until `mm3_64(name) > last` and not already used in any pool (`dgtex.py:452-468`).
   - New data is placed past the pool's original file size and virtual size: `va = virtual_size`, aligned to 4 KiB/64 KiB; the record's address field becomes `va/4096`; chunk-table words are stored/uncompressed (`codec 0`) with `file_of(va) = file_size + (va - virtual_size)` (`texswap.cpp:166, 275-282, 306-321`).
   - The final sentinel chunk word **preserves the old sentinel's codec bits and pad/top bits** (`texswap.cpp:327`), i.e. it repeats the last body's codec and pad like stock pools do.
   - New ETPF header: `count = n + added`, and `record_bytes = old_record_bytes + 256 * added` (`texswap.cpp:52, 328-330`). The comment calls the 4th header number "the ETPF header's 4th number" (`ETPF`, version, count, that number) and says **`+256` per added texture is "seen to work; meaning unknown"** (`texswap.cpp:52`). New data is capped to the pool address-space limits (`texswap.cpp:324`).
3. **Hook DirectStorage** once the game creates its factory (`worker()`, lines 667-703; `install_ds_hooks()`, lines 527-559):
   - Game IAT entry at RVA `0x6793FB8` → factory IID `{62959D11-D45F-4884-A0A3-F7862EA243AE}`; create a queue via factory vtable slot 10; patch factory vtable slot 4 (`OpenFile`) to `ds_open_file` and queue vtable slot 3 (`Enqueue`) to `ds_enqueue` (`texswap.cpp:45-47, 502-559`). Retries up to 120 times at 1 s intervals (`texswap.cpp:670-674`).
   - `ds_open_file` records the DirectStorage file object for any opened `.ttpf` whose path ends with the planned pool relative path; pools under `pack\` only match paths containing `\pack\` (`texswap.cpp:427-441`).
4. **Serve the pool index from memory** (`ds_enqueue()`, lines 453-500; `serve()`, lines 443-451): for requests whose `source` equals the tracked pool file object (`r->source == p.file_obj`), with the zlib option bit cleared and memory-source bit (`1<<22`) set:
   - offset `etpf`, size 16 → served header (new count, grown `record_bytes`); before serving, `swap_tables()` is invoked once to relocate the game's private chunk-table record (`texswap.cpp:459-466`).
   - offset `etpf+16`, size `(n+added)*16` → served records.
   - offset `etpf+16+(n+added)*16`, size `(n+added)*8` → served keys. The fact these three offsets/sizes are exact is the direct evidence that the game reads the index as header (16) + `count` × 16-byte records + `count` × 8-byte keys, using the header's count (`texswap.cpp:458-478`).
   - any read of new data at offset in `[file_size, file_size+region.size())` with no zlib flag and `source_size == destination_size` → served bytes from the in-memory region; reads of added textures are logged (`texswap.cpp:479-496`).
5. **Relocate the game's chunk table** (`swap_tables()`, lines 589-623; `swap_one()`, lines 573-587): the game keeps, per open pool, a private-memory record `[DirectStorage file object][address-space size][..][..][chunk table pointer][u64 count]`. The plugin scans committed private RW memory in 1 MiB windows for a 48-byte record whose first word equals the pool's file object; at +32 is the chunk-table pointer and +40 the count. It validates the count and four sample chunk words, allocates a longer table with `VirtualAlloc`, writes the planned `new_chunks`, then atomically replaces the table pointer (+32), count (+40), and, if the word at +8 equals the old virtual size, the virtual size (+8) (`texswap.cpp:571-587`). If the table was not found while serving the keys, the worker retries up to 30 times (`texswap.cpp:682-693`). `new_chunks` maps the new file-tail offsets and VAs with the same file/virtual end relation (`texswap.cpp:166, 275, 317-327`).
6. **Restore on shutdown**: `remove_ds_hooks()` restores the two vtable slots; new chunk tables allocated with `VirtualAlloc` are intentionally kept (`texswap.cpp:561-568, 579, 756-767`).

So: runtime memory interception, no file patching, no ASLR-specific code addresses beyond the IAT RVA (all other access is via vtable slots, memory scanning and the exact game-build PE stamp).

### 2.3 Textures, pools, formats, keys and model bindings

- **Pool discovery** (`dgtex.py:177-193`): walks `<game>\data\ttdb` and `<game>\pack\<p>\data\ttdb` for `*.ttpf`.
- **RDS5/ETPF** (`dgtex.py:114-174`, layout docstring `openrage-src/crates_rage-formats_src_texture_ttpf.rs:1-28`): RDS5 header magic, chunk count, virtual size (56-bit low, top byte 22); chunk words: file offset /256 in bits 0-25, codec bits 26-29 (`0` stored, `8` zlib, `1-7` BCPack variants), VA /4096 in bits 30-51, 12-bit file padding at bits 52-63. ETPF header (`ETPF`, version 634, texture count, 4th number), then `count` × 16-byte records, then `count` sorted 64-bit keys. The 16-byte record: width-1 (14 bits), height-1 (14 bits), mips nibble, DXGI format (7 bits), depth-1, dimension, tiling `mode` (remaining bits); at +8 the allocation address in 4 KiB pages (21 bits) and an unused 4th word (`dgtex.py:93-111`, `dgtex_layout.py:111-118`). Tiling is AMD Gfx10 "standard" swizzle: `tile = 65536 if (mode >> 1 & 0xF) == 0 else 4096`; small mip levels share the tile in front (`dgtex_layout.py:5-24, 32-118`).
- **Texture key = `mm3_64(name)`**: MurmurHash3 x64-128 seed 0 low half of the lower-cased name with `\` folded to `/` (`dgtex.py:48-82, 196-202`); a 16-hex-digit argument is taken as a raw key. The 32-bit name check is `joaat(name)` (`dgtex.py:85-90`).
- **Model/shader slots** (`dgtex.py:516-527`): a model's texture-slot records are `[u64 6][u32 joaat(texture name)][u32 0][u64 pointer][u64 texture key]` at 8-byte-aligned offsets. The game resolves the texture by the 64-bit key against pool indexes; names are not stored in pools. `slots` and `where` list a model's keys and where they live (`dgtex.py:552-561, 1031-1057`).
- **Formats**: DXGI format IDs in `dgtex.py:42-45`; layout supports 2D formats listed in `dgtex_layout.py:21-23`; encoders exist for BC1 (71/72), BC3 (77/78), BC4 (80), BC5 (83), BC7 (98/99), RGBA8 (28/29), BGRA8 (87/91) (`dgtex_encode.py:1-2, 151-174`). Pools may store bodies as stored (0), zlib (8), or BCPack 1-7; the Python reader/preview decodes only codec 0/8, so BCPack previews are not available, but `make`/`replace` still works by writing new data (`dgtex.py:153-174, 1027-1028`; `README.md:73`).
- **Add/replace behavior in the desktop tool**: `make replace KEY IMAGE OUT.dgtex` replaces a game texture by key everywhere (no model edit needed); `make add NEW_NAME TEMPLATE IMAGE OUT.dgtex` creates a new texture using the **template stock texture's exact record** (size, format, mips, mode; only the address is cleared) and image resized to that size; the name is renamed `_N` until its key sorts after the pool's last key and is unused (`dgtex.py:452-481, 416-432, 386-413`). Note the new `.dgtex` data is raw tiled bytes stored via the plugin's memory-source read, in pieces equal to the stock texture's own chunk split if the template allocation is exactly one texture, otherwise small levels in one piece and large levels in ≤1 MiB pieces (`dgtex.py:395-413`).
- **Clone/model copy**: `clone MODEL NEW_NAME TYPFILE OUTDIR SEL=IMAGE[@TEMPLATE]...` copies the model, adds `NEW_NAME_texN` textures via `make add`, and patches the selected slot records' 32-bit name to `joaat(final name)` and 64-bit key to `mm3_64(final name)`; writes `OUTDIR/mods/stream/addon/NEW_NAME.<ext>`, `OUTDIR/mods/stream/<typstem>.ztyp` (stock archetype + appended entry via VISE `map_types`) and `OUTDIR/plugins/texswap/*.dgtex` (`dgtex.py:613-663`). `probe` prints a numbered/coloured version to identify slots (`dgtex.py:666-723`).
- **In-game swapping**: `build` reads marks from `Vodka\scripts\.data\texswap.json`, extracts the model/archetype through vicerpf, asks which texture slots and pictures, rebuilds clones and writes swap entries (`dgtex.py:882-1024`). `texswap.luau` uses `VISE::_CREATE_OBJECT` (`texswap.luau:126`), `OBJECT::GET_CLOSEST_OBJECT_OF_TYPE` (`:97-101`), hides the original, places the copy at the same coords/rotation and freezes it with native hash `0x294E68AB82610485` (`:133-136`), within 120 m; removes copies when leaving/unloading (`:108-144, 184-188`).

### 2.4 Limits and install

- Install: copy `texswap.asi` → `Vodka\plugins\`, empty folder `Vodka\plugins\texswap\`, `texswap.luau` → `Vodka\scripts\`, `tool` folder → `...\texswap-tool\` next to `game` and `Vodka`, put `vicerpf.exe` there; or unzip the release (`README.md:20-33`). Python 3 with numpy + Pillow for the tool (`README.md:15-18, 26`).
- Undo: delete `texswap.asi` and `texswap.luau`; generated copies/archetypes/`.dgtex` are listed under `generated` in `texswap.json` (`README.md:56-62`).
- Limits (`README.md:69-75`): only objects whose model is in `levels.rpf` (not vehicles, people, DLC packs); scaled/moving/breakable objects untested (copy is frozen); BCPack textures have no preview; `texswap_build.bat` writes/merges its own `.ztyp` into `mods\stream\`.
- Standalone `tool\dgtex.py` has `formats/info/check/export/codecs/make/slots/clone/probe/where` and supports `DGTEX_GAME` (`README.md:77-81`, `dgtex.py:1-36, 1059-1096`).

---

## 3. Mapping the mechanism onto our katana setup

### 3.1 What is currently on disk

`VI-Katana/mods/ttdb/platform.ttpf` (= installed game file):
- RDS5, `chunk_count = 6`, virtual size `0x3ec000` (top byte `0x16`).
- Rows: row0 = ETPF dir at `0x100`, codec 0, VA 0; row1 body at file `0x1100`/VA `0x1000` (normal, codec 8, pad 203); row2 at `0xe5800`/VA `0x161000` (basecolor, codec 8, pad 247); row3 at `0x153800`/VA `0x20c000` (stock, codec 8, pad 155); row4 at `0x189700`/VA `0x28c000` (specular, codec 8, pad 68); row5 sentinel at `0x1d1a00`/VA `0x3ec000` = codec 0/pad 0 (`ttpf_pool.py:338-341` does not copy the last body's codec/pad).
- ETPF at `0x100`: version 634, **count 4, 4th field = 64** (`ttpf_pool.py:352` writes `n*16`). Records sorted by key, keys `[34B18A... (normal), 7AA3E8... (basecolor), A55E8B... (stock), A5FDBA... (specular)]`. Stock texture is therefore **index 2**, its record is `ffc37f10100320000c02000000000000` and base `0x20c000`; its original record was `ffc37f00110320000100000000000000` (word `b` changed `0x00200311 -> 0x00200310`, clearing the low 3 bits OpenRAGE calls `earlier_copies`).
- The stock texture's decoded raw allocation is byte-identical to stock (`raw_allocation_of`, 524,288 bytes), and the 3 new raw allocations are intact/present with expected formats/mips (OpenRAGE exports match the production pool, section 4).

Stock backup `platform.ttpf.vikatana-orig` (the real stock file):
- 222,976 bytes; RDS5 `chunk_count = 3`, virtual size `0x81000`; row0 `0x1` (dir at `0x100`, VA 0, codec 0); row1 `0xD500000060000011` = offset `0x1100`, codec 8, VA `0x1000`, pad `0x0d5`; sentinel row2 `0xD500002060000367` = offset `0x36700`, codec 8, VA `0x81000`, pad `0x0d5` (**repeats codec and pad**).
- ETPF at `0x100`: `45545046 7a020000 01000000 10000000` = `ETPF`, 634, **count 1**, **4th field 16**. Record `ffc37f00110320000100000000000000` (1024x512, BC7 format 98, 1 mip, 2D, mode 0, base page 1 = 0x1000). Key `A55E8BE9366FB118` at `0x120`. After the key there are 24 nonzero metadata bytes (`3072d4cf6a656d76 95371e80e05d53a9 016518140752ca8f`), then zeros to `0x1100`.
- One zlib chunk (codec 8) holding 524,288 raw bytes compressed to 218,411 bytes + padding 213.

ZDR `prop_am_camera_action_01a.zdr`: built from donor `Prop_Am_Camera_Action_01a.#dr` via VISE `stream_prop.py`, shader 0's texture slots patched (`build_katana_pbr.py:62-86`); three slots contain our keys and matching 32-bit name hashes: `C8E8C282` → `7AA3...`/`DC3B1DB2`, `C6F46E79` → `A5FD...`/`26884A5D`, `1E77BF4C` → `34B1...`/`6B102681`; other filled slots (`739E3D0D`, `2C8D7182`) keep donor textures; geometry uses shader 0. This matches the repo's slot layout (`dgtex.py:516-527, 627-629`).

### 3.2 Divergences from stock / the proven working add mechanism

| # | Item | Stock backup | Production pool | What `texswap.cpp` / stock does | Evidence strength |
|---|---|---|---|---|---|
| 1 | **ETPF 4th header field ("record_bytes"/pool)** | `16` for count 1 | **`64`** (`= 4*16`) | Plugin reads stock value and writes `stock + 256 * added` (`texswap.cpp:52, 256-259, 328-330`). For 3 adds: `16 + 768 = 784`. All 45 untouched stock pools have this field far larger than `16*n` (e.g. `ttdb_ui.ttpf`: 319,776 for 10,013 textures; terrain ~21-44 bytes/tex); only our rebuilt platform pool has `field == 16*n`. | **Primary suspect**; exact field meaning unknown even to repo author, but this is the one numeric header field the working implementation had to patch when adding. |
| 2 | **Stock texture index / record / address** | index 0, key `A55E...`, record `...11032000...`, base `0x1000`; chunk bytes original | index 2, re-recorded `...10032000...` (low 3 bits of word b cleared: `0x00200311->0x00200310`), base `0x20c000`, recompressed | Plugin only appends and requires added keys `> keys.back()` (`texswap.cpp:296-299`); `dgtex.py make add` renames with `_N` until key sorts after last (`dgtex.py:460-468`); stock records/addresses/indexes are never touched. | Secondary / real drift (stock texture still decoded identically offline; low bits likely cube-only, but unnecessary risk). |
| 3 | **Sentinel chunk word** | codec 8, pad `0x0d5` = last body | codec 0, pad 0 | Plugin ORs old sentinel's top/pad bits and codec bits into new sentinel (`texswap.cpp:327`); OpenRAGE's checker (`or-io_ttpf_mod.rs:check_rows`) explicitly requires `(sentinel.kind, sentinel.pad) == (last_body.kind, last_body.pad)`. | Secondary; OpenRAGE v0.9.0 still decoded production pool, so not proven fatal on its own. |
| 4 | **Trailing directory metadata** (after records+keys) | 24 nonzero bytes (8-byte extra area + 16-byte pool area per OpenRAGE layout `stated = 16 + 32*count + pool`) | zeroed | Not served by plugin for new entries; plugin also doesn't supply metadata for added textures, which is why `+256` slack likely suffices. | Unknown/low; fixed prototype leaves it zero too. |
| 5 | **Keys sorted ascending** | sorted (1) | sorted (4) | Required (`texswap.cpp:268-269`); plugin appends keys > last stock key, keeping sorted. | Fine, but renaming avoids moving stock index. |
| 6 | **Format / mode / mips of descriptors** | BC7 98 mode 0 1 mip 1024x512 | BC1 72 mode 4 9 mips; BC5 83 mode 0 9 mips; BC3 77 mode 0 9 mips; all 1024x1024 | Plugin copies the template record exactly (size/format/mips/mode) and only edits the address (`dgtex.py:419-420, 452-468`). | Fine: our combos exist in stock (scanned all stock pools: `(72,4,9)` 18,519; `(83,0,9)` 1,740; `(77,0,9)` 7; `(72,4,...)`/`(83,0,...)` also 4 KiB/64 KiB rule matches `dgtex_layout.py:117`). |
| 7 | **Chunk storage for new data** | stock body codec 8 zlib | 3 bodies each one zlib chunk codec 8, 4 KiB-aligned VAs | Plugin serves new data from memory as codec 0 stored (no zlib flag) in chunks equal to the `.dgtex` pieces (`texswap.cpp:318-320, 479-492`). Stock pools use codec 8 heavily, so DirectStorage zlib works in general. | Not a mismatch by itself; keep as fallback experiment if needed. |
| 8 | **Game file vs mods folder** | -- | Installed directly in game folder `data\ttdb\ui\platform.ttpf` | VISE VFS only maps `mods/<mount>/...` RPF mounts (common:/, platform:/, update:/, g:/) and `mods/stream/` assets (`vfs-modding-guide.md:33-54, 61-70`); it does **not** redirect loose game-root `data/ttdb` files. `vise.log:75-76` shows 0 loose overrides/1 stream asset. No duplicate `platform.ttpf` exists under `pack\`. | Fine: direct game-file replace is the right deployment route; a global stock-file backup exists as `platform.ttpf.vikatana-orig`. |

### 3.3 Diagnosis

The game reads the pool index using the ETPF header count. Our keys are present and sorted, but the **ETPF header's 4th number is 64 rather than the stock-plus-256-per-add value 784**. The plugin author had to bump this field by 256 for every added texture for added textures to work with the stock index; it is the only piece of index metadata that our sorted-key rebuild did not replicate from the working mechanism (besides append-only stock preservation and the sentinel copy). Because the value is much smaller than stock pools' normal proportion (`>= 16n` only in our file; stock pools are ~21-44 bytes/texture before slack), the loader's directory/pool allocation or metadata sizing likely comes out too small for 4 entries, so the added keys fail to bind in-game and the donor shader samples a missing/default grey texture.

The secondary divergences (re-indexing/re-recording the stock texture, zeroed trailing metadata, non-repeating sentinel) are also eliminated by the prototype, so we do not need to guess which one matters: the prototype recreates the plugin's add semantics on disk while keeping stock index 0 and stock bytes intact. The offline tooling (`test_katana_pbr.py`, OpenRAGE `ttpf`, `dgtex.py check`) does **not** validate the ETPF 4th field or sentinel-vs-stock constraints, which is why all of them passed on the broken production pool.

Root-cause confidence: **high for the header field/append-only fidelity being what differs from the only working implementation; not live-confirmed** (no game launch permitted in this task).

---

## 4. Prototype: offline fix and validation

Directory `_work/texture_swap_research/proto/`:

- `ttpf_pool.py`, `rhash.py`, `zdr.py`, `rsc8.py`, `drawable_write.py`, `mesh.py` -- copies of the read-only helpers used by the prototype (production tools were not edited).
- `fix_pool.py` -- writes the fixed pool and patched drawable into `proto/out/`:
  - Reads stock backup and production pool/zdr (read-only, paths overridable by args).
  - Recovers the 3 new raw tiled allocations from the production pool by their old keys (verifies each old zdr slot key equals `mm3_64(old name)`, computes layout size from the record).
  - Renames each new texture exactly like `dgtex.py make add`: append `_N` starting at 1 until `mm3_64(name) > stock_last_key` and the key is unused.
  - Keeps stock bytes `[0, 0x36700)` (the whole original file up to the old sentinel), overwrites the RDS5 header/chunk table (6 rows still leave ETPF at `0x100`), appends the 3 zlib-compressed bodies at `0x36700` onward with VAs starting at `0x81000`, and writes the new ETPF directory: header `ETPF, 634, 4, 784`, stock record at index 0, new records in key order, stock key then new keys, zeros to `0x1100` (row 1 offset).
  - Sentinel word = file end offset, codec 8, new virtual size `0x3ec000`, pad of the last body (same formula as stock).
  - Patches the zdr's 3 slots to `(new key, joaat(final name))`, keeping all other fields/bytes the same.
- `test_proto.py` -- self-checks (writes nothing; `__pycache__` aside).
- `out/platform.ttpf` (1,904,896 bytes), `out/prop_am_camera_action_01a.zdr`, `out/rename_map.json`.
- `fakegame/`, `fakegame_orig/`, `fakegame_prod/` -- one-pool fake game dirs used to run the repo's own `dgtex.py`; `out/dgtex_*`, `out/or_*` export results.

Reproduce:

```powershell
python _work\texture_swap_research\proto\fix_pool.py
python _work\texture_swap_research\proto\test_proto.py
```

Prototype output summary:

```
stock: count 1 pool 16 key A55E8BE9366FB118 size 222976
  specular : vi_katana_specular (A5FDBA96622F42B5) -> vi_katana_specular (A5FDBA96622F42B5) joaat 26884A5D; VA 0x81000, raw 1441792, stored 295612
  basecolor: vi_katana_basecolor (7AA3E8FBF59F9041) -> vi_katana_basecolor_3 (BADB6B941CA61BB3) joaat E34A2C07; VA 0x1e1000, raw 700416, stored 450313
  normal   : vi_katana_normal (34B18A4744EE8D65) -> vi_katana_normal_5 (C9FE68C2D2A39597) joaat 16B0B96C; VA 0x28c000, raw 1441792, stored 935477
fixed pool: 1904896 bytes, chunks 6, count 4, pool field 784, stated 928 <= room 4096, vsize 0x3ec000, end 0x1d1100
```

Resulting layout (`dgtex.py info` on the fixed pool):

| index | key | texture | record | base / file chunk | codec |
|---|---|---|---|---|---|
| 0 | `A55E8BE9366FB118` | 1024x512 BC7 1 level mode 0 | `ffc37f00110320000100000000000000` (identical to stock) | `0x1000`, file `0x1100`, 218,411 packed -> 524,288 | 8 zlib, pad 213 |
| 1 | `A5FDBA96622F42B5` | 1024x1024 BC3 9 levels mode 0 | `ffc3ff90680220008100000000000000` | `0x81000`, file `0x36700`, 295,612 packed -> 1,441,792 | 8 zlib |
| 2 | `BADB6B941CA61BB3` | 1024x1024 BC1_SRGB 9 levels mode 4 | `ffc3ff9040022002e101000000000000` | `0x1e1000`, file `0x7ea00`, 450,313 packed -> 700,416 | 8 zlib |
| 3 | `C9FE68C2D2A39597` | 1024x1024 BC5 9 levels mode 0 | `ffc3ff90980220008c02000000000000` | `0x28c000`, file `0xeca00`, 935,477 packed -> 1,441,792 | 8 zlib, pad = last body |

Validation performed (all read-only, no game launch):

1. **`proto/test_proto.py` -> `PROTO SELF-CHECKS OK`**:
   - Gfx10 layout tiling round-trip for 64x64/1024x1024, BC1/BC3/BC5, 4 KiB and 64 KiB tiles.
   - Fixed pool: `chunk_count=6`, ETPF at `0x100` (same as stock), `634/4/784`, `16+32*4+784=928 <= 4096` bytes of directory room; row0/row1 words identical to stock; rows strictly increasing in file offset and VA; sentinel offset == file length, VA == header virtual size, sentinel codec/pad == last row codec/pad (8 / last pad); header top byte == 22; keys ascending with stock key at index 0 and all added keys > stock last key; records/keys parallel; stock record bytes identical to stock and stock array chunk untouched; stock raw allocation equals stock backup raw (524,288 bytes); added raw allocations byte-identical to the production pool's raw allocations; each base is 4 KiB-aligned, >= stock virtual size, non-overlapping, with record page field matching.
   - ZDR: RSC8 magic; shader 0 slots exactly `(BADB6B941CA61BB3, E34A2C07)`, `(A5FDBA96622F42B5, 26884A5D)`, `(C9FE68C2D2A39597, 16B0B96C)`; untouched donor slots equal production values; geometry still uses shader 0; vertex count invariant holds.
2. **Repo's own `dgtex.py`** (`DGTEX_GAME=proto/fakegame`, fixed pool placed as `data\ttdb\ui\platform.ttpf`):
   - `check`: `layout matches 4, differs 0, not checked 0` (mode 4 BC1_SRGB, mode 0 BC3, mode 0 BC5, mode 0 BC7).
   - `info`: reports all four keys in `data\ttdb\ui\platform.ttpf` at indexes 0-3, all stored zlib, with the records/addresses above.
   - `where proto/out/prop_am_camera_action_01a.zdr`: the 3 katana keys resolve in `data\ttdb\ui\platform.ttpf` as `1024x1024 BC1_SRGB/BC3/BC5 9 levels 2D mode ... stored as zlib`; donor keys remain as before.
   - `export`: fixed-pool PNG SHA-256 prefixes equal the reference exports: stock `5DEC7D35752B270F` = stock-orig export = production stock export; specular `18FB8F65D4BCC77D`; basecolor `F79359C0D536D895` = production old-basecolor export; normal `F4CF3B4304207270` = production old-normal export.
3. **OpenRAGE v0.9.0** (`_work/tools/openrage/openrage-v0.9.0-windows-x86_64/openrage.exe ttpf ... -o ...`): fixed pool `4 textures ... Read: 4 (4 at full size)` in 529 ms; exported PNG SHA-256 prefixes match stock-orig/production exactly:
   - `or_fixed/000000.png` `443A298C5C64BCEB` = `or_orig/000000.png` = `or_prod/000002.png` (stock BC7)
   - `or_fixed/000001.png` `A0575EEF2F713DEC` = `or_prod/000003.png` (specular)
   - `or_fixed/000002.png` `737BEB5710C6E4CB` = `or_prod/000001.png` (basecolor)
   - `or_fixed/000003.png` `F15882DF18722CE7` = `or_prod/000000.png` (normal)
4. **Production baseline check**: `python VI-Katana\tools\test_katana_pbr.py` -> `katana PBR self-checks OK` on the current production pool/zdr, confirming the existing offline tests do not catch the ETPF header-field defect.

Note: the prototype reused the already-encoded raw allocations from the production pool (byte-identical raw data, not re-encoded), so the only semantic changes are all in the pool/zdr packaging described above. The `.zdr` size is unchanged (482,736 bytes) because only slot keys and name hashes changed.

---

## 5. Recommended production fix (not applied here)

### Option A (recommended): make the offline builder append-only and fix the header

Change `VI-Katana/tools/ttpf_pool.py` and `VI-Katana/tools/build_katana_pbr.py` as follows (the prototype `fix_pool.py` is a working reference; production code was left untouched).

1. **Do not rebuild stock textures through `build_pool()`.** Current `extend_pool()` (`ttpf_pool.py:364-385`) decodes every stock allocation, calls `build_pool()`, which re-sorts all records by key and recompresses/re-records the stock texture (`build_pool` at 288-361; header write at 351-357). Instead:
   - Read the stock file directly: RDS5 `chunk_count`, `size_word`, chunk words; `etpf = align256(24 + (chunk_count-1)*8)`; ETPF header gives `version, n, pool_field` (the 4th number), stock records/keys bytes. Verify the stock ETPF sits at that offset and `chunk_words[-1]` is the file/virtual end.
   - Keep the original bytes up to the old sentinel's file offset (`file_end = (last_word & 0x3FFFFFF) * 256`) and keep stock rows/records/keys as raw bytes unchanged. That preserves stock index 0 and stock chunk data/addresses.
2. **Append new rows/bodies after the stock file end** (new chunk count = stock `chunk_count` + number added = 6; here ETPF stays at `0x100` because `align256(24 + 5*8) == 256`; assert the new ETPF offset equals the stock offset or handle relocation if it ever moves):
   - New VA starts at stock `virtual_size` (`0x81000`); each new texture is appended in ascending-key order, zlib-compressed (codec 8) as one chunk if `raw` length is a multiple of 4096, padded to 256, 12-bit pad stored at bits 52-63 of its chunk word (same word format as `ttpf_pool.py:329-334`).
   - New record: reuse `make_descriptor(..., base=va, mode=mode)` (already matches stock 2D descriptors) and write the 4th word 0.
   - New header words: `RDS5`, `cc_new`, `(0x16 << 56) | new_virtual_size`.
   - **Sentinel**: `((len(out)//256) & 0x3FFFFFF) | (codec << 26) | (((new_vsize//4096) & 0x3FFFFF) << 30) | ((last_pad & 0xFFF) << 52)` with `codec=8`, `last_pad` = last body's pad (this mirrors stock and `texswap.cpp:327`; fixes `ttpf_pool.py:338-341`).
3. **Header 4th field**: write `pool_new = stock_pool_field + 256 * n_added` instead of `n * 16` (`ttpf_pool.py:352`). For stock `pool_field=16` and 3 adds this is **784**. The directory must fit the row-0 chunk: `16 + 32*count + pool_new <= (rows[1].off - etpf)` (here `928 <= 4096`).
4. **Append-only key rule / renaming**: never insert a new key before the stock last key. If `mm3_64(name) <= stock_last_key` or the key is already used, increment suffix `_1`, `_2`, ... until `key > stock_last_key` and unused; return the final `name`, `key`, `joaat(name)` to the caller. For our base names this gives exactly `vi_katana_basecolor_3`, `vi_katana_normal_5`, `vi_katana_specular` (all unused in other stock pools; checked across `data/ttdb`). Keys in other pools are not a collision risk for these values.
5. **ZDR slot patching**: in `build_katana_pbr.py:119-127, 153-177`, compute keys/name hashes from the final (possibly renamed) names and patch `asset-8 = joaat(final name)`, `asset+8 = final key` as now. Update `test_katana_pbr.py:34-98` expectations: stock record/key/index 0 unchanged vs stock backup, keys sorted with all added keys > last stock key, ETPF 4th field == `stock_field + 256*3 = 784`, sentinel codec/pad repeat last body, expected names `_3`/`_5`/specular; keep layout round-trip and decode checks.
6. **Packaging/install** (`package_katana.py`, README, `build_katana_pbr.py` defaults): the output path `mods/ttdb/platform.ttpf` stays the same; the game-side backup `platform.ttpf.vikatana-orig` is already present on this machine, but production build should require `--pool-base` pointing to a **stock** copy (the backup), not the currently patched game file, because after our earlier install the "stock" path now contains the 4-texture pool. (Prototype used the backup; `build_katana_pbr.py:29` currently defaults to the game path, which is no longer stock here.)

Concrete production-equivalent commands (to be run by whoever applies the fix; not run here):

```powershell
# after updating the builder, using the stock backup as base and keeping a copy of the fixed files
Copy-Item 'C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\ui\platform.ttpf.vikatana-orig' 'C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\ui\platform.ttpf.vikatana-orig2'  # optional extra backup
# build outputs go to VI-Katana/mods/... then copy to the game/runner, per README install steps
# (prototype outputs ready for review: proto/out/platform.ttpf -> <game>\data\ttdb\ui\platform.ttpf,
#  proto/out/prop_am_camera_action_01a.zdr -> <vodka>\mods\stream\prop_am_camera_action_01a.zdr)
Copy-Item _work\texture_swap_research\proto\out\platform.ttpf 'C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\ui\platform.ttpf'
Copy-Item _work\texture_swap_research\proto\out\prop_am_camera_action_01a.zdr 'C:\Vidya\vodka\mods\stream\prop_am_camera_action_01a.zdr'
```

(Then launch the game through Vodka/VISE as usual; the file names match the installed destination paths.)

### Option B: run the repo's plugin instead of editing the game file

Possible, but more moving parts for no benefit here:
- It requires `texswap.asi` + `.dgtex` files + `texswap.luau`; for runtime-only texture replacement we would only need the plugin + `.dgtex` files (the Luau script is only for marking/clone spawning). We would need to generate `.dgtex` files for our 3 textures against the **stock** platform pool (`dgtex.py make add NAME TEMPLATE IMAGE OUT.dgtex` — which applies the same `_N` renaming, the same +256/add header, and the same append-after-last-key rule) and copy the plugin to `Vodka\plugins\`.
- The unmodified plugin will not find our game folder because `C:\Vidya\vodka` is not a sibling of a `game` folder (`texswap.cpp:344-346`); we'd need a `game` junction/symlink beside the Vodka folder or a patched plugin. It is GPL-3.0-only, so adopting its code into VI-Katana has license implications.
- Replace-in-memory (`.dgtex` action 1) could also change the look of any object using the stock `platform.ttpf` texture; adding new keys is cleaner.

### Option C: fallback experiments if the fixed offline pool still shows grey in a live run

In order of least effort:
1. Verify the installed pool hash equals `proto/out/platform.ttpf` and the zdr hash equals `proto/out/prop_am_camera_action_01a.zdr`; confirm the log shows the zdr loaded (`[vise-vfs] ... prop_am_camera_action_01a.zdr`).
2. Change the appended bodies to **stored codec 0** (no zlib) like the plugin's memory path (`texswap.cpp:166, 319-320`), still on disk: chunk word codec bits = 0 (and sentinel codec 0), file bytes raw. This isolates any DirectStorage zlib/read-size quirk on appended chunks.
3. Try a single added texture first (only specular, which already has key > stock last key) with count=2 and pool field `16 + 256 = 272`, to isolate multi-add/index issues.
4. If only the stock `platform.ttpf` route still fails, try adding to a different stock pool whose last key we can exceed (the repo's builder picks whichever pool holds the template/keys), or use the plugin runtime path (Option B) which the author verified live on 1.0.2.1.

---

## 6. Risks, unknowns, and what was not checked

- **Not live-verified.** No game launch/install was performed. The ETPF header 4th field (64 vs 784) is the strongest evidence-backed defect, but its exact meaning is unknown even to the plugin author (`texswap.cpp:52`); a live run with `proto/out/platform.ttpf` + patched zdr is the only confirmation.
- **Obsolete keys in production zdr.** If the prototype files are installed, both the pool and the zdr must be replaced together: the new zdr references `BADB6B941CA61BB3` and `C9FE68C2D2A39597`; the old keys `7AA3E8FBF59F9041`/`34B18A4744EE8D65` are no longer in the fixed pool. The current production zdr+pool remain consistent with each other; only the proto pair is consistent for the fix.
- **Trailing metadata zeros.** Stock pools carry nonzero bytes after the key table (`extra 8n + pool` per the OpenRAGE reader); both production and prototype zero that region for the rebuilt directory. The plugin's index interception suggests the game's lookup only consumes header, records and keys, and the +256/add slack is what makes the plugin work, so zeros are likely benign; if a live test disproves this, the next thing to investigate is what those bytes encode.
- **On-disk zlib bodies vs plugin's in-memory stored bodies.** Our chunks are codec 8 zlib; stock uses codec 8, and OpenRAGE and the repo's `dgtex.py` decode them; but the plugin never exercises on-disk zlib reads for added textures. Option C-2 covers this.
- **Stock texture recompression/record differences in production** are fixed by the prototype (stock bytes/record/index untouched), but the production builder's `build_pool` remains buggy for future builds until Option A is applied. `test_katana_pbr.py` must be strengthened as noted, otherwise it keeps passing on a broken pool.
- **Game updates / platform pool changes.** The fixed pool includes the stock `platform.ttpf` bytes from build 1.0.2.1; a game update replacing that file requires re-running the fixed builder against the new stock file and restoring the original backup. The build tool's default `--pool-base` currently points at the game path (which now holds the patched pool on this machine), so production runs must be passed the stock backup explicitly or the default fixed.
- **Plugin path mismatch on this machine** if anyone tries `texswap.asi`: it would look in `C:\Vidya\game` then `C:\Games\Grand Theft Auto VI\game` and do nothing (`texswap.cpp:344-346`). Not installed and not needed for Option A.
- **Licensing**: repo is GPL-3.0-only; `dgtex_layout.py` is a port of GPL-3.0 OpenRAGE code; VISE helpers are MIT. We did not copy repo code into VI-Katana; the prototype uses our own `ttpf_pool.py` and VISE MIT helpers copied into `proto/`. If implementing Option A in production, write the append-only builder fresh rather than pasting GPL code unless VI-Katana's license is compatible.
- **What was skipped/not checked**: no game/Vodka launch, no live VISE log from a run with the prototype, no disassembly of the game's ETPF loader to prove the semantics of the 4th header field, no attempts to compile/run `texswap.asi` on this machine, and no edits to production files or `dist` packaging.

---

## 7. Key repo references

- `README.md:9-18` requirements; `:20-33` install; `:46-54` use; `:56-62` undo; `:69-76` limits; `:77-81` standalone tool; `:83-92` how it works; `:94-104` build; `:106-109` licence.
- `NOTICE.md:1-15` third-party/GPL/MIT notices.
- `plugin/src/texswap.cpp:1-18` mechanism summary; `:42-53` version, game image constants, DirectStorage RVAs/slots, `kRecordBytesPerAdd=256`; `:120-143` PE stamp scan; `:166` chunk word; `:201-232` `.dgtex` loader; `:234-334` pool planning (RDS5/ETPF parse `:242-270`, replace/add rules `:285-321`, limits `:324`, sentinel `:327`, header count/rb `:328-330`); `:336-391` prepare/pool folder/game root guess (`:344-346`); `:394-451` DirectStorage request structs, `ds_open_file`, `serve`; `:453-500` `ds_enqueue` index/data serving; `:527-559` hook installation; `:561-568` restore; `:570-623` chunk-table record scan/swap; `:667-703` worker/retries/status; `:719-767` plugin entry/shutdown.
- `tool/dgtex.py:1-36` commands/doc; `:39-45` `DGTEX_GAME`, formats; `:48-111` hash, `Record`; `:114-174` `Pool` RDS5/ETPF/zlib/BCPack; `:177-202` pools/key parsing; `:370-432` `.dgtex` write/load_image/build_data/pieces_for; `:443-481` `make replace/add` + rename rule; `:516-527` model slot record; `:530-561` slot names/list; `:613-663` `write_clone`/`clone`; `:666-723` `probe`; `:726-857` build helpers (vicerpf, RSC8 header, models); `:882-1024` `build`; `:1027-1057` codecs and `where`.
- `tool/dgtex_layout.py:5-24` Gfx10 patterns/elements; `:26-108` layout/place/take; `:111-118` `layout_for` (tile rule, 2D only).
- `tool/dgtex_encode.py:1-2, 6-23, 151-174` mip chain and BC1/BC3/BC4/BC5/BC7/RGBA/BGRA encoders.
- `scripts/texswap.luau:21-22` storage; `:97-101` nearest object; `:108-144` swap place/remove/freeze; `:126` `VISE::_CREATE_OBJECT`; `:133-136` placement/freeze native; `:184-188` cleanup.
- `C:\Vidya\VISE\docs\vfs-modding-guide.md:33-54, 61-70` VISE VFS mount/stream scope; `C:\Vidya\vodka\mods\README.txt` (loose overrides only under mount folders); `C:\Vidya\vodka\vise.log:4, 75-76, 95-100, 114` build stamp, VFS scan, stream intercept, prop attach.
- Local OpenRAGE copy `_work/openrage-src/crates_rage-formats_src_texture_ttpf.rs:1-28` RDS5/ETPF description; `_work/or-io_ttpf_mod.rs:1391-1420` directory `stated = 16 + 32*count + pool` interpretation; `:1438-1500` row/sentinel checks.
