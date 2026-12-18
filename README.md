# GTA VI VISE Mods

Index of my mods for GTA VI `1.0.2.1` on [VISE](https://github.com/5TXdYWK/VISE). Each mod lives in its own repository with its own README, install steps and tests.

| Mod | Status | What it is |
| --- | --- | --- |
| [vise-weather-fix](https://github.com/5TXdYWK/vise-weather-fix) | Offline tests pass; not yet checked in a running game | Lets the game's weather follow the story chapter's season instead of staying on chapter-one winter. Port of viper-mods/mod-weather-fix. |
| [earnedit-vise](https://github.com/5TXdYWK/earnedit-vise) | Usable | Achievement overlay: 54 achievements, 1,000 Gamerscore, artwork, unlock sounds and 14 language catalogs. |
| [vise-dialog](https://github.com/5TXdYWK/vise-dialog) | Usable | Visual-novel dialog UI library with speaker plates, typewriter text, pages and choices. |
| [vise-nap](https://github.com/5TXdYWK/vise-nap) | Usable | Sit on a chair or bench to nap for eight in-game hours using the game's own prompts and menus. |
| [vise-speedometer](https://github.com/5TXdYWK/vise-speedometer) | Usable | Need for Speed: Underground 2 style speedometer cluster. |
| [vise-nemesis](https://github.com/5TXdYWK/vise-nemesis) | Usable | Enemies you spare can come back with a name, a grudge and helpers. They level up, use better guns and remember you between saves. |
| [living-world](https://github.com/5TXdYWK/living-world) | **Abandoned** | Unfinished living-world and nemesis layer. Abandoned and not usable. |
| [VI-Katana](https://github.com/5TXdYWK/VI-Katana) | Usable; live PBR / root-motion / chain tuning ongoing | Standalone katana sword mode + melee pack runtime: pose-override plugin, Luau controller, 54 converted clips in three kits, blade-trace hits, scripted shop, selectable swing/impact sounds, streamed prop and runtime PBR textures (`texswap.asi`). Pack API v2 adds registerable weapon profiles (carrier, prop model(s), attach, trace profile), bank/graph kits and per-weapon sound sets - see [VI-Katana/docs/MELEE_PACKS.md](https://github.com/5TXdYWK/VI-Katana/blob/main/docs/MELEE_PACKS.md). |

## Install

Install each mod separately by following the README in its repository. Most need VISE `0.3.x`, `enable_overlay = true` in `vise.ini`, and their files copied into the runner's `bin\scripts\` folder.

VI Katana is separate: it needs VISE `0.7.x` (built/tested against 0.7.1) on GTA VI 1.0.2.1 and has its own build, install and runtime-texture steps in [VI-Katana/README.md](https://github.com/5TXdYWK/VI-Katana). Its prebuilt package is `dist/VI-Katana-v1.0.zip` in that repository.

## Research & documentation

Technical reports and analysis artifacts from the VI Katana work are curated under [VI-Katana/docs/research](https://github.com/5TXdYWK/VI-Katana/blob/main/docs/research/README.md): weapon feasibility and weapon/animation research, shop catalog research, texture-swap diagnosis, root-motion integration, the Centurion / King of Swords / 2H-katana clip evaluations, movement-condition analysis and retarget metrics. They are documentation only; no game files, extracted mod archives or third-party repositories are included.

## Licenses

Each project keeps its own license and third-party notices in its repository. The weather fix is GPL-3.0-or-later; bundled fonts and other third-party assets are covered by the notices in their project repositories.

VI Katana code is MIT (see [VI-Katana/LICENSE](https://github.com/5TXdYWK/VI-Katana/blob/main/LICENSE)); its VISE SDK headers are MIT, and its pose-override technique is adapted from MIT-licensed VI Emotes. The katana mesh, textures and converted animation clips come from user-supplied Skyrim mods (*Weapons of the Third-Era*, *2H Katana Attack Animations*, *King of Swords MCO 1.1*, *For Honor in Skyrim I Centurion*) - check their original Nexus Mods permissions before redistributing those assets. No GTA VI game files are included.

stinky smegma
