# Development setup

## Layout

| Path | Role | In git? | In mod zip? |
| --- | --- | --- | --- |
| `src/scripts/` | Mod Lua source | yes | yes, as `SmoothGrabInteractions/Scripts/` |
| `dev/config.ini` | Dev config (`debugLogs`/`probe`/`probeMotion` on), copied by `Deploy.ps1` | yes | no (the mod writes the player's `config.ini` on first load) |
| `src/enabled.txt` | UE4SS / Vortex Lua-mod marker | yes | yes |
| `packaging/README.md` | Player README at zip root | yes | yes |
| `scripts/*.ps1` | Deploy, package, setup, tests | yes | no |
| `tests/*.lua` | Unit and smoke tests, run by `Test-Config.ps1` (or `lua` directly) | yes | no |
| `scripts/ModInfo.psd1` | Mod name and display name for the scripts | yes | no |
| `types/`, `ue4ss-shared/` | Junctions to `..\_shared\` dumps and stubs | no | no |
| `local.paths.psd1` | This machine's LuaMods path | no | no |
| `CLAUDE.md`, `.claude/` | Claude Code instructions, rules, skills, settings | yes | no |
| `docs/superpowers/` | Superpowers specs and plans | yes | no |

## One-time setup

1. Install Git for Windows, GitHub CLI (`gh auth login`), and optionally Lua for unit tests (`winget install DEVCOM.Lua`).
2. Clone next to the other mods (`C:\Projects\Mods\Into the Radius\SmoothGrabInteractions`), then run `.\scripts\Setup-DevEnvironment.ps1`. The shared `..\_shared\types` and `..\_shared\ue4ss-shared` folders already exist from the other mods; this links both into the repo and creates `local.paths.psd1`.
3. Check `local.paths.psd1` points at `...\IntoTheRadius\Content\Paks\LuaMods`.
4. Editor IntelliSense: install the `sumneko.lua` extension and reload.

To refresh dumps after a game or UE4SS update: in game, UE4SS GUI > Dumpers > Generate Lua Types, then copy `LuaMods\shared\types\*.lua` into `..\_shared\types`.

## Iterate

```powershell
.\scripts\Deploy.ps1
```

`.\scripts\Deploy.ps1 -FreshConfig` deletes the game's `config.ini` instead, so the mod writes the player default on its next load.

Then in game: UE4SS **Restart All Mods**, or enable hot reload in `UE4SS-settings.ini` and press **Ctrl+R**. Logs go to `UE4SS.log` next to `UE4SS.dll` (in `Content\Paks` for the ITR repack). With `probe = true` the probe also writes `LuaMods\SmoothGrabInteractions\probe.log`.

## Release

See the `release` skill (`.claude/skills/release/SKILL.md`). In short: bump `version.lua`, update `CHANGELOG.md`, `.\scripts\Package.ps1`, tag, create a GitHub release. The `release` workflow then uploads the zip to Nexus.

The Nexus Upload API updates an existing mod page, so the **first** release is uploaded by hand on Nexus. After that, set these on the GitHub repo:

- Secret `NEXUSMODS_API_KEY` — your Nexus API key
- Variable `NEXUS_FILE_ID` — the file ID from the mod page's Files tab (enable "Advanced")
- Variable `NEXUS_MOD_ID` — the mod's numeric ID (for changelog upload)
