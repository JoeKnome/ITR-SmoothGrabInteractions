# Smooth Grab Interactions — project instructions

UE4SS Lua mod for **Into the Radius 1 (v2.7)** that makes furniture drawers and cabinet doors easy to grab, hard to lose and effortless to pull, by scaling their VR grip settings at runtime, and latch shut instead of bouncing back open (`magnetShut`). Stash chests are left alone (their grip is already easy). No game assets are replaced. Design and research: @docs/design.md

## Naming

- Identifier form `SmoothGrabInteractions`: LuaMods folder, `mods.txt` key, zip name, log tag `[SmoothGrabInteractions]`, GitHub repo `JoeKnome/ITR-SmoothGrabInteractions`, Nexus https://www.nexusmods.com/intotheradiusvr/mods/617, Lua/PowerShell identifiers.
- Human-readable form **Smooth Grab Interactions** (with spaces) everywhere a person reads the name: README titles, Nexus title and description, release names, changelog prose, in-game load message text.

## Commands (PowerShell, from repo root)

- `.\scripts\Test-Config.ps1` — unit tests for the pure Lua modules plus a check that `magnetShut = false` runs nothing and a smoke test of the hook modules against a fake UE4SS (`tests/*.lua`; skips if `lua` isn't on PATH). Same tests anywhere: `lua tests/test_pure.lua src/scripts <tmp>/config.ini` and `lua tests/test_hooks.lua src/scripts <tmpdir>`.
- `.\scripts\Deploy.ps1` — copy `src/` into the game's `LuaMods\SmoothGrabInteractions`
- `.\scripts\Package.ps1` — build `dist\SmoothGrabInteractions-<version>.zip`
- `.\scripts\Setup-DevEnvironment.ps1` — link shared type dumps and stubs, create `local.paths.psd1`

## Layout

- `src/scripts/*.lua` — shipped as `SmoothGrabInteractions/Scripts/`. Entry point `main.lua`. Keep UE4SS-free logic in pure modules (`tuning.lua`, `targets.lua`, `ini.lua`, `config_store.lua`, `magnet_rule.lua`) so it can be tested outside the game. `grip_hooks.lua` finds and tunes doors and drawers; `motion.lua` watches moving ones and latches them shut (nothing in it runs with `magnetShut = false`); `probe.lua` is the dev-only probe (also writes `probe.log` in the mod folder).
- Player config is `config.ini`, written by the mod on first load (`config_store.lua`, default text in `ConfigStore.DEFAULT_TEXT`) and never shipped, so updates can't overwrite it. Players never have to add lines by hand: a player setting missing from an existing file is appended at its default on load, so a new one only needs an entry in `PLAYER_SETTINGS` (plus its parsing). `dev/config.ini` (dev flags on) is what `Deploy.ps1` copies; `Deploy.ps1 -FreshConfig` tests the first-run path.
- `types/` — UE4SS Lua type dumps of the game (junction to `..\_shared\types`, gitignored). Search here before guessing any class, field or function: `Grep` for `---@class ABP_Door_C`, `function UInventoryItem:` and so on. `IntoTheRadius.lua` holds the native classes.
- `ue4ss-shared/` — UE4SS API stubs for IntelliSense only.

## Hard rules

- Don't touch stash chests (`BPA_Stash_C` and children, `UStorageDoorComponent`): out of scope by Joey's call.
- Never `require` anything from `types/` or `ue4ss-shared/` in mod code; they are IntelliSense only.
- Never commit `types/`, `ue4ss-shared/`, `local.paths.psd1` or `dist/`.
- Bump `src/scripts/version.lua` (semver) on every shippable change, and add a `CHANGELOG.md` entry.
- The only always-on console lines in a normal session are the load message from `main.lua` and config warnings (`ConfigStore.logStatus`, for values the player must fix). Everything else goes through `Log.debug` (gated by `debugLogs`) or the probe.
- Lua code style and documentation: see `.claude/rules/lua.md`. Git workflow: see `.claude/rules/git-workflow.md`.

## UE4SS 3.0.1 (ITR repack) gotchas

These were learned on LootMap (`..\LootMap\docs\exploration\`):

- `/Script/` (native) hooks support a pre and a post callback and can be registered at startup. Blueprint (`/Game/`) hooks only run after the function, and their UFunction must already be in memory, so register them after the class loads and find the asset path from a live object rather than guessing.
- Hook params are `RemoteUnrealParam`: read with `:get()`, write with `:set(v)`.
- Wrap every UObject access in `pcall`; a bad access can hard-error the whole mod.
- Strings: use `:ToString()` on `FString`/`FName`; `tostring()` gives `"FString: 0x..."`.
- Some hooks crash the game (LootMap: `RecordStashOpen`, `FireOnStashOpened`). Add one hook at a time and test before stacking more.
- From Fine Detail View: on 3.0.1 a failed UFunction call ends the whole Lua callback even inside `pcall`; UFunction calls must get every parameter, out params included; struct parameters can't be passed as userdata read from a property (pass a Lua table); never call `ExecuteInGameThread` inside an `ExecuteInGameThread` callback; `ExecuteWithDelay` callbacks can run many seconds late, so do UI or tuning work inside the game's own hooks.
- A null UObject field (an empty object reference, such as the grip target of an empty hand) comes back as a userdata. Any method call or property read on it (`GetFName`, `.Field`) dereferences null and hard-crashes the game; `pcall` doesn't help. Check `Util.isValid` before touching any object you didn't just get from a hook's own context (v0.1.0 crash, 2026-12-22).
- The player Blueprint rewrites the hand-distance limits (`MaxHandDistanceInGrip`, `MaxHandDistance`, `bCanUseDistanceHandLimits`) every tick from the arm length setting and the console variable `cm.EnableArmLengthSettings`, right before its reach check. Change the inputs (the console variable), not those fields. Its logic can be read: extract with repak, then `UAssetGUI tojson <asset> <out> VER_UE4_27` (design.md run 6).
- An object field inside a player struct (`OverlapGripLeft/Right.Object`, `SelectedGripTargetLeft/Right.Object`) can still point at a destroyed object. Reading the field itself crashes the game, before `Util.isValid` can run. Don't read them (run 12).
- Don't call UFunctions that return big structs with maps or splines: `UPlayerHandsConfig:GetHandsPoseForObject` (returns `FPRHandPoseInfosPair`) hard-crashed the game with no crash report (v0.1.1, 2026-12-22). `HaveHandsPoseForObject` (bool) is fine.
- Only the **first** hook registered on a Blueprint (`/Game/`) function ever runs, across all installed mods; later ones register without an error and never fire. The LoadMap callbacks (`RegisterLoadMapPreHook`/`PostHook`) have the same flaw; the InitGameState ones don't. Hooks on native (`/Script/`) functions are separate per mod. LootMap owns the player's `ReceiveTick`, so the frame clock here is `SettingsManager:GetArmLength`, which the player calls every tick (v1.1.0 bug). Before hooking a shared Blueprint function, grep Joey's other mods for it.
- From Longer Oil Spray: a Blueprint calling a native function with an out bool can make a native hook's callback never run (`push_boolproperty ... nullptr`).

## Verifying changes

Claude can run the tests, deploy and read logs, but only the user can play the game (VR). Joey often works from a phone: batch every in-game check into one list for when they're back at the VR PC, and keep everything else moving. For any behavior change: run tests, deploy, then ask the user to do a specific in-game check and report back, or read `UE4SS.log` afterwards (path: `LuaMods\..\UE4SS.log`). The `in-game-check` skill has the steps. Don't call a game-facing change done until it has been checked in game.

## Workflow

- New features: use the Superpowers flow (brainstorm, then a spec in `docs/superpowers/specs/`, a plan in `docs/superpowers/plans/`, then execute). Small fixes can skip it.
- Branches: commit to a working branch, never open a GitHub pull request. Merge to `main` locally only after the in-game check passes and Joey approves in chat (`.claude/rules/git-workflow.md`).
- Releases: use the `release` skill.
