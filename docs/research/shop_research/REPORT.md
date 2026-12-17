# GTA VI 1.0.2.1 — Gun Shop Inventory & Katana Purchasing Research (VISE 0.7.1 + VODKA)

Research-only report for the standalone VI Katana project.
Target: **GTA VI Xbox Series 1.0.2.1** (`game_scarlett_master.exe`), runner **VODKA / VISE 0.7.1**.
Game install inspected read-only: `C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK`.
No production file (`VI-Katana\`, `VI-Emotes\`, `VISE\`, `C:\Vidya\vodka`), game file, install, package or launch was touched. Scratch only: `_work\shop_research\`.
Tools: OpenRAGE 0.9.0 CLI (`_work\tools\openrage\openrage-v0.9.0-windows-x86_64\openrage.exe`, read-only for GTA VI), Python 3.13 (XML parsing, JOAAT, capstone/pefile for read-only disassembly of `game_scarlett_master.exe`), local VISE/VODKA sources, `vicerpf` sources/docs, and public web sources.
Companion weapon-definition research (read only): `_work\weapon_research\REPORT.md`.

---

## Executive verdicts

| Question | Verdict | Short reason |
|---|---|---|
| **How does GTA VI define gun shop stock?** | **Packed item-database catalogs** in `pack/story000/story000.rpf/data/itemdatabase/` | `catalog_shop_sp` holds 27 shop menu trees (categories + item hashes + per-shop item→category maps); `catalog_price_sp` holds prices (CURRENCY_CASH); `catalog_sp` holds item attributes; `catalog_unlocks_sp` / `catalog_awards_sp` / `catalog_rank_definitions_sp` hold unlock/award/rank data. Shop categories are label keys of `idb_shop_menu`; items are weaponspec/item hashes keyed into `idb_weapon` / `idb_ammo` etc. |
| **Is the Machete (0xED6E6008) sold in any shop in vanilla 1.0.2.1?** | **No.** | 0 occurrences of `0xED6E6008` in `catalog_shop_sp`. It already exists in `catalog_sp`, `catalog_price_sp` (**$50**), `catalog_unlocks_sp`, `catalog_awards_sp`, and `idb_weapon` ("Machete", 0xED6E6008). It is defined, priced, named and award-grantable — just not stocked in any shop menu tree. |
| **Can VISE Luau at runtime alter Ammu-Nation stock?** | **No.** | All `ITEMDATABASE::` shop natives are read-only queries; `MISC::_ON_SHOP_MENU_TOGGLED` only toggles a script flag; `MISC::_SET_ALL_SELL_SHOP_HASHES` writes no stock; `_TELEMETRY_SHOP_*` are telemetry. `_INVENTORY_SELL_ITEM` / `_SPEND_ITEM` / `_COMMIT_BUY_AWARD` validate script-VM GC objects and are not callable with raw args from a native caller. VISE 0.7.1 has no shop hook/API. |
| **True in-game Ammu-Nation listing (data patch)** | **Technically feasible as an archive-modding PoC, not possible with stock VISE+VODKA alone.** | Minimal edit: add `0xED6E6008` as a leaf under an Ammu-Nation melee category in `catalog_shop_sp` (+ 1 pair in the per-shop item→category map); price/catalog/label/card already exist. Even smaller PoC: replace a 2-reference stock melee leaf (Aluminum Bat `0xA856495A` or Baseball Bat `0x29E48687`) with `0xED6E6008` (same-size value swaps). Delivery needs rebuilt `story000.rpf` via third-party signature-off loader (`vicerpf_mods.dll` / `or_loader.dll`) or an untested VFS loose-file override. No public example edits itemdatabase catalogs. |
| **Scripted store / turn-in via VISE Luau (works today)** | **High feasibility; recommended practical route now.** | Prompt + game ListMenu / VISE UI, read wallet with `VISE::_ADD_CASH(WALLET, 0)`, debit with `VISE::_ADD_CASH(WALLET, -price)`, grant with `VISE::_GIVE_ITEM_TO_PED(ped, 0xED6E6008, 1)`. All three are logged `ready` on this VODKA install (`C:\Vidya\vodka\vise.log`). It is a custom storefront on top of the stock Machete carrier, not the real Ammu-Nation UI. |
| **Current Machete-carrier katana vs true new weapon hash** | **Carrier = tiny shop gap; new hash = full catalog chain.** | Carrier: stock identity, wheel slot, icon, name "Machete", $50 price, save persistence all exist; overlay supplies custom mesh/animations (optional runtime `VISE::_SET_TEXT_LABEL` for "Katana"). New weaponspec hash: needs `catalog_sp` entry, `catalog_price_sp` entries, `catalog_shop_sp` leaf + maps, unlocks/awards, `idb_weapon` label, card/icon (`GRID_SML_L_WPN_*`), weapon metadata (other report), rebuilt archives + loader. No turnkey public workflow. |
| **Feasibility ranking** | 1) Scripted custom store on Machete carrier → 2) Stock-slot swap data patch (+loader) → 3) Add-leaf data patch → 4) True new weapon hash in shops. | Runtime native shop injection and "real shop UI with custom rows" are not available. |

---

## 1. How GTA VI defines gun shop stock (local evidence)

All paths are virtual paths in OpenRAGE (archive-relative inside `C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK`). Reproduce extraction from the workspace root with `openrage.exe --game <GAME> extract --as xml <PATH> -o _work\shop_research\...`.

### 1.1 Where the item database lives and what mounts it

Extracted change sets (scratch: `_work\shop_research\changesets\`):

- `pack/story000/story000.rpf/changesets/ccs_story000_itemdatabase.meta`:
  - `$(target)/data/itemdatabase/catalog_rank_definitions_sp` — `ITEMDATABASECATALOG_SP_RANK_FILE`
  - `$(target)/data/itemdatabase/catalog_unlocks_sp` — `ITEMDATABASECATALOG_SP_UNLOCKS_FILE`
- `pack/story000/story000.rpf/changesets/ccs_story000_itemdatabase_manual.meta`:
  - `$(target)/data/itemdatabase/catalog_awards_sp` — `ITEMDATABASECATALOG_SP_AWARD_FILE`
  - `$(target)/data/itemdatabase/catalog_shop_sp` — `ITEMDATABASECATALOG_SP_SHOP_FILE`
  - `$(target)/data/itemdatabase/catalog_price_sp` — `ITEMDATABASECATALOG_SP_PRICE_FILE`
  - `$(target)/data/itemdatabase/catalog_sp` — `ITEMDATABASECATALOG_SP_FILE`

Archive layout (`openrage ls`):

```text
pack/story000/story000.rpf/data/itemdatabase/
  catalog_shop_sp.rpf   (602 KB)  -> catalog_shop_sp.#mt   (1.0 MB PSIN, 7.1 MB XML)
  catalog_price_sp.rpf  (5.6 MB)  -> catalog_price_sp.#mt  (12.7 MB PSIN, 42.7 MB XML)
  catalog_sp.rpf        (5.6 MB)  -> catalog_sp.#mt        (10.8 MB PSIN, 41.5 MB XML)
  catalog_awards_sp.rpf (1.5 MB)  -> catalog_awards_sp.#mt (3.6 MB PSIN, 21.5 MB XML)
  catalog_unlocks_sp.#mt          (1.2 MB PSIN, 0.83 MB XML)
  catalog_rank_definitions_sp.#mt (0.88 KB PSIN, 940 B XML)
```

Only `pack/story000` has `data/itemdatabase`; `core_restofworld`, `shared_minigame000`, `story000_restofworld` do not. `data.rpf` / `data.xbox.rpf` hold the `data/lang/*` text tables and `dynamic_art/shop_swatches.#mt`, not the catalogs.

Scratch XML: `_work/shop_research/itemdb_xml/` (`catalog_shop_sp.#mt.xml`, `catalog_price_sp.#mt.xml`, `catalog_sp.#mt.xml`, `catalog_awards_sp.#mt.xml`, `itemdatabase/catalog_unlocks_sp.#mt.xml`, `itemdatabase/catalog_rank_definitions_sp.#mt.xml`).

PSIN field names are hashes in OpenRAGE output (`hash_XXXXXXXX`). Only a few were resolved by JOAAT guesses; those are marked as "matches joaat(...)" below.

### 1.2 `catalog_shop_sp.#mt` — shop menu trees, stock lists, joins

Root `hash_CBAF3E8B`; children:

| Field | Content | Meaning |
|---|---|---|
| `hash_68C27E33` = `1372` | scalar | Same value at root of `catalog_price_sp`; **not** a leaf count (14,448 leaves total). Treat as unknown schema/version/index value; verify before editing. |
| `hash_21102E94` | **27** shop menu trees | Each item: `hash_38E4FA9C` = **shop hash**; `hash_60744126` = category node list; `hash_4DF9D633` = direct item leaves (empty at root). |
| `hash_E85AA04F` | 24 populated of 27 shop entries | shop hash → `hash_A8A86A60` list of `{hash_D3B360C4 = item hash, hash_C4FE8AF4 = category node key}` (8,236 pairs). No pairs for the three food/drink shops `0x154B9850`, `0x2F2D35E0`, `0x3A7DC748`. Looks like the per-shop item→category index (needed by item-detail/category lookups). |
| `hash_1C51E604` | 453 entries | key `hash_E9806307` → `hash_3165B05D` = shop hash + `hash_A8A86A60` / `hash_F7CA4011` per-shop item→category override lists (9,970 pairs; 394 entries have pairs). Matches shape of `_ITEMDATABASE_GET_ITEM_SHOP_OVERRIDES_COUNT/INFO`. |

**Category node** (an `Item` inside `hash_60744126`, `type="hash_89140876"`):

| Field | Example | Meaning |
|---|---|---|
| `hash_E9806307` | `0x44A9EE34` | UI label key → `idb_shop_menu` (label "Melee Weapons"). Contains child `hash_60744126` nodes and/or `hash_4DF9D633` item leaves. |
| `hash_A302AB2E` | `0x89BA4F9A` / `0xBAEE5C24` / `0x5AB69BD4` / `0x70734FA0` | Menu/column format selector constant (shared across categories; not a label, not unique per category). |

**Item leaf** (an `Item` inside `hash_4DF9D633`; 14,448 leaves across all 27 shops):

| Field | Example (Hunting Knife / Aluminum Bat) | Meaning |
|---|---|---|
| `hash_E9806307` | `0x6B992EEE` / `0xA856495A` | **Item hash** — for weapons this is the `weaponspec_*` hash (same key as `idb_weapon` label and price list). |
| `hash_F0DCC7BD` | `0xD3B360C4` | Item kind: `joaat("item")` (every leaf has this value). |
| `hash_67D26872` | `""` | Label override (empty for all stock leaves). |
| `hash_FDBA6032` | `0x782D43DB` for weapons | Linked "Modify" shop hash (`0x782D43DB` = weapon Attachments menu) or `0` for ammo/non-moddable items. |
| `hash_FB0901FF` | `0x00000000` | `0` on all 14,448 leaves. |
| `hash_CD965BAB` | `0xF7B7206A` firearms, `0x7F727EC5` knives, `0` bats/machete-less items | Per-item-type tag (grouping/filter; many distinct values). |

**The 27 shops** (identified by resolving node/leaf keys through the 985 extracted text tables; scratch: `shops_resolved.txt`, `gunshops_leaves.txt`, `node_info.txt`):

| # | Shop hash | Identified as (from labels) | Leaves | Notes |
|---:|---|---|---:|---|
| 0 | `0x1546FB62` | Barber / hairstyles ("Hairstyle"…) | 211 | |
| 1 | `0x154B9850` | Restaurants / meals | 247 | |
| **2** | **`0x15812A9B`** | **Ammu-Nation (full variant)** | **155** | Root label `0x11A918CA` "Ammu-Nation"; categories Bundles, Pistols, Revolvers, Submachine Guns, Longarms (SMGs, Shotguns, Assault Rifles, Small Game Rifles, Tactical Rifles, Sniper Rifles, Machine Guns, Launchers), Ammo & Equipment (Firearm Ammo, Launcher Ammo, **Melee Weapons**, Explosives, Equipment), plus branch `0xAEE9CE67` (SMGs + Fishing Lures). **No Machete, no bats.** |
| 3 | `0x18A93C8A` | Wardrobe / clothing | 29 | |
| 4 | `0x2F2D35E0` | Vending (vape/water) | 2 | |
| 5 | `0x39C5D33F` | Clothing store | 2104 | |
| 6 | `0x3A7DC748` | Café / convenience (drinks/snacks) | 66 | |
| 7 | `0x3C360116` | Tattoo parlor | 412 | Head & Neck / Torso / Back |
| 8 | `0x497F3BBE` | Vehicle Mod Shop (cars) | 204 | |
| 9 | `0x50D3744E` | Barber | 242 | |
| 10 | `0x5552F91C` | Tattoo parlor | 410 | |
| 11 | `0x584369CB` | Wardrobe | 2321 | |
| 12 | `0x676BDEEC` | Vehicle Mod Shop (bikes) | 174 | |
| **13** | **`0x782D43DB`** | **Weapon "Modify" / Attachments** | **2286** | Categories "Modify", "Attachments", Barrels, Bolts, Foregrips, Handguards, Handles, Iron Sights, Lights, Magazines, Muzzles & Suppressors, … (weapon mod item hashes). |
| 14 | `0x78A16518` | Wardrobe | 31 | |
| 15 | `0x817A7937` | Nail salon | 91 | |
| 16 | `0x926C187C` | Convenience Store | 65 | |
| **17** | **`0x95AB1786`** | **Small weapon menu (unlabelled nodes `0xBA13AB02`…)** | **22** | 5 guns (Scorpio Nipper .38, Wortham WCR1, W-10, W-22, Laird 350), ammo (pistol/revolver/SMG/shotgun/tactical/sniper/launcher), Hunting Knife, Frag/Flash grenades. Leaf fields have `FDBA6032=0`. Likely a restricted/secondary gun vendor or mission shop; exact owner script not resolved. |
| 18 | `0x9D28EA9C` | Clothing store | 2259 | |
| 19 | `0xB1A2942D` | Vehicle repair/sell/cargo (chop-shop style labels: Repair, Register, Sell, Sell Vehicle & Cargo, Stored Vehicles) | 5 | |
| 20 | `0xC30AD964` | Unidentified shop | 480 | no label hits |
| 21 | `0xD1F7F979` | Wardrobe / clothing | 2480 | |
| 22 | `0xDBA0DF4B` | Electronics Shop | 34 | Earbuds, Phone Cases |
| 23 | `0xE4E0F6F0` | Electronics Shop | 34 | |
| **24** | **`0xE7D23526`** | **Ammu-Nation (standard variant)** | **69** | Flat categories under "Ammu-Nation": Pistols (incl. Coil Shocker), Revolvers, Submachine Guns, Shotguns, Assault Rifles, Small Game Rifles, Tactical Rifles, Sniper Rifles, Machine Guns, Launchers, Explosives, **Melee** (Hunting Knife, Bushcraft Knife, EDC Knife, Diving Knife, Switchblade, Combat Knife, Survival Knife, Brass Knuckles, Baton, **Baseball Bat**, **Aluminum Bat**). **No Machete.** |
| 25 | `0xE993EC0D` | Barber (facial hair) | 8 | |
| 26 | `0xF5244559` | Makeup / hairstyle | 7 | |

Ammu-Nation-relevant existing leaves (all in `gunshops_leaves.txt`):
- shop `0x15812A9B` Melee Weapons node `0x44A9EE34` (under `0x11A918CA` "Ammu-Nation" > `0x4FF88CB6` "Ammo & Equipment"): Hunting Knife `0x6B992EEE`, Bushcraft Knife `0x8D6185FC`, EDC Knife `0xBB98E9A9`, Diving Knife `0xEC26DA4A`, Switchblade `0x3DEF9F33`, Combat Knife `0x4969611C`, Survival Knife `0xA17B7528`, Brass Knuckles `0xE9578D10`, Baton `0x304358ED`.
- shop `0xE7D23526` Melee node `0x127D5DA2`: the same 9 + Baseball Bat `0x29E48687`, Aluminum Bat `0xA856495A`.

**Per-shop item→category examples** (`hash_E85AA04F`): shop `0x15812A9B`: `0x6B992EEE → 0x44A9EE34`, `0x4969611C → 0x44A9EE34`, `0x0D05319F → 0x2F9051DA` (Firearm Ammo); shop `0xE7D23526`: `0x29E48687 → 0x127D5DA2`, `0x6B992EEE → 0x127D5DA2`. Machete is absent from both maps too.

**Machete in `catalog_shop_sp`**: exact string `ED6E6008` count = **0** (tree, E85 map, 1C51 map all empty for it). Note: `0xED6B51E8` occurs 4 times in `catalog_shop_sp` but inside **Clothing/Wardrobe** trees and price catalog; it is a different (clothing) item hash, **not** Machete — do not use it as a join key for the weapon.

### 1.3 `catalog_price_sp.#mt` — prices

Root `hash_42162344`. Top-level maps (all keyed by item hash unless noted):

| Field | Entries | Meaning |
|---|---:|---|
| `hash_11F28028` | 25,064 | **Cost/price entries.** Item → list of cost records: `{context hash 0xC96FEC6B, count 1, cost type 0x537EE473 (= joaat("cost_type_PRICE")), currency 0x7C407083 (= CURRENCY_CASH), amount}`. |
| `hash_77378909` | 26,696 | Per-item price/acquisition term list (`{term hash, modifier hash, default-object {hash, count, bool}}`); Machete has 2 terms (one with flag false). Exact semantics of each term hash not decoded. |
| `hash_83866ADB` | 22,962 | item → price template id (`hash_D3AE52CD` → e.g. `0x10058D87`). |
| `hash_855DECC8` | 15 | Price templates: e.g. `0x10058D87` = `{0x332AABF0, [0xC96FEC6B], [{currency CURRENCY_CASH, 0.9}], 0xD6A24F9E}`. |
| `hash_6778ED8B` / `hash_074B0BF3` / `hash_3A4CA292` / `hash_E9FD34CE` / `hash_E1070AC4` / `hash_93A312C3` | 6,022 / 66 / 28 / 369 / 184 / 4 | Other price/modifier/info maps (not decoded in detail). |

Amounts from `hash_11F28028` (scratch: `price_amounts.py`, `price_keys.py`):

| Item | Hash | Price (CURRENCY_CASH) |
|---|---|---:|
| Duke 1922 | `0x63701876` | 1,050 |
| Klose K17 | `0x5875B5DC` | 975 |
| Duke 556 | `0x298D4E30` | 1,450 |
| Hunting Knife | `0x6B992EEE` | 125 |
| Combat Knife | `0x4969611C` | 285 |
| **Machete** | **`0xED6E6008`** | **50** |
| Baseball Bat | `0x29E48687` | 50 |
| Aluminum Bat | `0xA856495A` | 25 |
| Coil Shocker | `0xF591E1D5` | 25 |
| Pistol Ammo | `0x743D4F54` | 24 (for stack 50) |

So **Machete already has a valid $50 cost entry** (`hash_11F28028`) and a `hash_77378909` entry. A shop-listing patch does not need to invent a price.

### 1.4 `catalog_sp.#mt` — item catalog / attributes

Root `hash_756E62E7`; children include map `hash_50B297C8` (22,412 key→value entries), list `hash_2DE9C089` (1,499 items with `hash_4AAAE7EF`, `hash_E1B6DAA6`, `hash_8EA5D8A6`), and several subtype maps (`hash_5B78DB8F` 170, `hash_5B4E9B84` 241, `hash_43B7248B` 379, `hash_30EF6F16` 432, `hash_41DF471B` 331, `hash_AABE09DF` 230, `hash_36C1D278` 194).

Key `0xED6E6008` exists in `hash_50B297C8`: item with attribute list `hash_C9B8217D` (3 attribute entries) and `hash_A26A72DD` (3 records with 64-bit ids `0xCD4655C2E8BA3A2E`, `0x35033DB14F5A016E`, `0x49245ADA48BA4ED1`). `0xED6B51E8` is a separate item key also in `catalog_sp` and price catalog (3 attributes); its exact role (likely the inventory/weapon-item counterpart of the Machete weaponspec) is not needed for the shop patch because shops list `0xED6E6008` directly.

### 1.5 Unlocks, ranks, awards

- `catalog_unlocks_sp.#mt` (root `hash_F06F9EE3`): nested `hash_D7010B19` with scalar `hash_68C27E33 = 10622` and one flat list of **28,028** `<Item value="0x…">` hashes; includes both `0xED6E6008` and `0xED6B51E8` (line 26041-26042 of the XML). Exact semantics of the scalar vs. list is not decoded; presence of Machete means it is not excluded from this list.
- `catalog_rank_definitions_sp.#mt`: 940-byte XML, 3 rank entries (rank 1/2/3, thresholds 0/1000/2000). No Machete-specific gating there.
- `catalog_awards_sp.#mt` (root `hash_9D64044E` → `hash_94F14FC3`, count 1281): map `hash_43B7248B` (2,388 items). Entry key `0x5A4A4BB1` has `hash_F64F10F4.hash_C53812FF` = `[{hash_E9806307: 0xED6E6008, hash_AD8A7AB5: 0x6471B0CE, hash_BF743BF6: 1}]` — i.e. an award granting 1× Machete. `0x5A4A4BB1` has **0 references in `catalog_shop_sp`**, so the Machete award is not attached to any shop menu. (In this engine "buy award" natives `_ITEMDATABASE_*_BUY_AWARD_*` / `_INVENTORY_COMMIT_BUY_AWARD` exist, so awards and shop offers are related, but this one is not stocked.)

### 1.6 Text tables, labels, icons

Extracted all 985 `#ldbmt` text tables from `data.rpf/data/lang/american_final.rpf/entries` as XML (`_work/shop_research/lang_xml/entries/`, names are archive hashes). Identified by content:

| Archive entry | Table | Size | Evidence |
|---|---|---:|---|
| `000089_8756a159d58e61f7.#ldbmt` | **`idb_weapon`** | 362 labels | `hash_ED6E6008 → "Machete"`, `hash_29E48687 → "Baseball Bat"`, `hash_6B992EEE → "Hunting Knife"`, `hash_4969611C → "Combat Knife"`, `hash_63701876 → "Duke 1922"`. Keys = weaponspec hashes. |
| `001092_5d9e90b6d1695111.#ldbmt` | **`idb_shop_menu`** | 1,396 labels | `hash_11A918CA → "Ammu-Nation"`, `hash_44A9EE34 → "Melee Weapons"`, `hash_127D5DA2 → "Melee"`, `hash_F9E83DE3 → "Pistols"`, `hash_6B2BA932 → "Shotguns"`, `hash_743D4F54 → "Pistol Ammo"` etc. Keys match `catalog_shop_sp` category node keys. |
| `000637_0920cb410a988627.#ldbmt` | `idb_ammo` | 24 | `hash_743D4F54 → "Pistol Ammo"`, `hash_90083D3B → "Shotgun Ammo"`, … |
| `000115_c11ebd63d0a3bdd6.#ldbmt` | `idb_weapon_mod` (variants/attachments) | 562 | `hash_2956E165 → "A unique variant exclusive to Chuck's Tackle & Shot."`, attachment names. |

Public community dataset (LeonidaPedia, data extracted from the same 1.0.2.1 files) corroborates the naming layer for weapons: catalog id `weaponspec_*`, card texture name `GRID_SML_L_WPN_<WEAPONSPEC_UPPER>` (e.g. `GRID_SML_L_WPN_SMG_MACHINE_DEFAULT` for `weaponspec_smg_machine_default`) and name label `WEAPONSPEC_*`; their shop path/price comes from `build/gamedata/shop_items.jsonl` + `build/world/catalog_other.jsonl` (URLs at bottom). The exact texture-store key for the Machete card/wheel icon was **not** verified locally (other subagent also lists icon linkage unresolved); for the Machete carrier it is a stock weapon so its stock label/card already exist.

### 1.7 Runtime natives: queries vs. transactions vs. stock control

Native names/hashes/RVAs from `VISE\profiles\natives.1.0.2.1.json`; signatures from `VISE\docs\re-shards\sweep-veh-obj-systems-1.0.2.1.md` (lines 1117-1270), `inventory-weapons-combat-1.0.2.1.md`, `ragetools-prs`; stub/impl disassembly in `_work\shop_research\native_disasm.txt` (read-only capstone on `game_scarlett_master.exe`).

| Native | Hash | Stub RVA | Stub→impl evidence | Role / writable? |
|---|---|---|---|---|
| `ITEMDATABASE::_ITEMDATABASE_GET_ITEM_SHOP_COST` | `0xD69755B93B2427DE` | `0x03E8DA70` | unpacks 6 args (u32 item, u32 shop, u64 out, i32, i32, u32), `call 0x141906B90`, writes bool | **Read-only** query of shop cost. |
| `ITEMDATABASE::_ITEMDATABASE_GET_ITEM_SHOP_MODIFIER_INFO` | `0xF84A314BE7F31CCE` | `0x03E8DAE0` | 3 args → `0x143E9BC80` | Read-only. |
| `ITEMDATABASE::_ITEMDATABASE_GET_ITEM_SHOP_OVERRIDES_COUNT` | `0x007D089A5F4A8CBA` | `0x03E8DBA0` | `(u32 item, i32 shop) -> u32`, `call 0x143E9B950` | Read-only count (matches `catalog_shop_sp.hash_1C51E604` override lists). |
| `ITEMDATABASE::_ITEMDATABASE_GET_ITEM_SHOP_OVERRIDE_INFO` | `0xF1F90ECDD790EABF` | `0x03E8DB40` | `(u32, i32, u64 out, i32)` → `0x143E9B9E0` | Read-only. |
| `ITEMDATABASE::_ITEMDATABASE_GET_ITEM_SOURCE_LIST` / `_GET_ITEM_SOURCE_RULES` | `0x8BFBFDE2CEE11699` / `0xA5E78ACDE0708B78` | `0x03E8DC00` / `0x03E8DC60` | query | Read-only. |
| `ITEMDATABASE::_ITEMDATABASE_CREATE_ITEM_COLLECTION` / `_GET_ITEM_SET_ENTRIES` / `_IS_ITEM_BLOCKED` | `0x65186BF78E105866` / `0x5A40EA054C33F259` / `0x5244C93E0454924A` | `0x03E8C990` / `0x03E8DA00` / `0x03E8DFD0` | query | Read-only. |
| `ITEMDATABASE::ITEMDATABASE_FILLOUT_ACQUIRE_COST`, `_ITEMDATABASE_GET_ACQUIRE_COSTS_COUNT`, `_ITEMDATABASE_GET_ACQUIRE_COST_BY_INDEX` | `0x0307BB72CAD44418`, `0x6D2FBEBBFE02252C`, `0x985DA88A988D57C3` | `0x03E8CB50`, `0x03E8D040`, `0x03E8CFD0` | query | Read-only. |
| `ITEMDATABASE::_ITEMDATABASE_FILLOUT_BUY_AWARD_ACQUIRE_COSTS` / `_PRICE_MODIFIERS` / `_UI_DATA`, `_GET_AWARD_ITEMS`, `_IS_AWARD_VALID` | `0x8985F65D4AD1DF09`, `0x3ACEE1955E2D7A53`, `0x319E2840072F6107`, `0x47B8464CA68E127D`, `0xB3F7481910DAB0E5` | `0x03E8CCD0` … | query | Read-only. |
| `INVENTORY::_INVENTORY_SELL_ITEM` | `0xBA84388F35C64927` | `0x03E8B110` | stub validates arg pointer against GC range map `[rip+0x6d43040]`, then impl `0x143EA64A0` | **Cannot take raw args from native caller** (script-VM GC object check; VISE doc line 177). |
| `INVENTORY::_INVENTORY_SPEND_ITEM` | `0xC18C6FA3D796192A` | `0x03E8B4D0` | same GC range validation; impl `0x143EA5800` | Same restriction. |
| `INVENTORY::_INVENTORY_COMMIT_BUY_AWARD` | `0x805257DB900F3DE4` | `0x03E89760` | GC-validated per VISE doc | Same restriction. |
| `INVENTORY::_INVENTORY_CHECK_HAS_AWARD` | `0x97EF00AE2929FDB1` | `0x03E89700` | `(i32, u32)->b` → `0x143EAE0B0` | Plain-arg query. |
| `INVENTORY::_INVENTORY_GET_INVENTORY_ID_FROM_PED`, `_GET_CHARACTER_INVENTORY_ID`, `_INVENTORY_GET_ITEM_QUANTITY_IN_PATHSET`, `_INVENTORY_FIND_GUID_FROM_ITEMID`, `_INVENTORY_EQUIP_ITEM_WITH_GUID`, `_REMOVE_INVENTORY_ITEM_BY_GUID`, `_ADD_INVENTORY_ITEM_TO_PED` | see `inventory-weapons-combat-1.0.2.1.md` §2.7 | | plain args; safe queries/mutations | Currency/paths queries are plain-arg (CURRENCY_CASH `0x7C407083`; wallet `0x96F2DE61`, bank `0x545AA73A`, stash `0xA1768710`). |
| `MISC::_ON_SHOP_MENU_TOGGLED` | `0x1AA4540B8F029320` | `0x03E8E790` | `cl = arg != 0`; `call 0x143E9A4C0` → `jmp 0x143E9A4D0` (`xor ecx,3; jmp 0x1426383A0`) | Toggles a script/UI state only; **does not open the stock shop UI or add rows**. No VISE wrapper. |
| `MISC::_SET_ALL_SELL_SHOP_HASHES` | `0x68679A54F36E038F` | `0x04462030` | 3 u32 args; impl `0x140CACA90` tests a global singleton, calls helper `0x1458E78C0`, then `0x144509F0` (arg hash `0xDB437AC6`) or `0x143888B0` | **Does not write shop/item records**; not a script stock setter. No VISE wrapper. |
| `MISC::_TELEMETRY_SHOP_ENTRY` / `_EXIT` / `_ITEM_EQUIPPED` / `_TV_TOGGLED` / `_WARDROBE_CHANGE` | `0x4A08B8D89855593D` etc. | `0x044CAFC0` … | telemetry | No gameplay/stock effect. |
| `UNLOCK::UNLOCK_IS_UNLOCKED` / `UNLOCK_IS_VISIBLE` / `UNLOCK_IS_UNLOCK_FLAG_SET` | `0x49FBF18A3B499F38` / `0x8A50F6947A775EB4` / `0xF79734D90E203BC7` | `0x044CB870` / `0x044CB930` | query | Read-only. |
| `HUD_SHOP_MENU` catalog/purchase path (RE note) | class/const `0x4CE02008`; natives `0x04A84980`, `0x03E8B110` (`_INVENTORY_SELL_ITEM`), `0x03E8B970` (`_INVENTORY_VALIDATE_ITEM_LIST`); CText RTTI `0x559D2541`, `0xD03E9E7E` | | `inventory-weapons-combat-1.0.2.1.md` §5.4 (RE Note) | Shop UI/purchase path touches the same GC-guarded inventory natives; VISE has no hook or bridge for it. |

**Conclusion:** there is **no native or VISE API that adds/removes/re-prices shop stock at runtime**. The shop menu is a script UI fed from the packed item-database catalogs through `ITEMDATABASE::` read queries; ownership changes go through GC-object inventory transactions, which is why VISE exposes its own safe wrappers (`VISE::_ADD_CASH`, `VISE::_GIVE_ITEM_TO_PED`) rather than exposing those natives raw.

### 1.8 Machete status summary

- Not stocked: 0 refs in `catalog_shop_sp`; melee lists in both Ammu-Nation trees (`0x15812A9B`: 9 items, no Machete/Bat; `0xE7D23526`: 11 items incl. two Bats, no Machete) and `0x95AB1786` (Hunting Knife only).
- Already valid everywhere else: price `$50` (`catalog_price_sp.hash_11F28028` + `hash_77378909`), `catalog_sp` key `0xED6E6008`, `catalog_unlocks_sp` list, `catalog_awards_sp` award `0x5A4A4BB1`, `idb_weapon` `0xED6E6008 → "Machete"`, stock `weapon_metadata.rpf/weapon_melee_machete` (see companion report), stock model `w_me_machete_01`.
- The stock Machete is a fully functional weapon identity; the only gap for shop availability is membership in a shop menu tree (plus the per-shop item→category map).

---

## 2. Options to add the katana to shops

### Option A — Data patch: make the Machete purchasable in real Ammu-Nation (true shop listing)

Because `0xED6E6008` already has price/catalog/label/award entries, two edit styles exist inside `pack/story000/story000.rpf/data/itemdatabase/catalog_shop_sp.rpf/catalog_shop_sp.#mt`:

**A1. Add-leaf patch (keeps all stock items; adds Machete):**

1. In `hash_21102E94` shop item `hash_38E4FA9C = 0x15812A9B` (full Ammu-Nation), find the category node `hash_E9806307 = 0x44A9EE34` ("Melee Weapons"); in its `hash_4DF9D633` list add a copy of an existing leaf with:
   - `hash_E9806307 = 0xED6E6008`
   - `hash_F0DCC7BD = 0xD3B360C4` (item)
   - `hash_67D26872 = ""`
   - `hash_FDBA6032 = 0x782D43DB` (same as other weapons; links the Modify menu) or `0x00000000` (no modify)
   - `hash_FB0901FF = 0x00000000`, `hash_CD965BAB = 0x00000000` (same as Baseball Bat / Aluminum Bat)
2. In `hash_E85AA04F`, inside the entry with `hash_E9806307 = 0x15812A9B`, add to `hash_A8A86A60`: `{hash_D3B360C4: 0xED6E6008, hash_C4FE8AF4: 0x44A9EE34}`.
3. (Optional/second store) repeat in shop `0xE7D23526`: add leaf to node `hash_E9806307 = 0x127D5DA2` ("Melee") and pair `{hash_D3B360C4: 0xED6E6008, hash_C4FE8AF4: 0x127D5DA2}` in its `hash_E85AA04F` entry.
4. (Optional/secondary menu) shop `0x95AB1786` melee node `0xAF7078BE` + its `hash_E85AA04F` entry if that menu is relevant.
5. No change needed to `catalog_price_sp` (price exists), `catalog_sp` (item exists), `idb_weapon` (label exists), `catalog_unlocks_sp` (hash present). `hash_1C51E604` override map has no Machete entry and appears optional for plain items (Baseball Bat/Aluminum Bat have none). Unknown whether root scalar `hash_68C27E33 = 1372` must change — verify with a round-trip/loader test.

**A2. Stock-slot replacement patch (smallest, same-size value swaps):**

Replace one existing low-impact melee leaf with `0xED6E6008` instead of adding rows:
- **Aluminum Bat (`0xA856495A`)** is referenced exactly twice in `catalog_shop_sp`: leaf under shop `0xE7D23526` > Melee (`0x127D5DA2`) and one pair in `hash_E85AA04F` (`{0xD3B360C4: 0xA856495A, 0xC4FE8AF4: 0x127D5DA2}`). Swap both values to `0xED6E6008` → shop `0xE7D23526` lists Machete in place of Aluminum Bat at Machete's own price ($50; price lookup is by item hash). Aluminum Bat itself remains defined in `catalog_sp`/`catalog_price_sp` but is no longer sold there.
- **Baseball Bat (`0x29E48687`)** has the same 2-reference footprint in shop `0xE7D23526`.
- Avoid items with many refs: Switchblade/Combat Knife/Survival Knife/Brass Knuckles/Baton have 20-22 refs (also in `hash_1C51E604` override pairs); Hunting Knife 6; Diving Knife 6; EDC Knife 5; Bushcraft Knife 4.
- This edits only two 32-bit values of equal size — the best candidate for a patched-copy/in-place PSIN edit (preserving table/signature where the tool allows it) and requires no array-size, count, or schema reasoning.

**Delivery and tooling state:**

| Path | State |
|---|---|
| Local OpenRAGE 0.9.0 | Read-only for GTA VI archives (can inspect/extract). Cannot write `story000.rpf`. |
| `vicerpf` source in workspace (`vicerpf\`) | Supports RPF9 read/replace/add/repack, nested archives, PSIN XML round-trip with item add/copy, `.patch.json` XPath edits, `mod pack`/`mod live`, and text-table edits; docs (`vicerpf\docs\REFERENCE.md`, `FORMAT.md`) describe a `vicerpf_mods.dll` mod loader that disables the archive signature check in memory; live evidence: rebuilt `common.rpf`, `data.rpf`, `audio.rpf` (28.5 GB), `textures.rpf`, `levels.rpf` (76 GB) loaded under VIctory; edited text/PSIN labels/bytes read back. No local `vicerpf.exe` built (cargo 1.100 is available at `%USERPROFILE%\.cargo\bin`; build into scratch target). No public test edited `itemdatabase` catalogs. |
| `ragetools/openrage` (public fork) | RPF9 add/replace/build, metadata editor, patched-copy path, `or_loader.dll`; project says no GTA VI file written by it has been run in game (see companion `_work\weapon_research\REPORT.md` §A2.2). |
| `vise-vfs` Layer 1 (`mods/<mount>/...`) | Could in principle redirect the nested `.#mt` path if the `story000` pack mount prefix is known and nested-archive files go through `fiDevice::GetDevice`; guide only documents `common:`, `platform:`, `g:`, `update:`, `dlc*:` and requires the binary PSIN file (not XML). Untested for itemdatabase. Current `C:\Vidya\vodka\mods` has only `stream\prop_am_camera_action_01a.zdr` + `VarIableWeather.*`; no `vicerpf_mods.dll`, no loose mount dir. |
| `vise-vfs` Layer 2 (`mods/stream/`) | Streaming RAGE9 assets only (katana prop `.zdr`); not itemdatabase `.mt`. |
| Game/RPF9 signing | Rebuilt archives lose the valid signature and need the signature check off via loader; a same-size value patch that keeps the TOC/signature intact (`patched copy` path) may load without a loader, but no local tool currently produces it for RPF9 and it is untested here. |

**Blockers / unknowns for Option A:** no loader on the VODKA install yet and coexistence of `vicerpf_mods.dll`/`or_loader.dll` with VISE 0.7.1 + VODKA is unverified; PSIN round-trip fidelity of the 7 MB catalog (hashed field names, nested 16k-entry maps) must be validated by re-parsing and diffing; `hash_68C27E33=1372` semantics; whether the shop script caches the catalog only at startup (restart/title reload); shop UI may also read `_ITEMDATABASE_GET_ITEM_SHOP_OVERRIDES_*`/`SOURCE_LIST` or unlock/rank checks against `catalog_unlocks_sp` for new rows; only story000 pack has the catalog, and other packs/updates might override.

### Option B — Scripted store / phone ordering via VISE Luau (works today, not the real Ammu-Nation UI)

No archive edits, fully inside VISE 0.7.1's Luau sandbox, using primitives already present on this install (`C:\Vidya\vodka\vise.log`: `VISE::_GIVE_ITEM_TO_PED ready`, `VISE::_ADD_CASH ready`, `VISE::_GET_BANK_BALANCE ready`, `VISE::_LX_BANK ready`; `vise.ini` has `enable_luau_watch = true`, `scripts/vi_katana.luau` installed as precedent).

Outline (pseudocode, not production):

```luau
local CARRIER = 0xED6E6008          -- Machete weaponspec
local WALLET  = 0x96F2DE61          -- PATHSET_PLAYER_CURRENCY
local PRICE   = 50                  -- matches catalog_price_sp

-- 1. Interaction: Prompt.at(x,y,z,"BUY KATANA ($50)") / PromptHub.register{...}
--    (prompt_helpers.luau / prompt_hub.luau; or a ped/entity prompt on the clerk)
-- 2. Menu: ListMenu.open(rows, {x,y,z}) with rows e.g. {text="Katana — $50", enabled=can_afford and not owned}
--    (list_menu_helpers.luau; max 12 rows, game's own vertical list, greys disabled rows)
--    or vise.ui Kit page / phone_app.luau shell if a phone/website storefront is wanted.
-- 3. In vise.on_tick, on "picked":
local bal = vise.native.call("VISE::_ADD_CASH", "u32,i64->i64", WALLET, 0)  -- read; -1 = unavailable
local owned = vise.native.call("WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", ped, CARRIER, 0, false)
if not owned and bal >= PRICE then
    local after = vise.native.call("VISE::_ADD_CASH", "u32,i64->i64", WALLET, -PRICE) -- takes; clamps >= 0
    if after >= 0 then
        vise.native.call("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32,i32->i32", ped, CARRIER, 1, 2) -- 2 = swap & remove replaced, default
        -- later tick: verify HAS_PED_GOT_WEAPON / GET_SELECTED_PED_WEAPON; toast/banner via vise.gameui
    end
end
```

Notes and caveats:
- `VISE::_ADD_CASH` (`u32 pathset, i64 delta -> i64 new balance`): delta may be negative; balance clamps 0..999,999,999; 0 reads; returns -1 if inventory is not ready. HUD/map/wheel totals are refreshed by VISE. Source: `VISE\core\include\vise\cash.hpp`, `VISE\docs\luau-cookbook.md` "Money" (lines 1612-1645).
- `VISE::_GIVE_ITEM_TO_PED` (`h,u32,i32[,i32] -> i32`): wraps `WEAPON::_GIVE_WEAPON_TO_PED_WITH_OPTIONS`; args `(ped, itemHash, count 1..65535, fit?)`; fit `0` equip only if room, `1` swap & drop replaced, `2` swap & remove replaced (default), `3` store without equipping. Async: result a few frames later; read back with `WEAPON::HAS_PED_GOT_WEAPON`. Source: `VISE\docs\luau-cookbook.md` "Giving a Ped an Item" (lines 1528-1543); current usage in `C:\Vidya\vodka\scripts\vi_katana.luau:406-412` (`grant_carrier`).
- Do **not** call `_INVENTORY_SPEND_ITEM`, `_INVENTORY_SELL_ITEM`, `_INVENTORY_COMMIT_BUY_AWARD` via `vise.native.call` with raw args: they expect script-VM GC-managed object headers and fail/crash otherwise (VISE doc §2.7; stub GC range checks in `native_disasm.txt`).
- `_GIVE_ITEM_TO_PED` on Machete gives the stock Machete identity: save-persistent via normal CInventory (no custom flag in save). If you want "bought from my shop" distinct from a world-found Machete, store a flag in `vise.storage` (see `vi_katana.luau` `STORAGE_KEY = "vi_katana"` pattern, `.data/<script>.json` in `C:\Vidya\vodka\scripts\.data`). `HAS_PED_GOT_WEAPON` alone cannot distinguish source.
- Ordering: deduct first, then grant in the same tick with rollback/guard if grant returns 0; or grant first then deduct — either way guard against double-click and `-1` balance returns.
- UI pieces available: `vise.gameui` native HUD notices/toasts/cards/pages/phone (`VISE\docs\ui\README.md`, `hud.md`, `pages.md`, `phone.md`), VISE UI Kit menus (`VISE\docs\ui\kit.md`, `C:\Vidya\vodka\scripts\lib\ui_kit*.luau`), VISE Menu page via `menu_bridge.luau` (used by `vi_katana.luau:1091-1123`), phone app shell via `phone_app.luau`. Existing example of zone + prompt + payout: `C:\Vidya\vodka\scripts\examples\delivery_flow_demo.luau` (uses `WorldNav.ZoneWatch`, `Prompt`, `VISE::_ADD_CASH` at lines 72-76/250).
- Limits: not the real Ammu-Nation counter/menu; player must be given a custom prompt near an Ammu-Nation clerk/door (clerk peds are scenario peds — don't delete them; VISE `entity-lifecycle` doc); prompt belongs to the VISE script thread and disappears on save load unless recreated (`prompt_helpers.luau` notes; `PromptHub` handles re-register).

### Option C — Hybrid: current Machete carrier vs future true new weapon hash

| Aspect | Current Machete carrier (`weaponspec_melee_machete_default` 0xED6E6008) | True new weapon (`weaponspec_melee_katana_default` + new `weapon_melee_katana`) |
|---|---|---|
| Shop catalog work | Only add/replace leaf + E85 pair in `catalog_shop_sp` (or nothing if scripted store) | Add new hash to `catalog_sp` (hash_50B297C8 entry cloned from Machete + nested attrs), `catalog_price_sp` (`hash_11F28028` cost + `hash_77378909` price terms + maybe `hash_83866ADB` template link), `catalog_shop_sp` (leaf + E85 pair + maybe `hash_1C51E604` override), `catalog_unlocks_sp` (add to 28k list), possibly `catalog_awards_sp`; plus `weapon_metadata.rpf` + `pso.meta` (companion report) |
| Display name | Already `idb_weapon[0xED6E6008] = "Machete"`; optional runtime `VISE::_SET_TEXT_LABEL(0xED6E6008,"Katana")` (plugin `_CLEAR_TEXT_LABEL` on unload; applies to every place drawing that label; wheel/inventory rendering untested, not saved) | Add label key to `idb_weapon` (new text-table label; per vicerpf docs added labels not yet shown in game) plus `WEAPONSPEC_*` label expected by the public Progress-menu schema |
| Card / wheel icon | Stock Machete card/icon already exists | Needs new card/icon texture (`GRID_SML_L_WPN_<SPEC>` convention in public dataset; exact binding unresolved per companion report); would need added texture in `ttdb_ui.ttpf` + matching catalog/UI key |
| Price | Already `$50` in `catalog_price_sp` | Must add, e.g. `hash_11F28028` CURRENCY_CASH amount |
| Ownership / persistence | Stock item in `CInventory`; save/load, wheel, NPC drops, reload etc. all stock | Must be registered in item DB and pass validation; save compatibility if mod removed is risky |
| Wheel / equipment behavior | Melee Machete slot; VI Katana hides stock Machete object and overlays custom mesh/animations (existing approach) | New weaponspec should resolve via hash-driven natives, but untested (`IS_WEAPON_VALID`, `_GIVE_ITEM_TO_PED`, wheel/inventory card, NPC use) |
| Archive / loader | Still needs rebuilt `story000.rpf` (catalog_shop_sp) if real shop listing; scripted store needs none | Rebuilt `packs.rpf`/`data.rpf`/`story000.rpf` + loader; no public end-to-end example |

---

## 3. Feasibility ranking

1. **Scripted custom store on the Machete carrier (VISE Luau)** — works on the installed VODKA+VISE 0.7.1 today; no archives/loader; uses verified `VISE::_ADD_CASH` + `VISE::_GIVE_ITEM_TO_PED`; UX is a custom prompt/list/phone page, name/icon remain Machete unless runtime label override.
2. **Stock-slot swap data patch in `catalog_shop_sp`** — real Ammu-Nation listing with real UI/price/ownership; 2 same-size value edits; needs rebuilt `story000.rpf` + signature-off loader or patched-copy tooling; untested by anyone publicly.
3. **Add-leaf data patch in `catalog_shop_sp`** — real listing without removing a stock item; 4 small XML additions across tree + E85 map; slightly higher PSIN round-trip risk (array growth, unknown scalar `1372`).
4. **Replace a stock weapon identity globally with katana metadata/model** — only after weapon research; changes NPC/world/saves; not required for shop availability.
5. **Runtime injection into the stock shop UI / native shop stock edit** — not feasible (read-only queries only; GC-guarded purchase natives; no shop hook in VISE; `_ON_SHOP_MENU_TOGGLED`/`_SET_ALL_SELL_SHOP_HASHES` do not edit stock).
6. **True new weapon hash in shops** — long-term research track; depends on companion weapon-definition PoC + full item-database + label + card/icon chain + loader; no public workflow exists.

---

## 4. Recommended next experiments (scratch/test saves only)

1. **Scripted store PoC in scratch** (`_work\shop_research\poc\`, never install into `C:\Vidya\vodka\scripts` until approved): a standalone Luau script requiring `prompt_helpers`/`prompt_hub` + `list_menu_helpers`, with a static prompt at a chosen spot and a 1-row list "Katana — $50".
   - Validate: balance read/write via `VISE::_ADD_CASH(WALLET, 0 / -50)`; insufficient-funds path (greyed row); `_GIVE_ITEM_TO_PED(ped, 0xED6E6008, 1, 2)` return + later `HAS_PED_GOT_WEAPON`; `GET_SELECTED_PED_WEAPON`; weapon wheel shows Machete (or "Katana" after runtime `VISE::_SET_TEXT_LABEL` test); save → load persistence; HUD cash refresh.
2. **Offline PSIN round-trip** (no game launch): build `vicerpf` in scratch (`$env:CARGO_TARGET_DIR='_work\shop_research\vicerpf_target'; cargo build --release --manifest-path vicerpf\Cargo.toml -p vicerpf` or use a release zip), or use `ragetools/openrage` metadata editor if available.
   - Extract `catalog_shop_sp.#mt` to XML; apply A2 (swap `0xA856495A` → `0xED6E6008` in leaf + E85) and A1 (add leaf + pair) in scratch copies; re-pack/convert back; re-parse output with the OpenRAGE XML tool or byte-diff; confirm exact expected occurrences and that `hash_68C27E33`, map sizes and PSIN key ordering round-trip cleanly; measure whether A2 can stay same-size/in-place.
3. **Runtime catalog probe (no archive changes)**: in a scratch script call `ITEMDATABASE::_ITEMDATABASE_GET_ITEM_SHOP_COST(0xED6E6008, 0x15812A9B / 0xE7D23526, outBuf, …)`, `_GET_ITEM_SHOP_OVERRIDES_COUNT(0xED6E6008, shop)`, `_GET_ITEM_SHOP_COST` for `0x6B992EEE`/`0xA856495A` to learn exact argument order/output layout and confirm Machete returns no shop cost today. Guard with `pcall`; these are read-only natives.
4. **Loader A/B test on disposable profile**: follow `vicerpf_modloader` README (not local); install only the rebuilt `story000.rpf` carrying the patched `catalog_shop_sp`; check VODKA starts and `vise.log`/loader log show the archive read; visit Ammu-Nation (`0x15812A9B` full / `0xE7D23526` standard): confirm Melee list shows Machete (or slot replaced), price $50, purchase succeeds, inventory/wheel shows Machete, save/load persists; verify other shops unchanged; then remove mod and confirm save still loads. If VFS Layer 1 can address the nested `.#mt`, test the same binary via `mods/<mount>/...` without a loader.
5. **Only after step 4 passes**: consider whether to re-label stock Machete at runtime; for a true new weapon, mirror steps 2-4 across all catalog files in §1.1 + metadata/label/card layers from companion report.

---

## 5. Risks and blockers

- **RPF9 archive signing**: rebuilt archives are rejected without a signature-off loader; `vicerpf_mods.dll`/`or_loader.dll` are third-party, not present on this VODKA install, and coexistence with VISE 0.7.1 + VODKA is unverified (companion report §A2.2-2.3). Always use a mods folder / backup saves; never touch game files in place.
- **PSIN round-trip fragility**: itemdatabase files are proprietary PSIN with hashed field names; array/map growth and key ordering must be validated. A bad `catalog_shop_sp` can break all shops, item tooltips, prices or saves; keep disposable save backups.
- **Unknown counter**: root `hash_68C27E33 = 1372` in `catalog_shop_sp`/`catalog_price_sp`; don't assume it is a leaf count.
- **Hash traps**: `0xED6B51E8` in `catalog_shop_sp` is a clothing/wardrobe item key (4 hits), not Machete; Machete's shop item key is `0xED6E6008`. Same-name `catalog_sp` items exist in several namespaces. The 736 story script names are hashes (only `gamemodes` 0x17CA1D94 identified by joaat); the shop controller script was not disassembled (OpenRAGE's `script --strings` did not accept nested `.#script` resources and the decompiler plugin is disabled; no plugin/config writes were made outside scratch).
- **No runtime stock editing**: do not rely on `MISC::_ON_SHOP_MENU_TOGGLED` / `_SET_ALL_SELL_SHOP_HASHES` to alter stock; `_INVENTORY_*` purchase natives require script-VM GC objects (crash/invalid otherwise).
- **Scripted store risks**: double purchase/double debit, balance going negative, inventory-not-ready (`ADD_CASH` returning -1), async grant failure (grant is queued; verify later), world-found Machete making `HAS_PED_GOT_WEAPON` true before buying (use a VISE storage flag if purchase provenance matters), prompt ownership/re-register after save load, HUD cash refresh covered by `_ADD_CASH`.
- **Identity/UI**: with the carrier, the shop/wheel/card/name are Machete; runtime label override affects every use of label `0xED6E6008` for the session and is not saved; custom mesh/animation/hidden stock weapon remain VI Katana plugin/script duties. For a new weapon hash, added text labels and card-icon binding are unverified publicly (companion report; public LeonidaPedia naming convention gives the expected key pattern, not a tested write path).
- **Docs vs live**: this research did not launch the game or test any patch in-game; everything about loading/purchase behavior of the data patch is inferred from file structure and tool docs.

---

## 6. Key sources and scratch artifacts

### Local files (workspace-relative)

- `VISE\docs\re-deep\inventory-weapons-combat-1.0.2.1.md` — §2 inventory slots/natives, §3 currency pathsets, §5.4 `HUD_SHOP_MENU` & `YscArray` helpers.
- `VISE\docs\re-deep\explosions-radio-weapons-1.0.2.1.md` — §3 weapons/components/ammo registries (`CItemInfoManager` 0x0A922F88, `CWeaponInfo`).
- `VISE\docs\re-shards\sweep-veh-obj-systems-1.0.2.1.md` — ITEMDATABASE/INVENTORY native signatures (lines ~1117-1270).
- `VISE\docs\luau-cookbook.md` — "Money" (1612-1645), "Giving a Ped an Item" (1528-1543), ListMenu (895-960), text labels.
- `VISE\core\include\vise\cash.hpp`, `VISE\core\src\cash.cpp` — `VISE::_ADD_CASH`, `VISE::_GET_BANK_BALANCE`.
- `VISE\sdk\include\vise_game.hpp` — currency pathsets/kCurrencyCash, inventory helpers.
- `VISE\docs\vfs-modding-guide.md`, `VISE\docs\re-deep\rage9-fidevice-vfs-1.0.2.1.md` — VISE VFS layers/mounts.
- `VISE\docs\ui\README.md`, `kit.md`, `hud.md`, `pages.md`, `phone.md` — UI surfaces.
- `VISE\docs\releases\v0.5.0.md`, `v0.5.2.md`, `v0.6.2.md`, `v0.7.1.md` — `_ADD_CASH`/bank natives history, 0.7.1 fixes.
- `C:\Vidya\vodka\vise.log` — `_GIVE_ITEM_TO_PED ready`, `_ADD_CASH ready`, `_GET_BANK_BALANCE ready`, `_LX_BANK ready`.
- `C:\Vidya\vodka\vise.ini`, `C:\Vidya\vodka\mods\`, `C:\Vidya\vodka\plugins\` — Luau watch enabled, only VFS stream prop + VarIableWeather in mods, no vicerpf loader.
- `C:\Vidya\vodka\scripts\lib\prompt_helpers.luau`, `prompt_hub.luau`, `list_menu_helpers.luau`, `menu_bridge.luau`, `phone_app.luau`, `game_ui.luau`, `ui_kit*.luau`; `scripts\examples\list_menu.luau`, `interaction_prompt.luau`, `delivery_flow_demo.luau`; `scripts\vi_katana.luau` (MenuBridge page 1091-1123; `grant_carrier` 406-412).
- `vicerpf\docs\REFERENCE.md` (Catalogs 576-596, Writing/Mods 712-770, Patches 1026-1060, 887-920), `vicerpf\docs\FORMAT.md` (Weapons 345-360, PSIN 1571+, Writing 362+), `vicerpf\src\catalog.rs`.
- `_work\weapon_research\REPORT.md` — companion report: weapon metadata, RPF9 signing, `vicerpf_mods.dll`/`or_loader.dll`, new-weapon PoC path.

### Game archives / files inspected (virtual paths)

- `pack/story000/story000.rpf/data/itemdatabase/` → `catalog_shop_sp.rpf`, `catalog_price_sp.rpf`, `catalog_sp.rpf`, `catalog_awards_sp.rpf`, `catalog_unlocks_sp.#mt`, `catalog_rank_definitions_sp.#mt`.
- `pack/story000/story000.rpf/changesets/ccs_story000_itemdatabase.meta`, `ccs_story000_itemdatabase_manual.meta`.
- `data.rpf/data/lang/american_final.rpf/entries/000089_8756a159d58e61f7.#ldbmt` (`idb_weapon`), `001092_5d9e90b6d1695111.#ldbmt` (`idb_shop_menu`), `000637_0920cb410a988627.#ldbmt` (`idb_ammo`), `000115_c11ebd63d0a3bdd6.#ldbmt` (`idb_weapon_mod`).
- `packs.rpf/packs/base/data/weapons/weapon_metadata.rpf` (cross-ref; companion report extracted XML).
- `pack/story000/story000_script.rpf/entries/000001_6f50e302767e8a04.rpf/entries/` (736 script resources; `gamemodes` = `000069_947d998bd81f7ac1.#script`, header name hash 0x17CA1D94 = joaat("gamemodes")).
- `script.rpf/entries/000000_1226fe4ecee1c07e.rpf/entries/000000_ed6778b1ca538829.#script` (name hash 0xB407AF85, 1.2 MB standalone script).
- `C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe` (read-only capstone/pefile disassembly of native stubs/impls).

### Scratch artifacts (`_work\shop_research\`)

- `itemdb_xml\` — extracted XML of all six itemdatabase files; `lang_xml\entries\` — all 985 language tables as XML; `changesets\` — 30 story000 changesets; `story_entries\` — 736 script resources; `extract_test\`.
- Summaries: `shops_resolved.txt` (27 shops + labels), `gunshops_leaves.txt` (leaf dump of Ammu-Nation shops 0x15812A9B, 0xE7D23526, 0x95AB1786), `node_info.txt` (melee node/leaf structure), `shop_catalog_summary.txt`, `overrides.py` output, `price_amounts.py`, `leaf_fields.py`, `melee_refs.py`, `check_swap.py`.
- Native/source analysis: `natives_shop_matches.txt` (813 matching native names), `native_disasm.txt`, `dis_more.txt`, `joaat_guess.py` (validated `joaat("weaponspec_melee_machete_default") == 0xED6E6008`; `cost_type_PRICE`, `CURRENCY_CASH`, `item`, `default` matches).
- Extraction listings: `ls_data_rpf.txt`, `ls_american_entries.txt`, `ls_story_entries_inner.txt`, `find_results.txt` (partial `find shop` output).
- Parsers/probes: `resolve_shops.py`, `parse_shop_catalog.py`, `dump_gunshops.py`, `price_dump2.py`, `price_keys.py`, `refs_shopcat.py`, `awards_shape.py`, `ctx_unlock_award.py`, `scan_native_hashes.py`, `script_hashes.py`, `disasm_natives.py`.

### Public URLs

- `vicerpf` (RPF9 tool + PSIN/text-table editing, mod loader docs): https://github.com/0x000NULL/vicerpf ; mod loader: https://github.com/0x000NULL/vicerpf-modloader ; format/reference mirrored at https://projects.ethanaldrich.net/vicerpf
- `ragetools/openrage` (GTA VI RPF9/metadata editing, `or_loader.dll`): https://github.com/ragetools/openrage
- Local OpenRAGE 0.9.0 (read-only GTA VI explorer): https://github.com/Two-Play/openRAGE ; https://openrage.dev/gta-vi/
- LeonidaPedia (community extraction of GTA VI 1.0.2.1 files; weapon card/name-label convention, shop path/price from `shop_items.jsonl` / `catalog_other.jsonl`): https://leonidapedia.wiki/weapons/zhang-wu-type-9 ; https://leonidapedia.wiki/catalog/weapon-mods
- G2A News weapons guide (24 Ammu-Nation locations with Limited/Standard/Hunting/Expanded inventories — context for multiple Ammu-Nation menu tiers, not a primary source for this report): https://www.g2a.com/news/gta-6-news/gta-6-full-weapons-guide
