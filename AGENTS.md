# AGENTS.md — VISE mods index (GTA VI / VODKA)

This repo is only an index of my [VISE](https://github.com/5TXdYWK/VISE) mods for **GTA VI 1.0.2.1** on the **VODKA** runner. Each mod is now its own repository under `5TXdYWK`, linked from `README.md`.

## Where things live on this machine

| What | Where |
| --- | --- |
| Index repo | `C:\Vidya\vise_mods` — clone of `5TXdYWK/vise-mods` |
| Individual mod repos | `C:\Vidya\<repo>` — clones of `5TXdYWK/<repo>` (`VI-Katana`, `earnedit-vise`, `vise-dialog`, `vise-nap`, `vise-nemesis`, `vise-speedometer`, `vise-weather-fix`, `living-world`) |
| Live runner | `C:\Vidya\vodka` — VODKA bundle with **VISE 0.7.1** (`vise-bundle.json`), ABI 1.1 |
| Stock game data (read-only) | `C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK`; junction `C:\Vidya\game` points at it |
| VISE source | `C:\Vidya\VISE` |
| Scratch / research | `C:\Vidya\vise_mods\_work\<topic>\` (gitignored) |

## Working rules

- Keep this repo an index only: edit `README.md` here when a mod repo is added, renamed or changes status.
- Do mod work inside the mod's own repo clone (`C:\Vidya\<repo>`), not here.
- VI-Katana has its own `AGENTS.md` with environment, pitfalls and validation steps; read it before touching that mod.
- Add per-mod pitfalls/recipes to that mod's README/docs/AGENTS, not to this index.
- Deploy to VODKA by copying into the matching path; never overwrite a plugin while the game is running; check stale deployed copies with `Get-FileHash` before debugging.
- Push to `origin main` as a normal fast-forward commit only when asked. Never force-push.
- You cannot see the game or hear audio: say what you could not test and what the risk is.
- Ask before destructive or irreversible actions (overwriting stock game files, force-pushing, deleting backups).
