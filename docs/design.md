# Smooth Grab Interactions — design

Status: **v0.1.0 written, not yet run in game** (2026-12-21). Spec: `docs/superpowers/specs/2026-12-21-smooth-grab-interactions.md`. Plan: `docs/superpowers/plans/2026-12-21-smooth-grab-interactions.md`.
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
- `probe.lua` (dev only, `probe = true`): describes each class once (class chain, own properties via `ForEachProperty`, grip settings, components with grip-like fields, mass and damping), reports furniture-like classes seen at spawn, logs every grip (grip info, the player's selected grip target, grab sphere radii) and release (hold time, hand drift `GripDistance`, door or drawer movement). With `probePoses = true` it also reads the hand-pose entry distance once per class (UFunction calls, last in the callback). Lines also go to `probe.log`, flushed per line.

Rejected or deferred:

| Option | Verdict |
| --- | --- |
| Pak overriding `BP_Door` / `BP_Box` / the hand-pose tables | Fallback only, for entry tolerance if Lua can't reach it. Conflicts with other paks touching the same assets, needs a matching UE 4.27 cook. |
| Bigger hand grab spheres | Global: changes how every item is picked up. Only if needed, and then only near furniture. |
| UE4SS C++ mod hooking the native grip selection | Much more work and fragility; not unless the Lua and pak routes fail. |
| `SetGripStiffnessAndDamping` on the controller at grip time | Needs the grip struct passed by reference (struct parameters as userdata fail on 3.0.1). Field writes before the grip do the same. |

## 4. Open questions for the first in-game run

1. Is the drawer `BP_Box_C`, and does it carry `VRGripInterfaceSettings` (or a grip component)? Which other furniture classes show up (`probe class ...` lines)?
2. Do the nested struct writes stick (`tuned ...` lines with no "did NOT stick")?
3. Does the tuned stiffness reach the grip (`grip ... info: Stiffness=` equals the tuned value)?
4. Is the grip drop caused by `ConstraintBreakDistance` (release `drift` close to `breakDistance` on unwanted drops)?
5. Is the door grip a slot grip (`bIsSlotGrip`, `IsSlotGrip`), and what is the pose's `MaxDistanceForGrip`?
6. Does it feel better: easier to grab, holds while pulling, opens with little effort? Any side effects (doors flinging, hands stuck)?

## 5. Probe results

None yet. The first batch of in-game checks is in the plan (Task 7).
