# Smooth Grab Interactions — plan

Spec: `docs/superpowers/specs/2026-12-21-smooth-grab-interactions.md`. Design: `docs/design.md`.

## Done without the game (v0.1.0)

- [x] Task 1: Repo and dev environment from the Longer Oil Spray template (scripts, skills, rules, `.luarc.json`, release workflow, config store).
- [x] Task 2: `tuning.lua` (multipliers, targets, registry that never compounds) and `targets.lua` (target and candidate classes), with unit tests.
- [x] Task 3: `config_store.lua` for `gripHold`, `pullStrength`, `grabReach` and the dev flags, with tests.
- [x] Task 4: `grip_hooks.lua`: actor watcher, per-class attach, BeginPlay/OnGrip/OnGripRelease hooks, sweep, verified writes. Smoke test against a fake UE4SS (`tests/test_hooks.lua`).
- [x] Task 5: `probe.lua`: class reports, per-class description, grip and release lines, optional hand-pose read, `probe.log`.

## Needs Joey at the VR PC

- [x] Task 6: One-time setup on the PC: clone the repo next to the other mods, run `.\scripts\Setup-DevEnvironment.ps1`, check `local.paths.psd1`, run `.\scripts\Test-Config.ps1`.
- [x] Task 7: First in-game run, all in one session (dev config: probe on, defaults 4/4/2):
  1. `.\scripts\Deploy.ps1`, launch the game, load a save in a zone with furniture.
  2. Grab and pull open 3 or 4 cabinet doors and 3 or 4 drawers, some carefully, some sloppily (hand off-angle, pulling fast or sideways). Note how it feels versus vanilla.
  3. Grab one and walk away while holding it, then let go: check nothing gets stuck or flung.
  4. Send `probe.log` (in `LuaMods\SmoothGrabInteractions`) or let Claude read it and `UE4SS.log`.
  5. If the game crashes on the first grab, set `probe = false` in the deployed `config.ini` and repeat step 2 to tell the probe apart from the tuning.
- [x] Task 8: From the log, answer the open questions in `docs/design.md` §4, record the results in §5, and pick the next step: tune the defaults, add drawer support if `BP_Box_C` differs, or prototype entry tolerance (hand-pose distance from Lua, or a small pak).

## In-game iterations (v0.1.1 to v0.1.8, 2026-12-22)

- [x] Crash fixes in the probe (null objects, hand-pose struct), runs 1-2.
- [x] One-frame drops traced to the player Blueprint's per-tick arm-length check (runs 3-6, bytecode read with repak + UAssetGUI); fixed by `cm.EnableArmLengthSettings` while a handle is held (v0.1.6, run 7).
- [x] Release hitch (cached lookups) and `gripHold` default 2 (v0.1.7, run 8).
- [x] Level-change cleanup of the arm switch (v0.1.8).

## Later

- [ ] Player README and Nexus description once behavior is confirmed.
- [ ] First release with the `release` skill (manual Nexus upload for the first file).
