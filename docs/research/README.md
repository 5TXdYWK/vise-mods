# VI Katana research & documentation

Curated research notes, reports and lightweight analysis artifacts produced while building
[`VI-Katana`](../../VI-Katana/). They are kept as a technical record: reports reference scratch
directories, local drive paths and one-off extraction tools from the original working tree that
are intentionally **not** part of this repository. Nothing here is required to build or run the mod.

No game files, extracted game assets, archive dumps or third-party repositories are included.

| Folder | What it covers |
| --- | --- |
| [weapon_feasibility](research/weapon_feasibility.md) (in `research/`) | Can GTA VI register a new weapon? Summary of the stock-carrier (Machete) approach. |
| [asset_conversion](research/asset_conversion.md) | Katana NIF/texture inventory and offline conversion to OBJ + `.vian`. |
| [animation_integration](research/animation_integration.md) | How the pose-override hook works and how a sword moveset is layered on it. |
| [weapon_research](weapon_research/REPORT.md) | Full GTA VI 1.0.2.1 weapon definition & firearm animation research. |
| [shop_research](shop_research/REPORT.md) | Gun shop inventory / item catalog research and options for making the katana purchasable. |
| [texture_swap_research](texture_swap_research/REPORT.md) | Diagnosis of the grey-texture issue and the `.ttpf` pool + `.zdr` shader fix (`proto/` holds prototype scripts). Production later moved to the runtime `texswap.asi` + `.dgtex` add-on route described in [VI-Katana/README.md](../../VI-Katana/README.md); the report is kept as the original analysis record. |
| [root_motion](root_motion/INTEGRATION.md) | `.vian` v4 root-motion curves applied to the ped capsule by the plugin; [CENTURION.md](root_motion/CENTURION.md) covers the 32 Centurion clips. Analysis scripts and summaries are in `root_motion/analysis/`. |
| [centurion/kit](centurion/kit/README.md) | For Honor - Centurion (MCO) archive evaluation, 32-clip table and chain metadata (`kit.luau`, `kit.json`, `chain_selector.luau`, TSVs). Research reference; production code lives in `VI-Katana/`. |
| [king_of_swords](king_of_swords/REPORT.md) | King of Swords MCO 1.1 archive evaluation and prototype conversion. |
| [anim_conditions](anim_conditions/REPORT.md) | Movement-conditioned clip selection analysis for the 14 2H Katana clips, with kinematics scripts and outputs. |
| [blade_trace](blade_trace/REPORT.md) | Real blade-sweep tracing for swing impacts: native shape-test evidence, blade envelope math, per-kit strike windows and hit policy (`tools/`, `windows.json`, evidence outputs). |
| [gore_research](gore_research/REPORT.md) | Gore / blood mechanics recovered from `GoreVI.asi` and `BrutalFistfightsVI.asi`: damage-pack hashes, blood/bleeding natives, engine byte patches and what VI Katana implements. |
| [hit_reaction](hit_reaction/REPORT.md) | Why katana trace hits show no NPC reaction, and how to get reactions / ragdoll / gore / dismemberment on impact: verified `PLAY_ENTITY_SCRIPTED_ANIM` + `ScriptedAnimParams`, `RagdollParams`/`_REQUEST_RAGDOLL_FOR_PED`, the engine weapon-hit/dismember chain (`0x026D7AF0`), reaction anim tables, and VISE upstream notes. |
| [retarget](retarget/metrics_before.txt) | Pose-retarget calibration metrics and helper scripts (`metrics_after.txt` for the improved pass, `cmp_joint_axes.py`, `hand_anatomy.py`, etc.). |

## Not included

- Raw source archives and extracted game/mod files (`.7z`, `.hkx`, game XML/item catalog dumps,
  donor `#dr`/`#typ` files, `platform.ttpf` copies).
- Downloaded third-party repositories and generated third-party documentation.
- Local logs, scratch builds, `.vian` duplicates, preview PNGs and one-off extraction tools.

## Licensing

Research notes and helper scripts are part of the VI Katana project (MIT, see
[`VI-Katana/LICENSE`](../../VI-Katana/LICENSE)). Mod names and assets referenced in the reports
(for example *King of Swords*, *For Honor in Skyrim I Centurion*, *Weapons of the Third-Era*)
belong to their respective authors; check their original permissions before redistributing assets.
GTA VI is a trademark of Rockstar Games / Take-Two Interactive. No game files are included.
