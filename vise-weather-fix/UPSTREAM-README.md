# Weather Fix (Story Seasons)

Lets GTA VI's own weather system run on 1.0.2.1. The game picks each day's weather from the season
of the story chapter reached, but on 1.0.2.1 it never leaves the first chapter's winter (mostly
clear by design), so it looks stuck on sunny. This mod asks the game for the chapter's season
through the game's own script command (`SET_SEASON_AND_CYCLE`, hash `0xA1AFF1EBFAAD1345`), once per
chapter and after a load, only forward, never during missions or cutscenes. It makes no weather of
its own.

Credits: the chapter-to-season table is the one the game's season script uses, as found by the
authors of the PS5 VI-Patch "Weather fix" (ZiZc3, TaPiOn-, idarius).

A [VIper](https://github.com/viper-community/viper) mod for GTA VI. Install it from the mod store
in the VIper launcher.

## Building

```sh
rustup target add x86_64-pc-windows-msvc
cargo build --release --locked
```

The DLL is `target/x86_64-pc-windows-msvc/release/viper_weather_fix.dll`.

## Releasing

Bump `version` in `Cargo.toml`, add a `## v<version>` section to `CHANGELOG.md`, and merge the
change into `main` through a pull request. GitHub Actions builds and attests the DLL, and the
VIper marketplace publishes it after its checks. See
[docs/mod-repos.md](https://github.com/viper-community/viper/blob/main/docs/mod-repos.md).

Don't edit `.github/` or `CODEOWNERS`: they come from the VIper template.

## License

GPL-3.0-or-later. See `LICENSE`.

## Credits

- **bobinson** (`@sirbobinson`, [Discord](https://discord.com/users/733819417489702973)) — original Weather Fix request & testing
- **MJRDBAGJINX** (`@mjrdbagjinx`, [Discord](https://discord.com/users/197614091471290368)) — weather cycle testing & feedback
- **KingSupremeLIVE!** (`@djkingsupremelive`, [Discord](https://discord.com/users/831270003100614739)) — Weather Changer request
- **YashSwaraj** ([GitHub](https://github.com/YashSwaraj)) — bug report (#1)
