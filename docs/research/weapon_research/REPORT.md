# GTA VI 1.0.2.1 / VISE 0.7.1 weapon & firearm-animation research

Research-only report for the standalone VI Katana project. No production files under `VI-Katana/`, `VI-Emotes/`, `VISE/`, `C:\Vidya\vodka`, or the game folder were modified; the game was not launched; nothing was installed or packaged. Scratch artifacts live in `_work\weapon_research\`.

Target: **GTA VI Xbox Series 1.0.2.1** (`game_scarlett_master.exe`, build stamp `1794606036`), runner **VODKA / VISE 0.7.1**. Game install inspected read-only: `C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK`. Tools used read-only: OpenRAGE 0.9.0 CLI (`_work\tools\openrage\openrage-v0.9.0-windows-x86_64\openrage.exe`), local repo sources/docs, and public docs/source via web.

---

## Executive verdicts

| Question | Verdict | Short reason |
|---|---|---|
| **A. Add a genuinely new weapon definition (new hash)** | **Technically possible as an archive-modding PoC, not available as a VISE-only mod or a turnkey public workflow.** High effort / high risk. | Definitions are packed PSIN records in `packs.rpf/.../weapon_metadata.rpf`; RPF9 tables are signed and the game rejects rebuilt archives unless a mod loader switches the signature check off. `vicerpf` can rebuild nested archives, add rows and add PSIN items, and its loader has live evidence of rebuilt archives mounting under 1.0.2.1. But no public tool registers a new GTA VI weapon end-to-end, added weapon text labels / catalog registration / icons are untested, and a new weapon model still needs a valid GTA VI drawable. |
| **A. Practical path now** | **Clone a stock carrier** (current Machete approach), or **overwrite an unused stock weapon's metadata/label/model** rather than adding a new hash. | Stock Machete gives all native inventory/wheel/hit/AI/save behavior immediately. Overwriting an existing low-use weapon avoids adding rows/catalog entries. |
| **B. Per-weapon firearm animations via data files** | **Most practical route for firearm sets.** Low-to-medium effort for swapping existing animation families; high effort for adding brand-new clips. | Each `weaponinfo.zmt` has `CWeaponInfo` fields that cluster exactly by weapon animation family (and some resolve to `pistol`, `auto`, `shotgun`, `thrown`, `unarmed`). Swapping those u32 values changes the family the engine selects, while engine blending/aim IK/FP offsets/reload timing stay intact. New clips need new clip-dictionary data and metadata; GTA VI clip editing is emerging (`ragetools/openrage`) but untested in game. |
| **B. Per-weapon firearm animations via runtime pose override (`vi-katana.asi`)** | **Not practical for full firearm state machines today; feasible for one-shot cosmetic/full-body overrides, or for upper-body layering after a substantial plugin extension.** | The plugin has one active full-body `.vian` clip per slot, writes every mapped bone and ancestor, calibrates against full-body standing idle/grounding, and is third-person only. It cannot layer weapon-only clips over live aim/reload/fire/locomotion without a new partial-body write path, live-parent anchoring, state/layer logic and FP verification. |
| **B. Overall recommendation** | **Hybrid, data-first.** | Use data-level `CWeaponInfo` animation-family swaps/replacements for real firearm aim/fire/reload/locomotion behavior; reserve `vi-katana.asi` for one-off cosmetic overlays or later upper-body-only custom clips. |

---

# Topic A — Adding a brand-new weapon

## A1. Where weapons are defined (verified local data)

### A1.1 Weapon definition archive

`packs.rpf/packs/base/data/weapons/weapon_metadata.rpf` (virtual path under `packs.rpf`; `packs.rpf` is ~4.5 GB at game root, the nested archive is 2.9 MB / 141 entries).

Reproduce:

```powershell
openrage.exe --game <GAME> ls packs.rpf/packs/base/data/weapons/weapon_metadata.rpf
openrage.exe --game <GAME> extract packs.rpf/packs/base/data/weapons/weapon_metadata.rpf `
  -o _work\weapon_research\weapon_metadata_xml --as xml
```

Extracted scratch copies:

- `_work\weapon_research\weapon_metadata_xml\weapon_metadata.rpf\entries\*.xml` (141 files)
- `_work\weapon_research\ls_weapon_metadata.json`
- `_work\weapon_research\weapon_xml_summary.txt`

Structure observed:

- **112 `CWeaponInfo` records**, one per weapon folder (`weapon_*`), plus shared metadata files and a root `pso.meta`.
- Each weapon file is PSIN metadata (`.#mt`; OpenRAGE shows 140 `hash_70A06C31` roots plus the 1 `pso.meta` root `hash_3021E8C0`).
- `pso.meta` (entry `000054_a90d6cf3e7a37345.#mt`) holds the 112-name weapon list (`hash_8FAF0800`, e.g. `weapon_melee_machete`) and group mappings (`hash_38C23167`).
- `vicerpf` independently describes the same layout: `weapon_metadata.rpf` holds one `weaponinfo.zmt` per weapon folder, and its field names are hashes; `0xACEC22BE` = item id, `0xBA466B50` = label key into `idb_weapon`, `0x873EF899` = model-name joaat. Sources: `vicerpf\docs\FORMAT.md` "Weapons" (lines 347-356), `vicerpf\src\catalog.rs` (lines 3-10, 18-19).

### A1.2 Machete case study (`weapon_melee_machete`)

Source file: `_work\weapon_research\weapon_metadata_xml\weapon_metadata.rpf\entries\000091_7701d88c057b3854.#mt.xml` (22 top-level items).

OpenRAGE exposes GTA VI PSIN member names as hashes because its name dictionary lacks the GTA VI weapon schema names. Case-sensitive joaat resolves the GTA-V-compatible names; `ragetools/openrage`'s typed GTA VI weapon form confirms the main structure type `0x454C2E3B` is `CWeaponInfo` and lists GTA-V-compatible member names (`src/state/gta6/modding/typed_forms/weapons.rs`). Example mappings in this file:

| Field hash | Resolved name (case-sensitive joaat) | Machete value | Meaning / evidence |
|---|---|---|---|
| `ACEC22BE` | `Name` | `0x28950C71` | `joaat("weapon_melee_machete")` |
| `5CCEFFC2` | `Slot` | `0xBA5151E7` | matches item 0 key (`308ADC12`, value 401); slot/selector id |
| `B86613FF` | `Audio` | `0x28950C71` | audio hash equals weapon name for melee |
| `C30FD4C1` | `FireType` | `0xBAE51864` | `FIRE_TYPE_MELEE` (`VISE\docs\re-deep\explosions-radio-weapons-1.0.2.1.md` §3.4) |
| `66239F17` | `Group` | `0xD49321D4` | `GROUP_MELEE` |
| `2772D9CA` | `WeaponFlags` | 8 hashes | weapon flag bitset |
| `18AD8439` | (GTA VI-specific field) | `200` | likely damage value; not in GTA V schema |
| `A6F0E726` | `MovementModeConditionalIdle` | `0` | mapped via typed form; zero for machete |

Key records in the same file:

- **`CWeaponInfo` base item** — type `454C2E3B`, key `0x28950C71` (`weapon_melee_machete`). References:
  - `4B22373A` -> `[0x28950C71]` (action/ammo record list; item 11 type `F6FF3137` is keyed by the same hash for melee, while pistols use a distinct key such as `0xBB3A4EE1`; likely the `CAmmoInfo`/weapon-action record, not fully named yet).
  - `335ED816` = `0xC35668F8`, `4D8D6337` = `0x3BB1658A` -> items 12/13 type `74632FEE` (shared sub-records).
  - `20FA4150` = `0x95B60125` -> item 14 type `5AD6772F` (component/attachment-related record; firearms point to a much larger set).
- **Weapon spec record** — type `BC92474A`, key `0xED6E6008` (`weaponspec_melee_machete_default`):
  - `A99C100B` = `0x28950C71` (base `CWeaponInfo` id)
  - `B5FBECAB` = `0x9C7E66A5` -> item 3 type `A5791C62` (item descriptor; `72F3252E=0x1F185279`)
  - `4B621302` = `[0x7DE84390, 0xFFCB30A9]` (tags)
  - `2B3BB8DA` = `0.6`, `5483C2E9` = `-1`, `43AB621F` = 2 children (firearms have 15+ component slots here).
  - A second spec item `BC92474A` key `0xD5B28DE0` also references base `0x28950C71` (alternate/variant spec; its label key is 0).
- **Label/item record** — type `8D690CCF` key `0x75828886` has `BA466B50=0xED6E6008` (label key). A second `8D690CCF` key `0x140F2085` also points to `0xED6E6008` with `8BE4F909=[0xAFF6A5C7]`.
- **Model/part records** — type `85492DC3` keys `0x27C3FBF5` and `0x39127635`; `873EF899` = `0x7C76820C` = `joaat("w_me_machete_01")`. Actual drawables in `data.rpf/models/weapons.rpf`:
  - `w_me_machete_01.#dr` (38,768 bytes)
  - `w_me_machete_01_mid.#dr` (216,304 bytes)
  - `w_me_machete_01_hi.#dr` (271,376 bytes)
  - (`_work\weapon_research\ls_models_weapons.json`; 2,868 entries in `models/weapons.rpf`).

### A1.3 Localization

- Text table `idb_weapon` is the file with 64-bit name hash `8756a159d58e61f7` under `data.rpf/data/lang/american_final.rpf/entries/000089_8756a159d58e61f7.#ldbmt` (362 labels).
- It contains:

```xml
<Item key="hash_ED6E6008">
  <Value type="hash_A8478889">
    <Text>Machete</Text>
  </Value>
</Item>
```

Scratch copy: `_work\weapon_research\american_entries_xml\entries\000089_8756a159d58e61f7.#ldbmt.xml`.
Key = **weaponspec hash** (`0xED6E6008`), not base weapon hash. This matches Kerosene's independent finding that `0x5875B5DC` (Klose K17) is keyed by its weaponspec hash in the English weapon text table (`data.rpf`, table `8756a159d58e61f7`). Kerosene also reports the table holds manufacturers/calibers/descriptions, and that the item catalog (`catalog_sp.zmt`, class `weapon`) now lists 130 weapons in 1.0.2.1 (`https://kerosene.gg/research/weapons/weapon-list-and-hashes/`).

### A1.4 Icons / textures

- Weapon texture pools exist at:
  - `data/ttdb/weapons/ttdb_weapons.ttpf` — 2,255 textures
  - `data/ttdb/weapons/weapon_liveries.ttpf` — 705.5 MB
  - `data/ttdb/ui/ttdb_ui.ttpf` — 10,013 textures
  - `data/ttdb/ui/platform.ttpf` — 1.8 MB (currently patched by VI Katana for the custom prop's PBR textures; stock backup `platform.ttpf.vikatana-orig`)
- Counts verified with `openrage ttpf <file> --count 5`; scratch logs: `ls_data_rpf.json`, `ls_weapon_metadata.json`.
- **Not resolved in this pass:** the exact UI texture key(s) / item-catalog field that bind a weaponspec to its inventory card and weapon-wheel icon. OpenRAGE's `find weapon --in data.rpf/data/ui` returned no named entries; UI icon linkage is likely via item catalog / UI metadata hashes, not a path containing "weapon". Treat icon binding as an unknown needing a focused UI/catalog trace.
- What is known: `vicerpf` supports replacing and **adding** textures in `.ttpf` stores and rebuilding them; live test 7 (2026-12-16) loaded a rebuilt `ttdb_ui.ttpf` with two added textures (not seen on screen in that run), and live test 9 added a new `vr_added_tile` texture and drew it in the map Progress tab via the map screen's UI flow (`vicerpf\docs\REFERENCE.md` Mods, "Texture stores", launches 7 and 9). So the texture container is writable; pointing the weapon wheel at a new key is the open part.

### A1.5 Inventory / equip / slot / wheel behavior

- **Carry limits:** protagonist/mission inventories allow **2 longarms (class 3), 2 shortarms/sidearms (class 2), 1 non-exempt class-1 weapon**; limits are read from `CWeaponInventory` (`+0x230..+0x250`) and carry class from `[CWeaponInfo->+0x10 + 0x30]` (`VISE\docs\re-deep\inventory-weapons-combat-1.0.2.1.md` lines 15-18, 98-100). Raising limits to 50 still gave only 2+2+1 physical places on the body in Kerosene's tests (`https://kerosene.gg/research/weapons/known-limits/`).
- **Weapon registry:** `CItemInfoManager` (`.data:0x0A922F88`), `CAmmoInfoManager` (`.data:0x0A922F80`), `CInventoryManager` (`.data:0x0A922BD8`). All weapon/ammo/group identifiers are 32-bit lowercase JOAAT (`VISE\docs\re-deep\explosions-radio-weapons-1.0.2.1.md` §3.1).
- **No registration native:** no native in the 1.0.2.1 catalog registers a new weapon/item definition; `GIVE_WEAPON_TO_PED`/components/tints from GTA V are absent or replaced (`VISE\docs\natives-verified-1.0.2.1.md`; Kerosene "known limits").
- **Grant path:** `WEAPON::_GIVE_WEAPON_TO_PED_WITH_OPTIONS` (`0xF6B90B9A3B4F8493`) resolves the option struct's `+0x14` **`weaponspec_*` idb_weapon hash** via `0x14AAE38B8` (or `+0x10` weapon hash via `CWeaponInfoManager`). `VISE::_GIVE_ITEM_TO_PED` wraps this native with the script task token (`VISE\docs\natives-verified-1.0.2.1.md` line 206; `VISE\docs\luau-cookbook.md` lines 1530-1545). The cookbook's example passes `0x5875B5DC`, which is `weaponspec_pistol_polymer_default` (Klose K17), confirming the argument is the weaponspec hash.
- **Readback/equip:** `WEAPON::GET_SELECTED_PED_WEAPON` (`0x04A85C40` -> `0x0213C790`) reads `[CPedWeaponComponent+0x90]+0x28`; `SET_CURRENT_PED_WEAPON` resolves a weapon hash through `0x01AEEA70` (`VISE\docs\re-deep\inventory-weapons-combat-1.0.2.1.md` lines 274-278). `HAS_PED_GOT_WEAPON` checks ownership.
- **Implication:** if a new weaponspec hash exists in the loaded weapon metadata (and catalog/idb tables as required), the normal grant/equip path should resolve it, because the natives are hash-driven and have no fixed weapon table in `.text`. This is **inferred, not tested**; `IS_WEAPON_VALID` and `GET_WEAPONTYPE_GROUP` are also hash-driven queries and would be the first runtime checks.

---

## A2. Can loose mods / VISE / VODKA load a new weapon definition?

### A2.1 What VISE 0.7.1 / VODKA can do today

- `vise-vfs` Layer 1 (`mods/<mount>/...` -> `<mount>:/...`) intercepts path-addressed files through `fiDeviceLocal`; Layer 2 (`mods/stream/`) swaps/registers single RAGE9 streaming assets via `RawStreamer` (`VISE\docs\vfs-modding-guide.md` lines 33-53; `VISE\plugins\vise-vfs\README.md` lines 7-30).
- Layer 1 has no archive-row insertion: it cannot add a new weapon folder inside `weapon_metadata.rpf` or a new row in `packs.rpf`. It could only redirect a whole path-addressed file/archive (e.g. `mods/g/common.rpf`), which still requires a valid signed archive unless something else disables the signature check.
- VISE's live log on this install shows Layer 1 idle (`0 loose override(s) across 0 mount(s)`), Layer 2 used only for the streamed katana prop (`intercepted_at_mount ... prop_am_camera_action_01a.zdr`) (`C:\Vidya\vodka\vise.log` lines 75-100).
- VISE does have runtime **text label override** (`VISE::_SET_TEXT_LABEL` / `_CLEAR_TEXT_LABEL`, `VISE\docs\luau-cookbook.md` §6 lines 846-884), useful for spoofing the display name of a stock carrier without touching archives.
- VISE has no weapon-definition registration API and no item-catalog/weapon-metadata writer. `VISE::_CREATE_OBJECT` spawns a prop by 64-bit model hash through `OBJECT::CREATE_OBJECT_NO_OFFSET`; it does not register or grant a weapon (`VISE\docs\luau-cookbook.md` lines 1512-1528).

### A2.2 RPF9 signing and what tools bypass it

- RPF9 archive tables are signed; the game refuses rebuilt archives because only the maker can sign the table (`ragetools/openrage` `GTA_VI_Builds.md` "How an edit is saved"; `GTA_VI_Modding.md` "The limit").
- **`vicerpf` + `vicerpf_mods.dll` mod loader**:
  - `vicerpf` reads keys from the user's own `game_scarlett_master.exe`, opens/rebuilds RPF9 archives including nested archives, and can `add`, `replace`, `remove`, `rename`, `repack`; writes go to a mods folder, never the original.
  - Rebuilt archives have a stale signature; the game loads them only with the signature check switched off. `vicerpf_mods.dll` (a mod loader for VIctory/forks, darner, larp/forks, and VODKA via `LARP_MODS_DIR` or `--mods`) does that in memory.
  - Live evidence in `vicerpf\docs\REFERENCE.md` "Mods": a rebuilt `common.rpf` (2026-12-01) loaded with the check off; later launches ran rebuilt `data.rpf` (459 MB), `audio.rpf` (28.5 GB), `textures.rpf` (184 MB), `levels.rpf` (76 GB), and `data\ttdb\ui\ttdb_ui.ttpf`; added map entities, added texture-store textures, edited text-table labels, replaced sounds and textures all loaded or were read. Not every feature was seen on screen; details are listed in the doc. Newly *added* text-table labels are explicitly noted there as not yet shown in game.
  - `vicerpf add` supports new entries. In an archive whose type-11 entries are PSIN files (not resources), a new `weaponinfo.zmt`-style file can be added as a file entry; adding a new nested archive/row triggers a rebuilt parent archive (`vicerpf\docs\REFERENCE.md` "Writing"; `FORMAT.md` "Writing").
  - `.patch.json` supports adding/altering XML items in arrays/maps for metadata that `vicerpf` converts to XML (used for map files and UI metadata); it is generic, not weapon-aware (`vicerpf\docs\REFERENCE.md` "Mods", lines ~1034-1045).
- **`ragetools/openrage` (newer fork, public as of Dec 2026)**:
  - Supports GTA VI metadata value edits, `.rpf9 add/replace/build`, archive patched copies that preserve the signed table when the edit fits in place, and a mod loader `or_loader.dll` that patches the mount-time signature check (`RVA 0x8EC200` pattern) and serves loose `data/`/`files/`/`stream/` mods.
  - Its docs explicitly say **no GTA VI file written by OpenRage has been run in the game** (as of the repo docs), and rebuilt archives are refused by the game without the loader. It does have typed GTA VI weapon metadata forms for known GTA-V-named fields and a generic metadata editor for the rest (`ragetools/openrage` README; `docs/features/GTA_VI_Builds.md`; `src/state/gta6/modding/typed_forms/weapons.rs`).
- **Local OpenRAGE 0.9.0** (`Two-Play/openRAGE`) is read-only for GTA VI archives (`README.md` status table); useful for inspection, not writing.

### A2.3 Is editing existing packed metadata in place required?

- **For a brand-new hash:** yes, you must add rows (new weapon file, label/catalog entries, likely `pso.meta` list entries). That requires a **rebuilt archive** plus a signature-check-off loader (`vicerpf_mods.dll` or `or_loader.dll`), or a loader that serves loose nested files directly.
- **For an existing weapon identity (same hashes):** no new rows are needed. Value-only edits to `weaponinfo.zmt`, `idb_weapon` text, etc. can fit a **patched copy** that preserves the signed table (ragetools/openrage's patched-copy path) or a rebuilt archive served by `vicerpf_mods.dll`. This is substantially lower risk than adding rows.
- **Current blockers for a new hash:**
  1. No public end-to-end example of registering a new GTA VI weapon with `CItemInfoManager` / item catalog (`catalog_sp.zmt`) / wheel UI.
  2. Whether `pso.meta`'s 112-name list, `weapon_metadata.rpf` folder count, or catalog hashes must be updated in lockstep is untested.
  3. Adding a **new label** to a PSIN text table has not been shown in game by `vicerpf` (edited labels were; added labels: "Not yet shown in the game: whether it finds an added label", `FORMAT.md` Text tables). The `ragetools/openrage` text-table editor exists but is also untested in game.
  4. New weapon model: `models/weapons.rpf` entries are GTA VI drawables/fragments (`.dr`/`.ft`). `vicerpf` only converts models out; `ragetools/openrage` claims GTA VI model write from glTF in its table, but notes no game run. Reusing a stock model hash avoids this.
  5. Icon/UI linkage key is unresolved.
  6. Loader coexistence with VISE/VODKA (both inject hooks; VISE uses `xinput1_4.dll` + plugins; `vicerpf_mods.dll` would sit in `C:\Vidya\vodka\mods`) is unverified.

---

## A3. What existing public tools support

| Capability | `vicerpf` | `ragetools/openrage` | Local OpenRAGE 0.9.0 | VISE 0.7.1 / `vise-vfs` |
|---|---|---|---|---|
| Read GTA VI RPF9/nested archives | yes | yes | yes | no (runtime hook only) |
| Add/replace/remove RPF rows | yes (`add`, `replace`, `remove`, `repack`) | yes (`rpf9 add/replace/build`) | no (read-only for GTA VI) | no |
| Rebuild nested archives | yes | yes | no | no |
| Edit PSIN metadata values | yes (XML round-trip; PSIN items can be added to arrays/maps) | yes (metadata editor; typed forms for known weapon fields) | no | no |
| Add new weapon definition/catalog entry | generic `add`/`patch.json`; **no weapon wizard** | generic metadata/archive editing; `or-weapons` crate targets GTA V XML weapon files, not GTA VI PSIN weapon registration | no | no |
| Add new text-table label | writer supports adding labels; live game display of an added label untested | text table editor exists; untested | no | runtime `_SET_TEXT_LABEL` only |
| Add/replace texture-store texture | yes; live-tested adding textures to `ttdb_ui.ttpf` and drawing one via UI flow | yes (texture pack write) | no | runtime prop/stream only |
| Bypass RPF table signature | `vicerpf_mods.dll` (live-tested rebuilt archives) | `or_loader.dll` (code/pattern documented; not run in game by project) | n/a | no |

Sources: `vicerpf\docs\REFERENCE.md`; `vicerpf\README.md`; `vicerpf\docs\FORMAT.md`; `https://github.com/ragetools/openrage` README and docs; `VISE\docs\vfs-modding-guide.md`.

---

## A4. Hybrid / fallback options (ranked by practicality)

1. **Current Machete carrier + script-level spoof (works today, lowest risk).**
   - Stock Machete spec `0xED6E6008` provides inventory, wheel, carry slot, hit windows, damage, NPC use, saves.
   - Hide stock weapon and attach custom prop; runtime pose overlay; optionally override the `Machete` label at runtime with `VISE::_SET_TEXT_LABEL(0xED6E6008, "Katana")` (label shown everywhere the game draws that label; exact weapon wheel/inventory label rendering not tested).
   - Limits: identity/icon/name in wheel and inventory cards, FP/wheel preview, NPC Machetes, audio, hit timing/reach/damage all remain Machete (`VI-Katana\README.md` Limits §1-6).
2. **Overwrite an unused/low-impact stock weapon in place (medium effort, medium risk).**
   - Pick a weapon that rarely appears in normal play (e.g. Pool Cue `0x25DCBACC`, Spade `0x44B3E022`, or another niche melee/tool). Edit its `weaponinfo.zmt` values to clone Machete/Katana behavior (same file, same hash; no new registration), change its label in `idb_weapon`, and optionally replace its model drawable.
   - Avoids new-row registration, catalog and `pso.meta` problems. Risks: NPC/world spawns or missions using that weapon change; saves/loadouts referencing it change; model replacement still needs a valid GTA VI drawable pipeline.
   - Value-only edits that keep body length can use a patched copy; label text length changes may rebuild `american_final.rpf`/`data.rpf` and require the loader.
3. **New weapon hash via rebuilt `packs.rpf` + `data.rpf` (PoC, high effort/risk).**
   - Clone Machete file, new IDs, new label, stock model initially; rebuild nested archives; load with `vicerpf_mods.dll`; test `IS_WEAPON_VALID`, `_GIVE_ITEM_TO_PED`, `HAS_PED_GOT_WEAPON`, `SET_CURRENT_PED_WEAPON`, `GET_SELECTED_PED_WEAPON`, save/load, wheel/inventory/icon, NPCs.
   - Only after grant/equip works, add a custom model/icon and catalog/wheel entries.

---

## A5. Realistic proof-of-concept path for a new weapon hash

**Phase 0 — baseline instrumentation (no new weapon):**
- In a test script, call and log `WEAPON::IS_WEAPON_VALID(0xED6E6008)`, `WEAPON::GET_WEAPONTYPE_GROUP(0xED6E6008)`, `HAS_PED_GOT_WEAPON`, `_GET_MODIFICATIONS_OF_WEAPON_ITEM`, etc., to confirm hash-driven behavior on stock data.
- Confirm `VISE::_GIVE_ITEM_TO_PED(ped, weaponspec_hash, 1)` accepts a weaponspec hash and that `HAS_PED_GOT_WEAPON(ped, weaponspec_hash,...)`/`GET_SELECTED_PED_WEAPON` agree (already used by VI Katana for `0xED6E6008`).

**Phase 1 — value-only data experiment (no new rows):**
- Extract `weapon_metadata.rpf/<weapon>/weaponinfo.zmt` and `idb_weapon` text table.
- Make a same-length edit to an existing weapon (e.g., change a numeric/flag value or a label of equal length) to validate the patched-copy or rebuilt-archive loader path under VODKA+VISE.
- If using `vicerpf`: build a mod with the edited `packs.rpf`/`data.rpf` (or inner entries), install `vicerpf_mods.dll` into `C:\Vidya\vodka\mods` (or `--mods`), launch once, verify `vise.log` + `vicerpf` loader log, then test the value in game.
- If using `ragetools/openrage`: use `rpf9 fits` / `rpf9 patch` to produce a patched copy for a same-length edit; install `or_loader.dll` if using rebuilt archives. (Remember its docs say no GTA VI written file has been run in game by that project.)

**Phase 2 — clone Machete as a new hash (stock model first):**
- Copy Machete `weaponinfo.zmt` XML/PSIN as a new entry `weapon_melee_katana/weaponinfo.zmt` in `weapon_metadata.rpf`.
- Rewrite at minimum:
  - `CWeaponInfo` `Name` -> `joaat("weapon_melee_katana")` (new base weapon id)
  - new spec id `joaat("weaponspec_melee_katana_default")` on the `BC92474A` record, referencing the new base id
  - new unique ids for the label/item descriptor and the secondary spec if kept (avoid collisions with Machete's `0x9C7E66A5`, `0xD5B28DE0`, `0x75828886`, etc.)
  - model hash can stay `w_me_machete_01` (0x7C76820C) initially, or point to an existing stock model
- Add `weapon_melee_katana` to `pso.meta` name list (`hash_8FAF0800`) and, if needed, its group maps (`hash_38C23167`); test first without/with this to see whether it is a hard requirement.
- Add a new `idb_weapon` label keyed by the new spec id -> `Katana` in `american_final.rpf` (and other language tables later). Because added labels are untested in game, a fallback is to temporarily reuse an existing label key or edit an unused label of the same length.
- Rebuild `weapon_metadata.rpf`, `packs.rpf`, `american_final.rpf`, `data.rpf` via `vicerpf`/`ragetools/openrage`; load with signature-check-off loader.
- Test in order: archive loads → `IS_WEAPON_VALID(new_spec)` → `_GIVE_ITEM_TO_PED(new_spec,1)` → `HAS_PED_GOT_WEAPON` → `SET_CURRENT_PED_WEAPON`/`GET_SELECTED_PED_WEAPON` → inventory/wheel/equip/save → label → icon.
- If grant works but wheel/catalog does not show it, inspect `catalog_sp.zmt` item catalog (Kerosene reports class `weapon`, 130 entries) and UI metadata; no public tool has done this for a new GTA VI weapon yet.

**Phase 3 — presentation:**
- Model: either keep a stock drawable or author a new GTA VI drawable/fragment (`.dr`/`.ft`) and add it to `models/weapons.rpf`. Tooling: `ragetools/openrage` claims glTF→GTA VI model write; `vicerpf` does not write models. This is a separate risk.
- Icon: add texture to `ttdb_weapons.ttpf`/`ttdb_ui.ttpf` via `vicerpf`/OpenRAGE and wire the catalog/UI key (unresolved).
- Audio/attachments/ammo: clone Machete's records; for firearms clone an existing firearm's component/ammo sub-records and model parts.

**Effort estimate:** Phase 1 low (hours); Phase 2 high (days, with likely dead ends around catalog/UI/label addition); Phase 3 high/unknown (model/icon pipeline).

---

# Topic B — Using different animations for firearms

## B1. How GTA VI associates weapons with animations (verified data)

### B1.1 Per-weapon selector fields in `weaponinfo.zmt`

Each of the 112 `CWeaponInfo` records was extracted (`_work\weapon_research\weapon_main_rows.json`, generated by `extract_main_rows.py`). Several GTA VI-specific `CWeaponInfo` fields cluster **exactly by animation/behavior family**:

| Field in `CWeaponInfo` (hash) | Machete value | Observed grouping across 112 weapons |
|---|---|---|
| `0xB5DB43FC` (unnamed GTA VI field) | `0xE2E6A20D` = `joaat("unarmed")` | melee/tools = `0xE2E6A20D` (19); pistols/revolvers/SMG/flaregun/stungun = `0x74D02303` (18); long guns (rifle/shotgun/sniper/launcher/heavy MG) = `0x2CA88393` (29); thrown/sports = `0x84744457` (10) |
| `0x9BE58CF6` -> member `0x6C0657FB` | `0x113FFFBE` | melee/equipment/unarmed = `0x113FFFBE` (48); pistol/revolver/some tacrifle = `0x797EF586` = `joaat("pistol")` (19); thrown/sports = `0x84744457` = `joaat("thrown")` (11); SMG/heavy = `0xF507F2FB` (10); shotgun = `0xB4868845` = `joaat("shotgun")` (7); autorifle = `0xB56E9E7A` = `joaat("auto")` (6); sniper = `0xAA2B639B` (4); etc. |
| `0x9BE58CF6` -> member `0x9589918D` | `0xAA2B639B` | default for 105 weapons; `0x426AE149` for the 7 shotguns |
| `0xEAEF1AFF` | `0x5C9279F5` | melee/tools/thrown/others = `0x5C9279F5` (66); pistol/revolver = `0x1CE68B96` (13); SMG = `0x4B6DC28C` (7); shotgun = `0x0B202B4C` (7); sniper = `0x4C065CA5` (4); autorifle/tacrifle = `0xABD60914` (9); heavy MG = `0x03165CE6` (2); launcher = `0xA300EF01`/`0xCD2856CF` |
| `0xBC173FCD` | `0` | melee/thrown = `0x2623FD93` (14); most guns = `0xDD45D5AC` (39) |
| `0xAB58157D` = `PickupHash` (resolved via typed form) | `0x9472BBB4` | pickup hash, not an animation selector |
| `0xA6F0E726` = `MovementModeConditionalIdle` | `0` | mapped via typed form |

Notes:
- `0x797EF586`, `0xE2E6A20D`, `0xB56E9E7A`, `0xB4868845`, `0x84744457` were matched by computing joaat of candidate clip/name tokens and by the literal names `pistol`, `auto`, `shotgun`, `thrown`, `unarmed`. `0x113FFFBE`, `0x74D02303`, `0x2CA88393`, etc. did not match any plain clip-name token we generated, but their grouping is unambiguous.
- `0x9BE58CF6` is a nested GTA VI sub-record inside `CWeaponInfo`; its `0x6C0657FB` member is almost certainly the **weapon animation family/profile key** (it literally takes values `pistol`, `auto`, `shotgun`, `thrown`, `unarmed`). `0xB5DB43FC` may be the corresponding **loco/stance class**. Exact member names are not public (GTA VI `weaponinfo.zmt` field names are hashes; vicerpf says field names not known; Kerosene says only about 200 GTA-V names matched and lists field-by-field tables as an open question).
- The same `CWeaponInfo` type also has first-person fields from the GTA V schema: `FirstPersonAimFovMin/Max`, `FirstPerson*Offset`, `FirstPerson*RotationOffset`, `FirstPersonScope*`, `FirstPersonDrivebyIKOffset`, etc. (`ragetools/openrage` `crates/io/or-io/src/meta/typed/weapon_info.rs`). These are camera/weapon placement offsets, not separate animation sets.

### B1.2 Clip dictionaries and clip-set metadata

- Clip archives are listed in `common.rpf/data/anim/anim.meta` (extracted to `_work\weapon_research\common_ai\anim.meta`), including:
  - `platform:/anim/ingame/gameplay/clip_combat.rpf` — 2,306 entries
  - `platform:/anim/ingame/gameplay/clip_melee.rpf` — 438 entries
  - `platform:/anim/ingame/gameplay/clip_ai_combat.rpf`, `clip_inventory.rpf`, etc.
  - megadictionary `anim.rpf/anim/megadictionaries/gameplay/combat/clip_mega_combat.rpf` — 358 entries
- Example clip names (from `_work\weapon_research\ls_clip_combat.json`, `ls_mega_combat.json`):
  - `gameplay@combat@weapon@autorifle@carbine_01@reload@empty@ready_1h@single_handed_crouch@rh.#cd`
  - `gameplay@combat@weapon@autorifle@carbine_01@weaponblock@2h@rh.#cd`
  - `gameplay@combat@weapon@shotgun@pumpaction_01@racking@loco@stand@rh.#cd`
  - `gameplay@combat@weapon@grip@primary@pistol@normal@default@lh.#cd`
  - `mega_gameplay@combat@weapon@sniper@service01@reload@empty@rh.#cd`
  - `mega_gameplay@combat@stand@handgun@sweep@ready_2h.#cd`
  - `mega_gameplay@combat@crouch@long_gun@intro@...`
- Naming pattern: `gameplay@combat@weapon@<family>@<weapon_model_token>@<action>@...`; aim/loco/state clips are mostly family/class-level (`handgun`, `long_gun`, `rpg`, `smg`, etc.), while reload/racking/weapon-block clips often name a specific weapon token (`pistol@polymer_01`, `autorifle@carbine_01`, `shotgun@pumpaction_01`, `sniper@service01`).
- No separate first-person weapon clip dictionary was found in `clip_combat`/`clip_melee`/`mega_combat` names (no `first_person`/`fp` weapon clips; only `gameplay@shared@fp_constraints` in traversal search). First-person appears to reuse weapon clips with camera/offset fields (`FirstPerson*` in `weaponinfo.zmt`) and `WACV_*FPS*` transitions. Verify before relying on this.

### B1.3 Clip-set / action index metadata

- `common.rpf/data/ai/weaponactionindices.meta` (`CWeaponActionHashToIndexMappings`, 503 lines):
  - `ClipSetIndices`: **331** logical `WACV_*` actions, including `WACV_GUN_ARM_NORMAL`, `WACV_GUN_AIM_NORMAL/CROUCH/HIP/IRON_SIGHT`, `WACV_RELOAD_ARM_*`, `WACV_GUN_TRANS_*`, `WACV_WEAPON_AIM_FPS_SWAP`, `WACV_GUN_TRANS_FPS_SWAP_*`, `WACV_GUN_CHAMBER_*`, `WACV_GUN_FLIP_*`, `WACV_SCOPED_KIT_*`, `WACV_SPECIAL_WEAPON_*`, `WACV_SPORTS_*`, `WACV_FISHING_*`.
  - `FPCameraConstraintIndices` (`WCCW_WEAPON_*`), `FPCameraOffsetIndices` (`FPCO_WEAPON_*`, `FPCO_GUN_*`), `RangeSetIndices` (`WARS_GUN_INTRO_*`), additive template / FP torso space / reload action type / aim IK base bone offset sets.
- `common.rpf/data/ai/aimupperbodydata.meta` (`CAimUpperBodyDataBlock`): upper-body aim/reload state blends and timing (`GunNormalAimToLocoAim=0.5`, `GunToChamber_AI=0.4`, `BlendInDurationForReload=0.3`, `BlendInDurationForFPS=0.2`, etc.).
- `anim.rpf/anim/clip_sets/runtime_clip_sets.#mt` (8.7 MB) and `anim.rpf/anim/motion_sets/motion_sets.#mt` (2.2 MB) are the runtime set/motion tables (hashed keys/values; OpenRAGE converts them to XML in `_work\weapon_research\anim_meta\`).
- No standalone `weaponanimations.meta` file was found in the inspected archives; the per-weapon selectors are in `weaponinfo.zmt` + these shared set tables.

---

## B2. Data-level swapping and adding of per-weapon animation sets

### B2.1 Swapping to another existing family (practical experiment)

Hypothesis: copy the animation-family fields from a donor weapon's `CWeaponInfo` into a target weapon's `CWeaponInfo` in `weaponinfo.zmt`:
- `0xB5DB43FC` (stance/loco class)
- `0x9BE58CF6` sub-record: `0x6C0657FB` (and `0x9589918D` if family differs, e.g. shotgun)
- `0xEAEF1AFF`, `0xBC173FCD` (and possibly `0xAE885624`, `0x61B035F5`, `0x3E142ED0`, `0x574EAA3E`, `0xF4095EC4`, `0xC3442753`, `0xE081BAC0`, `0x88CEF3A6`, `0xFE21B5F3` if they encode animation/camera/behavior data; these are all GTA VI-specific fields and were not resolved by name)

Because these are u32 hashes in a PSIN body, a same-size value edit is a good candidate for a **patched copy** (signed table preserved) or a rebuilt archive + `vicerpf_mods.dll`. Start with a single weapon (e.g., a pistol) and change only `0x6C0657FB`/`0xB5DB43FC` to see which clips the engine selects; log/observe reload, fire, aim and locomotion. No public source documents these GTA VI-specific field semantics, so this is an empirical experiment.

If only per-weapon **reload/fire clip variants** are desired, another data-level route is to replace the existing clip dictionary entries referenced by the game (e.g., a specific `..._01` reload/weaponblock dictionary) with modified animation tracks. That affects every weapon using that dictionary unless a new dictionary is cloned and referenced.

### B2.2 Adding genuinely new animation sets/clips

What would be needed:
1. New clip dictionary data (`. #cd` / megadictionary entries) containing the new clips on the player skeleton.
2. Entries in `runtime_clip_sets.#mt` / `motion_sets.#mt` (and possibly `dictionary_meta`/megadictionary registries) mapping logical `WACV_*`/motion-set hashes to the new clips.
3. A weapon (or weapon family) selector pointing at the new set — either a new family hash in `CWeaponInfo`'s selector fields (if the engine accepts an unregistered family name), or editing the shared tables for an existing family/weapon token.
4. Archive rows added (new dictionary / metadata) → rebuilt archive + signature-check-off loader.

Public tooling status:
- **Local OpenRAGE 0.9.0**: GTA VI clip dictionaries are read-only; `clips` lists/plays clips, no write.
- **`ragetools/openrage`**: documents GTA VI animation editing (clip keys, window, rate, name, tracks added/removed/held; motion loop bit), with `gta6 anim replace` and glTF animation import; says no file it wrote for GTA VI has been run in the game. It can write metadata values and archives (patched copy or rebuilt + `or_loader.dll`).
- **`vicerpf`**: can rebuild archives and add PSIN rows/items, but has no animation clip writer; it can add entries generically if you can produce valid `. #cd` bytes.
- **Public animation browsers**: Leonidapedia animations (38,244 exported clips, 3,843 weapon-handling clips in 806 dictionaries) and six.mics.dev animation list; useful for finding donor clips, not for authoring new ones. `ragetools/vi-data` publishes `animations.json` (62,384 clip dictionaries) and clip lists.
- **Bottom line:** replacing an existing weapon's family selector is feasible now; authoring/registering a brand-new GTA VI clip set is not a supported public workflow and remains a research project.

---

## B3. Runtime pose-override analysis (`vi-katana.asi` + `pose_core.hpp`)

### B3.1 Current mechanics

From `VI-Katana\src\plugin.cpp`, `src\pose_core.hpp`, `scripts\vi_katana.luau`, and `VI-Katana\README.md`:

- **Hooks** (GTA VI 1.0.2.1 RVAs):
  - `eval_pose` `0x04DA5740` (before original; writes frame channels, then game FK runs)
  - `fast_pose_job` `0x048AB040` (LOD/crowd path)
  - `cloth_job` `0x048B0590` (writes before cloth, resets cloth/jiggle solvers, cleans arm helpers after)
  - `crExpressions` `0x0435EC20` (`crmtMotionTree::Evaluate`: original runs first, then plugin writes pose because the motion tree rebuilds the frame)
  (`plugin.cpp` lines 46-54, 1503-1611; `VISE\docs\re-deep\skeleton-pose-1.0.2.1.md` explains why frame-channel writes before `eval_pose` work and why post-pass model-space writes are read by weapon attachment.)
- **Slots / state:** `kSlots = 8`; each slot holds one active `Active` clip plus one outgoing `prev` for crossfade (`plugin.cpp` lines 88, 94-182, 1363-1443). `play` accepts `clip`, `ped`, `loop` (`from_loop` starts at loop section), `blend` (0.02-1.0 s override), `rate` (0.25-3.0) (`plugin.cpp` lines 12-19, 1724-1805, 1830-1855). Default blend 0.30 s in, 0.30 s switch, 0.35 s out (`plugin.cpp` lines 84-86).
- **Clip format (`.vian` v3):** 66 RDR2/GTA bone entries, 30 fps, optional intro+loop (`loop_start`), per-frame body offset in metres and per-bone **absolute world rotations** (RAGE x-along-bone convention), `flags=3` (`kAlignAxis`) + `kPelvis` on pelvis/spine-root (`pose_core.hpp` lines 1-5, 127-205, 617-794; `converter\README.md` §2).
- **Retargeting/writing:**
  - `Retarget::prepare` maps each clip bone tag to the live skeleton, requires pelvis + >=8 mapped bones, computes basis from pelvis/head/upper arms and live idle when available, computes leg-length scale and ground bias (`pose_core.hpp` lines 640-954).
  - `in_write` = every mapped bone **and every non-root ancestor of a mapped bone** (`pose_core.hpp` lines 841-852). Therefore a clip that includes pelvis/spine writes the torso/arms/head and the whole ancestor chain; legs are only untouched if leg bones are absent from the clip entries (they are not ancestors of pelvis/spine descendants), but pelvis/spine are still driven.
  - `evaluate` samples the clip, computes world rotations from the clip's absolute world rotations + basis, writes local rotations for `write[]`, enforces a 1-DOF elbow hinge and clavicle clamp for v3 clips, and computes body offset with grounding bias/clamps (`pose_core.hpp` lines 961-1170).
  - `plugin.cpp` filters unwritable bones (no track / shared channel / unposed LOD), blends each written rotation channel with slerp weight `w`, writes body-position channels only for flagged offset bones, resets unwritten arm-helper bones to bind, and triggers GTA VI's cloth/expression solver reset once after blend-in (`plugin.cpp` lines 1043-1228, 1363-1443).
- **Controller (`vi_katana.luau`):**
  - Carrier `0xED6E6008`, attack controls `0x07CE1E61` / `0xB2F377E8`, `IS_PED_PERFORMING_MELEE_ACTION`; 14 one-shot clips; `DEFAULT_SWING=0.75`, `CANCEL_FRACTION=0.70`, `MOVE_MIN=1.0`; emits `vi_katana:pose` `play`/`stop`/`rate`; prop attach to `SKEL_R_Hand`; hides stock weapon attach point after attach (`vi_katana.luau` lines 28-45, 360-430, 737-830; `README.md`).
  - It is a single full-body attack overlay; there is no weapon-state machine for firearms, no reload/fire/aim detection, no per-weapon animation bank, no upper-body mask.
- **Documented limits:** third-person player only; first-person, wheel preview and NPCs show stock Machete; stock audio; stock hit timing/reach/damage; exclusive hooks with other `eval_pose` hookers (`README.md` Limits §1-8).

### B3.2 Can it layer upper-body/weapon clips over stock locomotion/aim/reload/fire?

**Not as-is.** Reasons:
1. **No mask/layer:** the clip's entry list defines the written set; v3 clips are full-body absolute-world poses with pelvis/spine and leg entries. There is no per-entry "don't write" or upper-body-only mode. Omitting legs would leave legs to the game, but pelvis/spine are still overwritten by the clip (and `prepare` requires a pelvis-flagged entry), so the torso would be posed in the clip's absolute world orientation/offset, not blended over the live aim/loco torso. Grounding/facing calibration and body offset would also fight live movement.
2. **Absolute world rotations + idle basis:** the retargeter reconstructs each mapped bone's world rotation from the clip's model-space absolute frame and the standing-idle basis; it does not compute parent-relative deltas against the live frame for an upper-body layer. For layering, upper-body rotations need to be applied relative to the live pelvis/spine world transform (or as additive deltas), while lower-body/root stay live.
3. **One active clip per slot, no state stack:** only `cur` + `prev`; `play` replaces the whole-body clip. There is no concept of a base layer plus an upper-body override layer, nor state-driven auto-looping tied to fire/reload/aim phases.
4. **Timing/triggering:** current Luau triggers melee via controls/native; firearm fire/reload/aim state detection, one-shot vs loop transitions, and event timing would need new script/plugin logic.
5. **First-person/aim IK/props:** plugin is TP-only today; weapon attachment reads post-pose model space, so props/weapons follow hand bones, but aim offsets, recoil IK, left-hand grip IK, FP camera/arms and weapon-state blends are engine systems that a raw FK overwrite can fight or ignore.

What it **can** do today for firearms:
- Play a **full-body one-shot** `.vian` clip on the player (e.g., a custom reload/finisher/taunt) while standing still, via the existing `play`/`stop`/`rate`/`blend` event API and loop support. The body is fully driven by the clip for its duration; moving during it will slide/lock the body, so this is only suitable for stationary cosmetic moments.
- Play a **looping full-body** custom stance/aim pose, but that would replace stock locomotion and aim behavior entirely.

### B3.3 Plugin changes needed to support firearm animation sets

If pursuing runtime overrides for firearms, the minimum viable extension is:

1. **Partial-body write mask / upper-body mode:**
   - Add a clip flag (e.g., `kClipUpperBody`) or per-entry write mask. In `Retarget::prepare`, for upper-body clips do not include pelvis/legs in `write`; only include bones at/above a chosen anchor (e.g., `SKEL_Spine_Root`/`SKEL_Spine2` and descendants: spine, neck/head, clavicles, arms, hands, fingers).
   - Skip `offset_bones`/body-offset writes, grounding bias, leg chain, `live_basis`/facing snap, and standing-idle grounding for these clips.
2. **Live-parent-relative evaluation:**
   - Evaluate upper-body clip rotations as local rotations relative to the live parent world rotation (read from the live frame channels at `kPassPose` before writing), not absolute model-space world rotations from a standing-idle basis. Either author a new clip variant storing parent-relative/local rotations for upper-body clips, or derive local rotation from the clip's world rotation and the live parent chain.
   - Keep root/pelvis/lower-body channels untouched; do not reset arm helpers that are part of the live animation beyond what the override owns.
3. **Layering/state model:**
   - Per-ped base slot + override layer(s), with priorities; `play` fields for `layer=upper`, `mode=oneshot|loop|hold`, `bone_mask`, `blend_in/out`, and optional additive mode for recoil.
   - State-driven transitions in Luau/plugin: detect weapon, aiming, shooting, reloading, equip/draw, ammo/clip changes, and feed the correct clip; crossfade in/out (short blends ~0.05-0.12 s); one-shot auto-return to live aim/loco when finished; handle interruptions (weapon switch, stagger, vehicle, death, ragdoll).
4. **Weapon/aim coordination:**
   - Verify how hand IK/aim offsets/recoil apply relative to `eval_pose`; decide whether to disable stock arm IK while override is active (e.g., `SET_PED_CONFIG_FLAG`/IK control flags) or let it correct hands; ensure the clip's hand orientation matches the weapon's grip/aim direction.
   - Test left-hand grip IK / two-handed weapons; FK-only clips may not keep the support hand on the foregrip when the engine's IK is disabled.
5. **First-person path:**
   - Confirm whether FP uses the same skeleton/eval_pose path and whether arm/hand writes affect FP weapon rendering; if FP uses separate arms/camera, either skip FP or add a separate FP override path. Current plugin has no FP support.
6. **Performance/safety:**
   - Additional layers multiply per-frame writes across 4 hook passes; keep per-frame dedup/frame mutex, cap slots, avoid writing shared channels. Fire/reload transitions can be high frequency, so verify thread safety and no cloth/expression pops.
7. **Clip authoring:**
   - Need firearm `.vian` clips (upper-body or full-body) converted to the 66-bone RAGE convention; current converter only handles Skyrim HKX -> `.vian`. For clips that layer on live aim/loco, authoring relative to the live skeleton is a new retargeting mode.

---

## B4. Comparison: data-level swap vs runtime pose override vs hybrid

| Criterion | Data-level selector swap / clip replacement | Runtime pose override (`vi-katana.asi` extended) | Hybrid |
|---|---|---|---|
| Effort to get a different existing firearm animation family | **Low** (change a few u32 selectors in `weaponinfo.zmt`; patched copy or rebuilt archive + loader) | **High** (mask, live-parent evaluation, state machine, FP, IK) | Low for family swap; add overlay only if needed |
| Effort for brand-new custom clips | **High** (new clip dictionary + set metadata + weapon selector; GTA VI clip writing emerging/untested) | **Medium-High** (author `.vian` clips + plugin extension for layering) | High for new clips |
| Fire/reload/aim/loco state integration | **Native** (engine handles transitions, timings, cover, crouch, FP offsets, weapon state) | Must reimplement/infer states and timings; fragile | Native for base; overlay only for cosmetic one-shots |
| Third-person | Native | Works (full-body today; upper-body after changes) | Both |
| First-person | Native (same clips + `FirstPerson*` offsets/`WACV_*FPS*`) | Not supported today; FP verification needed | Data handles FP; overlay TP-only unless extended |
| Aim offsets / hand IK / recoil | Native | FK overwrite can fight aim IK/recoil; must test/disable IK | Data for core; overlay may conflict |
| Weapon props/attachment | Native | Prop follows hand post-pose; support-hand IK/grip needs work | Data for core |
| Cloth/expressions | Native | Plugin already resets/cleans helpers; upper-body mask may still affect sleeves | Native + controlled overlay |
| Network/streaming | Offline single-player only; clips streamed from archives | Offline only; local `.vian` files; no streaming | Offline only |
| Risk of breaking game state | Low for value swaps; medium for archive rebuild/signature bypass | Medium-High (pose/IK/cloth interactions; hook exclusivity) | Medium |
| Existing public evidence | Data model verified; selector semantics inferred; no public GTA VI weapon-anim swap report found | VI Katana live-tested for third-person melee attacks; no firearm layering | — |

---

## B5. Public research/tools for GTA VI firearm animations

- **`ragetools/openrage`** (https://github.com/ragetools/openrage): GTA VI clip dictionary read/write (keys, rate, name, tracks; `gta6 anim replace`; glTF animation import), metadata value editing, archive patched copies/rebuilt archives, `or_loader.dll`. Docs state no GTA VI written file has been run in game by the project. `docs/features/GTA_VI_Builds.md` has the detailed "An animation replaced" section.
- **`Two-Play/openRAGE` 0.9.0** (local): GTA VI clip dictionaries read/play (`openrage clips <.#cd>`), metadata/textures read-only; useful for inspecting `clip_combat`/`clip_melee`/`clip_mega_combat`.
- **`vicerpf`** (https://github.com/0x000NULL/vicerpf): archive/metadata/PSIN writer and mod loader; no clip authoring, but can rebuild archives and add metadata entries.
- **Kerosene research** (https://kerosene.gg/research/weapons/): weapon hashes, text table `8756a159d58e61f7`, 2+2+1 carry limits, item catalog, weapon data tables; lists `weapon_metadata.rpf` `_common` tables and says field-by-field weapon tables are still open research.
- **`ragetools/vi-data`** (https://github.com/ragetools/vi-data): `weapons.json` (112 weapons), `animations.json` (62,384 clip dictionaries), `clips/` (479,287 clips) — useful for discovering donor clips/families.
- **Leonidapedia animation player** (https://leonidapedia.wiki/animations/): 38,244 exported clips, 3,843 weapon-handling clips in 806 dictionaries; notes clip sets name sets, not dictionaries, so usage mapping is not recorded in decoded files.
- **VISE `Animation Player`**: `vise-menu` has a 48-entry Animation Player plus custom `PLAY_ENTITY_SCRIPTED_ANIM` dict/clip launcher (`VISE\README.md`; `VISE\docs\releases\v0.5.0.md` line 42; `v0.6.2.md` line 27). `TASK::PLAY_ENTITY_SCRIPTED_ANIM` (`0xB818030E885E113A`) is the GTA VI replacement for `TASK_PLAY_ANIM`; it takes an `Entity` + `ScriptedAnimParams*` and can play arbitrary clips, but it is a scripted task, not a per-weapon animation-set override and can conflict with weapon state (`VISE\docs\re-deep\ped-flags-anims-tasks-1.0.2.1.md` lines 250-300).

---

# Recommended next experiments

## For new weapon (Topic A)

1. **Validate loader path with a harmless same-length edit** to `weapon_metadata.rpf`/`idb_weapon` under VODKA+VISE using `vicerpf` (or `ragetools/openrage` patched copy), before touching weapon identity. Confirm VISE plugins/scripts still load and `vise.log` is clean.
2. **Instrument stock hash behavior** in Luau: `IS_WEAPON_VALID`, `GET_WEAPONTYPE_GROUP`, `HAS_PED_GOT_WEAPON`, `_GIVE_ITEM_TO_PED` with a stock weaponspec, `GET_SELECTED_PED_WEAPON`, save/reload.
3. **Try an unused-stock-weapon overwrite** (no new rows): clone Machete values into e.g. Pool Cue/Spade `weaponinfo.zmt`, change its `idb_weapon` label, test wheel/equip/hits/saves. This is the fastest way to learn which fields the wheel/inventory actually read.
4. **Only then add a new weapon folder** with stock model and new label; test whether `pso.meta` list edit is required (with/without) and whether `IS_WEAPON_VALID`/grant resolves it.
5. **Trace icon/catalog binding** via `catalog_sp.zmt` (item catalog class `weapon`) and UI metadata; try adding a texture to `ttdb_weapons.ttpf`/`ttdb_ui.ttpf` and pointing the catalog/UI key at it.
6. Keep the Machete-carrier hybrid as the shipping fallback; add runtime `_SET_TEXT_LABEL` spoof if desired.

## For firearm animations (Topic B)

1. **Data-level selector experiment first:** copy the four/five animation-class fields from a donor pistol/rifle/shotgun into one target weapon's `weaponinfo.zmt` (same-size u32 edits), patch/rebuild archive with loader, and observe reload/fire/aim/loco in TP and FP. Test one field at a time to map which hash controls what:
   - `0x9BE58CF6` -> `0x6C0657FB` / `0x9589918D`
   - `0xB5DB43FC`
   - `0xEAEF1AFF`
   - `0xBC173FCD`
   - then the unresolved fields (`0xAE885624`, `0x61B035F5`, `0x3E142ED0`, `0x574EAA3E`, `0xF4095EC4`, `0xC3442753`, `0xE081BAC0`, `0x88CEF3A6`, `0xFE21B5F3`) if needed.
2. **Test per-weapon reload dictionary replacement:** clone/replace one weapon-specific reload/weaponblock clip dictionary (e.g. `autorifle@carbine_01@reload@empty`) with a modified donor clip; verify whether other weapons sharing the dictionary are affected and how the weapon model/ammo hand-off behaves.
3. **Only if runtime custom clips are required:** implement upper-body mode in `vi-katana.asi` in small steps:
   - add `upper_body` flag and skip pelvis/legs/offset/grounding;
   - evaluate relative to live spine parent;
   - test a single looping aim pose and one-shot reload on a standing ped, then moving/aiming;
   - then add state detection/layer slots and FP checks.
4. **Check FP behavior early:** verify whether writing arm/hand frame channels affects first-person weapon rendering and whether FP uses separate arm bones/camera; decide TP-only vs FP support.
5. **Use `ragetools/openrage`/`vi-data`/Leonidapedia to inventory donor clips** by family before authoring anything new; do not assume clip-set names map 1:1 to dictionaries without testing.

---

# Risks / unknowns

1. **No public GTA VI new-weapon registration proof.** `CItemInfoManager`/item catalog/wheel/icon registration for a new hash is untested; `pso.meta` list and catalog updates are guesses from data structure.
2. **Added text labels in PSIN tables are unproven in game** (`vicerpf` live-tested edited labels, not newly added labels). All 12 language tables would need labels for full localization.
3. **Signature bypass loaders coexist with VISE unverified.** `vicerpf_mods.dll`/`or_loader.dll` + VISE 0.7.1 + VODKA may conflict or alter load order; back up the runner folder and test one variable at a time. `ragetools/openrage` itself says no GTA VI written file has been run in game by that project.
4. **Model pipeline:** GTA VI weapon drawables/fragments (`.dr`/`.ft`) are not written by `vicerpf`; `ragetools/openrage` claims glTF model writing but untested in game. Reusing a stock model avoids this.
5. **Icon/UI key unresolved**; weapon wheel preview may use separate UI metadata/catalog fields not yet traced.
6. **GTA VI weapon metadata field names are only partially known.** The animation-family selectors are inferred from value grouping and partial name matches (`pistol`, `auto`, `shotgun`, `thrown`, `unarmed`); exact semantics of each selector and the unresolved CWeaponInfo fields need live A/B tests.
7. **First-person weapon animations** were not found as separate clip dictionaries; assumption that FP reuses shared weapon clips with `FirstPerson*` offsets must be verified.
8. **Runtime pose override for firearms** faces aim IK/recoil/two-handed grip/FP/cloth interactions and hook exclusivity; current plugin cannot layer partial-body clips and is TP-only.
9. **No production edits or live tests were performed in this research**, so all game-behavior conclusions about new hashes/fields are inferences from static data and public reports.

---

# Evidence index

## Local project files

- `VI-Katana\README.md` — architecture, Machete carrier, limits (no new identity, TP-only, stock audio/hit timing, hook exclusivity, platform.ttpf patch).
- `VI-Katana\src\plugin.cpp` — hooks, slots, blend constants, frame writes, arm helper reset, play/stop/rate/loop.
- `VI-Katana\src\pose_core.hpp` — `.vian` v3 format, Retarget prepare/evaluate, write set/ancestors, grounding/body offset/arm hinge.
- `VI-Katana\scripts\vi_katana.luau` — carrier `0xED6E6008`, attack triggers, clip bank, timing, prop attach.
- `VI-Katana\converter\README.md` — `.vian` 66-bone layout and conversion details.
- `VISE\docs\vfs-modding-guide.md`, `VISE\plugins\vise-vfs\README.md` — loose mounts/stream overrides; no row insertion.
- `VISE\docs\luau-cookbook.md` §"Creating an Object"/"Giving a Ped an Item" and §6 "Game Text Labels".
- `VISE\docs\natives-verified-1.0.2.1.md` — `GIVE_WEAPON_TO_PED`/`_GIVE_WEAPON_TO_PED_WITH_OPTIONS` ABI.
- `VISE\docs\re-deep\explosions-radio-weapons-1.0.2.1.md` — weapon registries, groups, FireType/DamageType/AttachPoint enums, weapon natives.
- `VISE\docs\re-deep\inventory-weapons-combat-1.0.2.1.md` — carry limits/classes, weapon equip/query natives.
- `VISE\docs\re-deep\ped-flags-anims-tasks-1.0.2.1.md` — `PLAY_ENTITY_SCRIPTED_ANIM`/`ScriptedAnimParams`, anim dict/clip JOAAT32 ABI.
- `VISE\docs\re-deep\skeleton-pose-1.0.2.1.md` — pose pass, frame channels, cloth job, weapon attachment reads post-pose model space.
- `vicerpf\README.md`, `vicerpf\docs\REFERENCE.md`, `vicerpf\docs\FORMAT.md`, `vicerpf\src\catalog.rs` — RPF9 writing, PSIN/PSO, text tables, weapon catalog, mod loader, live test results.
- `_work\research\animation_integration.md` — prior internal VI Emotes/pose analysis (background).

## Scratch data produced in this pass (`_work\weapon_research\`)

- `weapon_metadata_xml\weapon_metadata.rpf\entries\*.xml` — all 141 weapon metadata entries converted to XML.
- `weapon_main_rows.json` — extracted 112 `CWeaponInfo` animation-class field table.
- `american_entries_xml\entries\000089_8756a159d58e61f7.#ldbmt.xml` — `idb_weapon` text table with `hash_ED6E6008 -> Machete`.
- `ls_models_weapons.json` — `models/weapons.rpf` entries including `w_me_machete_01*.dr`.
- `ls_clip_combat.json`, `ls_clip_melee.json`, `ls_mega_combat.json` — weapon/melee clip names.
- `anim_meta\runtime_clip_sets.#mt.xml`, `anim_meta\motion_sets.#mt.xml` — converted clip-set/motion-set tables.
- `common_ai\weaponactionindices.meta`, `common_ai\aimupperbodydata.meta`, `common_ai\anim.meta` — animation action index/blend/clip archive metadata.
- `ls_weapon_metadata.json`, `ls_data_rpf.json`, `ls_common_rpf.json` — OpenRAGE listings.
- Scripts: `scan_exe_names.py`, `joaat_fields.py`, `joaat_fields_cs.py`, `extract_main_rows.py`, `match_anim_fields.py`, `group_anim_fields.py`, `map_weapon_fields.py`, etc.

## OpenRAGE commands used (read-only)

```powershell
openrage.exe --game <GAME> ls packs.rpf/packs/base/data/weapons/weapon_metadata.rpf
openrage.exe --game <GAME> extract packs.rpf/packs/base/data/weapons/weapon_metadata.rpf -o _work\weapon_research\weapon_metadata_xml --as xml
openrage.exe --game <GAME> ls data.rpf/models/weapons.rpf --json
openrage.exe --game <GAME> extract data.rpf/data/lang/american_final.rpf/entries -o _work\weapon_research\american_entries_xml --as xml
openrage.exe --game <GAME> ls -r anim.rpf/anim/ingame/gameplay/clip_combat.rpf --json
openrage.exe --game <GAME> ls -r anim.rpf/anim/megadictionaries/gameplay/combat/clip_mega_combat.rpf --json
openrage.exe --game <GAME> extract anim.rpf/anim/clip_sets/runtime_clip_sets.#mt anim.rpf/anim/motion_sets/motion_sets.#mt -o _work\weapon_research\anim_meta --as xml
openrage.exe ttpf C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\weapons\ttdb_weapons.ttpf --count 5
openrage.exe ttpf C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\data\ttdb\ui\ttdb_ui.ttpf --count 5
```

## Public URLs

- OpenRAGE (Two-Play, local tool lineage): https://github.com/Two-Play/openRAGE
- OpenRAGE (ragetools fork, GTA VI writes/mod loader): https://github.com/ragetools/openrage
  - https://github.com/ragetools/openrage/blob/main/docs/features/GTA_VI_Builds.md
  - https://github.com/ragetools/openrage/blob/main/docs/guides/GTA_VI_Modding.md
  - https://github.com/ragetools/openrage/blob/main/src/state/gta6/modding/typed_forms/weapons.rs
  - https://github.com/ragetools/openrage/blob/main/crates/io/or-io/src/meta/typed/weapon_info.rs
- vicerpf: https://github.com/0x000NULL/vicerpf
  - https://github.com/0x000NULL/vicerpf/blob/main/docs/REFERENCE.md
  - https://github.com/0x000NULL/vicerpf/blob/main/docs/FORMAT.md
  - mod loader: https://github.com/0x000NULL/vicerpf-modloader
- Kerosene weapon research:
  - https://kerosene.gg/research/weapons/weapon-list-and-hashes/
  - https://kerosene.gg/research/weapons/known-limits/
  - https://kerosene.gg/research/weapons/weapon-data-and-builds/
- `ragetools/vi-data`: https://github.com/ragetools/vi-data
- Leonidapedia animation player: https://leonidapedia.wiki/animations/
- GTA VI animation dictionary list: https://six.mics.dev/animations
