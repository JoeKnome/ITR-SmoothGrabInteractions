---
name: in-game-check
description: Verify a change in Into the Radius by deploying, asking the user to do a specific in-game action, then reading UE4SS.log and probe.log. Use before calling any game-facing change done, and for the door and drawer grip probe.
---

# In-game check

Only the user can play (VR), so this is a hand-off loop. Joey is often away from the VR PC: collect every check that needs the headset into one numbered list and ask for them together.

1. Make sure the change is deployed (use the `deploy` skill).
2. Find the logs: resolve LuaMods from `local.paths.psd1`; `UE4SS.log` is `<LuaMods>\..\UE4SS.log` and the probe writes `<LuaMods>\SmoothGrabInteractions\probe.log` (rewritten each session). Note the current size or last line of `UE4SS.log` so you read only new output.
3. Ask for **concrete actions** and what to report. Example for the probe: "Load a save in a zone with furniture. Grab and pull open three cabinet doors and three drawers, some carefully and some sloppily (hand off-angle, pulling fast). Grab one and walk away before letting go. Tell me how it felt and when you're done."
4. Read `probe.log` and the new `[SmoothGrabInteractions]` lines of `UE4SS.log` (also any Lua errors near them).
5. Report what the logs show against what was expected, say plainly whether the check passed, and record findings under Probe results in `docs/design.md`. If it didn't pass, propose the next experiment rather than guessing a fix. If the feature passed and runs stably, ask Joey in chat to approve merging the working branch to `main` (local squash merge, no GitHub pull request; see `.claude/rules/git-workflow.md`).

## Reading the probe

- `class <name> | <chain> | <path>`: a furniture-like class seen at spawn. Look for the real drawer class if it isn't `BP_Box_C`.
- `hook <path>: ok|FAILED`, `sweep <class>: N in level`: hooks attached and how many were tuned at attach.
- `step describe <class>`: once per class: own properties, `grip settings` (the four tuned fields, game values), `grip extra`, components with grip-like fields, mass and damping.
- `tuned <actor>: breakDistance a->b, ...`: first few per class. "write did NOT stick" means the nested struct write failed on this UE4SS build.
- `<class> has no VRGripInterfaceSettings`: that class needs another tuning path (see its `describe` block).
- `grip <actor> by <hand> | info: ... Stiffness=...`: Stiffness/Damping here should equal the tuned values; `bIsSlotGrip` says whether it was the posed grip. `selected Right/Left` is the player's chosen grip target. `grab spheres` are the hand grab radii.
- `release <actor> ... after Ts | drift=D breakDistance=B`: a release the player didn't ask for with D near B means the break distance dropped the grip. `moved loc/rot` is how far the door or drawer moved during the grip.
- `grip ... | since last release Ns`: time since this actor was last let go. A short gap after a one-frame release means the game (or the player) re-gripped at once.
- `controller:` / `hands:` / `overlap Right/Left:` (at grip and release): the motion controller's hand-distance limit (`MaxHandDistanceInGrip`, `bCanUseDistanceHandLimits`, `LastGripRootLocation`), the player's hand flags (`RightHandStick`, `RGripPressed`, `HandPoseRight`) and each hand's overlap grip target. Compare one-frame releases (`after 0.0xs`, drift 0) with grips that held.
- `arm switch on: cvar=... armLength=...` / `arm switch off: ...`: the console variable `cm.EnableArmLengthSettings` around a door or drawer hold. `cvar=true` at grip means the game's reach check is off; the release `controller:` line should then show `bCanUseDistanceHandLimits=false`. `(restored)` means the game had changed the arm length setting during the hold and the mod put it back.
- `motion <class> | mesh ... | gap low= high= end=` (probeMotion): one movement from wake to sleep, then its samples as `time:gap` (drawers, cm) or `time:gap/swing` (doors, degrees). `[wake]`, `[grip]`, `[release]` and `[sleep]` mark events. Gap 0 is closed. A rebound is the gap falling to about 0 and rising again; a door jumping about 5 degrees in one sample is the game's `CheckRotation`.
- In a `motion` trace, `[slow]` and `[glide]` are the magnet setting a speed (shove slowed before it hits; eased shut), `[shut]` is it putting a closed one to sleep, `[blocked]` is it giving up.
- `constraint <class>`: live limit settings, once per class.
- `step poses <class>` (probePoses): whether the actor and its mesh have a hand pose. The pose struct itself (`GetHandsPoseForObject`) is never read: it crashed the game (run 2).
