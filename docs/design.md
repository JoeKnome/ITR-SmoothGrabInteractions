# Smooth Grab Interactions — design

Status: **v0.1.1, first in-game run crashed in the probe (fixed, to re-test)** (2026-12-22). Spec: `docs/superpowers/specs/2026-12-21-smooth-grab-interactions.md`. Plan: `docs/superpowers/plans/2026-12-21-smooth-grab-interactions.md`.
Scope: Into the Radius 1 (2.7, UE 4.27), UE4SS 3.0.1 Lua mod. Furniture drawers and cabinet doors (the "special pose" handle grabs). Stash chests are out of scope: their grip is already easy.

## 1. Goal

In vanilla, gripping a drawer or cabinet door handle needs the hand in just the right position and angle, and the grip drops as soon as the hand drifts while pulling. The mod should make it:

- easy to **enter** the grip pose,
- hard to **lose** the grip while pulling,
- **effortless** to pull the door or drawer open.

No assets replaced, so it works next to pak mods.

## 2. How the game builds these interactions (type dumps, 2026-12-21)

- Furniture is `BP_SpawnFurnitureBySockets_C`. It spawns its doors as `ABP_Door_C` (`InitializeDoor(Door)`) and, judging by `GetDoorComponents(doors: TArray<ABP_Door_C>, Boxes: TArray<ABP_Box_C>)`, its drawers as `ABP_Box_C`. `ABP_Box_C` isn't in the dump (not loaded when it was taken): **to confirm in game**.
- `ABP_Door_C : AGrippableActor` (VR Expansion Plugin). Own fields: `DoorConstraint` (`UPhysicsConstraintComponent`, the hinge), `StaticMesh`, `AngleLimit`, `ConstrainToActor`, `SwingOffset`, `Locked`, `Broken`, `IsRight`. Blueprint events `ReceiveBeginPlay`, `OnGrip`, `OnGripRelease`, `CheckRotation`, `GetOpen(Amount)`.
- `AGrippableActor.VRGripInterfaceSettings` (`FBPInterfaceProperties`):
  - `ConstraintBreakDistance`: hand-to-grip distance at which VR Expansion breaks the grip (0 = never). Prime suspect for "the grip lets go while I pull".
  - `ConstraintStiffness`, `ConstraintDamping`: strength of the physics grip pulling the object to the hand. Copied into `FBPActorGripInformation.Stiffness/Damping` when the grip starts.
  - `PrimarySlotRange`: how close the hand must be to a grip slot to get the snapped (slot) grip.
  - `AdvancedGripSettings.PhysicsSettings` (`bUsePhysicsSettings`, `LinearMaxForceCoefficient`, `AngularMaxForceCoefficient`, ...): only used when `bUsePhysicsSettings` is on.
- Grip entry is the player's native code: `APRPlayerCharacter:GetNearestOverlapObjectNative`, `UPRPlayerGripSystemComponent:PerformOverlapGrip`, the hands' `GrabSphereLeft/Right` and the selected `FGripOverlap` (`SelectedGripTargetRight/Left`: `IsSlotGrip`, `GeometryType`, `PoseNumer`, ...).
- Hand poses come from `UPlayerHandsConfig` data tables (`PrimaryHandPosesTable`, ...; rows `FPRHandPoseInfosPair`). Each pose has `HandPoseConditions.MaxDistanceForGrip`, a per-handle entry distance. `UPlayerHandsConfig:HaveHandsPoseForObject` / `GetHandsPoseForObject(PoseType, Object)` read them. UE4SS 3.0.1 has no DataTable API, so changing that distance from Lua is an open question (a Blutility `AddPoseInfoToTable` exists in the native module but would need a full struct built from Lua).
- Stash chests use `UStorageDoorComponent : UPRVRGripSMComponent` (`Stiffness`, `Damping`, `BreakDistance`): not touched.

## 3. Approach (v0.1.0)

UE4SS Lua, same template as Longer Oil Spray and Fine Detail View.

- `grip_hooks.lua` watches new actors (`NotifyOnNewObject("/Script/Engine.Actor")`). The first `BP_Door_C` or `BP_Box_C` queues an attach for that class, using the class path from the live object. A `FindFirstOf` at startup covers hot reload.
- Per class, post-hooks on `ReceiveBeginPlay` (tune the new actor), `OnGrip` (tune if BeginPlay was missed, then probe) and `OnGripRelease` (probe). On attach, every actor of the class already in the level is tuned (sweep).
- Tuning (`tuning.lua`, pure): each field in `VRGripInterfaceSettings` is scaled by one of three player multipliers. `gripHold` (default 4, 0 = never lets go) scales `ConstraintBreakDistance`. `pullStrength` (default 4) scales `ConstraintStiffness` and `ConstraintDamping`. `grabReach` (default 2) scales `PrimarySlotRange`. A registry keyed by actor address remembers what was written, so re-tuning never compounds; a write that doesn't read back is reported and forgotten.
- Writes are nested struct field writes (`actor.VRGripInterfaceSettings.ConstraintStiffness = v`), read back to verify.
- `probe.lua` (dev only, `probe = true`): describes each class once (class chain, own properties via `ForEachProperty`, grip settings, components with grip-like fields, mass and damping), reports furniture-like classes seen at spawn, logs every grip (grip info, the player's selected grip target, grab sphere radii) and release (hold time, hand drift `GripDistance`, door or drawer movement). With `probePoses = true` it also checks once per class whether the handle has a hand pose (`HaveHandsPoseForObject`, last in the callback). It never calls `GetHandsPoseForObject`, which crashed the game (run 2). Lines also go to `probe.log`, flushed per line.

Rejected or deferred:

| Option | Verdict |
| --- | --- |
| Pak overriding `BP_Door` / `BP_Box` / the hand-pose tables | Fallback only, for entry tolerance if Lua can't reach it. Conflicts with other paks touching the same assets, needs a matching UE 4.27 cook. |
| Bigger hand grab spheres | Global: changes how every item is picked up. Only if needed, and then only near furniture. |
| UE4SS C++ mod hooking the native grip selection | Much more work and fragility; not unless the Lua and pak routes fail. |
| `SetGripStiffnessAndDamping` on the controller at grip time | Needs the grip struct passed by reference (struct parameters as userdata fail on 3.0.1). Field writes before the grip do the same. |

## 4. Open questions for the first in-game run

1. ~~Is the drawer `BP_Box_C`?~~ Yes, with the same `VRGripInterfaceSettings` (run 1).
2. ~~Do the nested struct writes stick?~~ Yes (run 1).
3. ~~Does the tuned stiffness reach the grip?~~ Yes (run 1).
4. Is the grip drop caused by `ConstraintBreakDistance` (release `drift` close to `breakDistance` on unwanted drops)?
5. ~~Is the door grip a slot grip?~~ Yes (run 1). The door has a hand pose (run 2). Its `MaxDistanceForGrip` can't be read through `GetHandsPoseForObject` (crash, run 2); open.
6. Does it feel better: easier to grab, holds while pulling, opens with little effort? Any side effects (doors flinging, hands stuck)?

## 5. Probe results

### Run 1 (v0.1.0, 2026-12-22): hard crash on the first handle grip

Joey grabbed a cabinet door handle; the game crashed right after the probe's `grip` line.

- Crash report (`%LOCALAPPDATA%\IntoTheRadius\Saved\Crashes\UE4CC-Windows-D06EA07D...`): `EXCEPTION_ACCESS_VIOLATION reading address 0x0000000000000018`, inside UE4SS, called from the `OnGrip` hook dispatch. 0x18 is `NamePrivate` in `UObjectBase`, so something read the name of a null UObject.
- Cause: after the `grip` line, the probe logs the player's `SelectedGripTargetRight/Left`. The empty hand's target has a null `Object`; UE4SS 3.0.1 returns it as a userdata, and `Util.name` called `GetFName` on it without checking `IsValid`. That dereferences null and kills the game; `pcall` can't catch it. Fixed in v0.1.1: `Util.name`, `className`, `classFullName` and `key` check `IsValid` first, and the grab-sphere read checks the component. `tests/test_hooks.lua` now has an empty-hand case with a null object that fails on v0.1.0.
- Not involved: the tuning itself and the hand-pose step (the log never reached `step poses`).

What the run did answer:

- **Drawers are `BP_Box_C`** (`/Game/ITR/BPs/Items/Furniture/BP_Box.BP_Box_C`), cabinet doors `BP_Door_C` (`.../Furniture/BP_Door.BP_Door_C`). Both `: GrippableActor`, spawned as child actors of furniture prefabs (`Prefab_Furniture_*` : `BP_SpawnFurnitureBySockets_C`). `BP_Box_C` has `BoxConstraint`, `AngleLimit` 180, `InitLocation`; `BP_Door_C` has `DoorConstraint`, `AngleLimit` 60.
- **Vanilla grip settings, both classes:** `ConstraintBreakDistance` 20, `ConstraintStiffness` 500, `ConstraintDamping` 200, `PrimarySlotRange` 50, `SecondarySlotRange` 50, slot and free grip type 6, `bUsePhysicsSettings` false.
- **Nested struct writes stick** (20→80, 500→2000, 200→800, 50→100, read back) and **reach the grip**: the grip info showed `Stiffness=2000 Damping=800`.
- The door grip is a **slot grip** (`bIsSlotGrip=true`, collision type 6).
- All 6 hooks (3 per class) attached; furniture was tuned at BeginPlay.
- Another installed Lua mod, `PoseItemFree`, hooks `BPA_BaseItem_C:OnGripRelease` (items only, not furniture).

### Run 2 (v0.1.1, 2026-12-22): hard crash in the hand-pose step

Joey grabbed a cabinet door handle again; the game crashed on the first grab. No crash report was written this time.

- `probe.log` got past every v0.1.1 fix: the `grip` line, both `selected` lines (the empty hand logged as `object=?` without touching it), `grab spheres: right=6 left=6`, `step poses BP_Door_C`, `PlayerHandsConfig DA_PlayerHandsConfig`, `pose check actor`, `actor has primary pose: true`. It stops there.
- Cause: the next call, `UPlayerHandsConfig:GetHandsPoseForObject(0, actor)`, returns `FPRHandPoseInfosPair` (nested structs with maps and splines). UE4SS 3.0.1 crashes converting it. Fixed in v0.1.2: the probe only calls `HaveHandsPoseForObject` (safe, returned `true`). `tests/test_hooks.lua` fails if `GetHandsPoseForObject` is called.
- Answered: cabinet doors have a primary hand pose. Tuning wrote 20->80, 500->2000, 200->800, 50->100 on doors and drawers again.
