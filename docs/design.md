# Smooth Grab Interactions — design

Status: **1.1.1** (checked in game, runs 12 and 13) makes magnet shut work next to LootMap (§6). 1.1.0 added magnet shut. 1.0.0 released 2026-12-22 ([Nexus](https://www.nexusmods.com/intotheradiusvr/mods/617)), checked in game (runs 7 and 8). Grip tuning plus switching off the game's arm-length check while a handle is held (§3, run 6). Spec: `docs/superpowers/specs/2026-12-21-smooth-grab-interactions.md`. Plan: `docs/superpowers/plans/2026-12-21-smooth-grab-interactions.md`.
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
- Tuning (`tuning.lua`, pure): each field in `VRGripInterfaceSettings` is scaled by one of three player multipliers. `gripHold` (default 2 since v0.1.7, was 4; 0 = never lets go) scales `ConstraintBreakDistance`. `pullStrength` (default 4) scales `ConstraintStiffness` and `ConstraintDamping`. `grabReach` (default 2) scales `PrimarySlotRange`. Arm-length check (v0.1.6, `arm_limit.lua` + pure `arm_switch.lua`): from the first door or drawer grip until the last release the mod sets the console variable `cm.EnableArmLengthSettings` to 1 (`KismetSystemLibrary:ExecuteConsoleCommand`), which makes the player Blueprint skip its per-tick reach check (run 6). It saves the arm length setting at the first grip and restores it at the last release, and switches a stale variable off when the hooks attach. (v0.1.4/v0.1.5 raised `MaxHandDistanceInGrip` / `MaxHandDistance` instead; the game rewrites both every tick, so that never worked.) A registry keyed by actor address remembers what was written, so re-tuning never compounds; a write that doesn't read back is reported and forgotten.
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

### Run 3 (v0.1.2, 2026-12-22): no crash; better hold, off-angle entry still hard

Joey's report: grip poses are easier to enter at good angles, but off-angle handles (a knob on a low cabinet needs a palm-forward, upright hand) still need awkward wrist angles. Once attached, the grip holds through steep hand tilts and containers open easily. Some drawers still stick, which feels like the drawer catching in its frame (the grip held). Sometimes a container shot open without the hand attaching.

`probe.log` (120 grips, all right hand):

- **74 of 120 grips (62%) let go after one frame** (0.016-0.037 s), with drift 0 and no movement: 45 of 64 on doors, 29 of 56 on drawers. The rest held 0.02-6.7 s. Not the break distance (drift 0, limit 80). Grip IDs show runs of one-frame drops before a grip that held (e.g. 1-9 then 10 on the same door), so a failed-looking grab is often an attach plus an instant drop. One 0.02 s grip swung a door 11.9 degrees: the brief attach at 4x pull strength is the likely cause of containers shooting open.
- Stuck drawer example: held 5.58 s, moved about 2 cm with 4.7 drift. The grip held; the drawer didn't follow.
- `SelectedGripTargetRight/Left` is already cleared at `OnGrip` (empty on all 120), so it can't show the pose there.
- The pose check: the actor has a primary pose (`HaveHandsPoseForObject` true), its `StaticMesh` doesn't. Same for `BP_Box_C`.
- Probe error at BeginPlay: `GetMass` on the `Audio` component (not a primitive) ended the callback before tuning, so two actors went untuned. Fixed in v0.1.3: tuning runs before the probe describes a class, and `GetMass` is only called on mesh and shape components.

Type dumps (for the off-angle problem):

- `FPRHandPoseConditions` has only `MaxDistanceForGrip`: no angle condition in the pose data. Pose choice is native (`UPlayerHandsConfig:GetBestHandShiftForObjectByConditions(..., CurrentHandTransform, bUseArmLengthLimit, HandShoulderLocation, ...)`), so the hand angle may matter only through the arm-length limit.
- `UGripMotionControllerComponent` has `MaxHandDistanceInGrip`, `bCanUseDistanceHandLimits`, `LastGripRootLocation` and `OnGripOutOfRange`: a hand-distance limit that could drop a posed grip on the next tick when the pose puts the hand far from the controller. Prime suspect for the one-frame drop; v0.1.3 logs these at grip and release.
- No per-object pose opt-out (no `bUseHandPose`-style flag); poses are matched by actor tag or mesh path in the hand-pose data tables, which Lua can't edit. Stash lids use `UStorageDoorComponent : UPRVRGripSMComponent` (a grippable mesh component with its own angle tracking), not a grippable actor; climbing moves the player, not the object.

### Run 4 (v0.1.3, 2026-12-22): the one-frame drop is the arm-reach limit

Joey: 10 grabs on a cabinet door at sternum height (all held, even at strange angles), then 10 on a drawer at waist height (only attempts 5, 8 and 9 held, lined up on purpose; the rest didn't seem to attach). The thigh-high cabinet of run 3 failed the same way.

- All 10 door grips held 1.4-2.5 s. Drawer grips 5, 8 and 9 held; the other seven attached and were dropped 26-43 ms later with drift 0.
- `MaxHandDistanceInGrip` = 65.03 with `bCanUseDistanceHandLimits` true on every grip. The three drawer grips that held had the lowest `LastGripRootLocation` Z (912.9, 913.6, 914.3); all seven drops were higher (916.3-923.3). One fixed handle position about 60-70 cm below the root fits all 10: within 65.03 on the three that held, beyond it on the seven that dropped (1 cm margin; handle position not logged).
- So the hand angle isn't what fails: the pose places the hand on the handle, and when that is farther than 65 cm from the grip root (near the shoulder), the game drops the grip on the next tick. Low handles are the ones out of reach. The current poses can stay.
- `RGripPressed` is already false at the one-frame releases (cleared by the drop, or the button read as released; the height pattern favors the reach limit).
- Drawer `StaticMesh` linear damping is 5, doors 1: may be part of why drawers pull heavier.

Fix in v0.1.4: `armReach` (default 3) raises the gripping controller's `MaxHandDistanceInGrip` in the `OnGrip` post-hook and restores it on `OnGripRelease`. To confirm in game: low drawers attach every time, and the `controller:` line at release still shows the raised value (the game doesn't reset it mid-hold).

### Run 5 (v0.1.4, 2026-12-22): the raise was overwritten

Joey: 10 grabs on the same waist-high drawer (only attempt 9 held), 10 on a very low cabinet (5, 6 and 8 held, stooping). On many failed attempts the drawer lurched open into the wrist; a couple of cabinet doors popped open from hand contact.

- All 20 attempts fired `OnGrip`; 16 dropped after 28-46 ms, 4 held.
- The mod raised `MaxHandDistanceInGrip` 65.03 -> 195.1 in `OnGrip` every time, but at every release (read before the mod's restore) it was 65.03 again, on held grips too. The game rewrites it, most likely from the player's `MaxHandDistance` (`BP_PRPlayerCharacter_IKv4_C`, fed by the arm length setting: `USettingsManager:SetArmLength`, player `SetArmLength(hand)`). So v0.1.4 never took effect.
- The height pattern holds: held grips had the lowest grip root (drawer 909.7 vs 916.4-925.3; cabinet 66.7-75.9 vs 82.6-105.2). All 20 drawer grabs over runs 4 and 5 fit one handle point within the 65.03 limit (1 cm margin), the cabinet another (3.5 cm).
- `bCanUseDistanceHandLimits` stayed true. `RightHandStick` false throughout (hand stick is not involved).

v0.1.5 settles it in one session: every grip raises the player's `MaxHandDistance` and the controller's limit; with `probeArmModes` (dev) even grips also switch `bCanUseDistanceHandLimits` off. The release lines show which values the game rewrote. If mode B grips hold at low handles and mode A don't, the switch is the fix; if both hold, the player field is; if neither holds while the values stayed raised, the reach limit isn't the cause.

### Run 6 (v0.1.5, 2026-12-22) and the player Blueprint's code

Joey: no improvement in either mode; only stooped grabs held (drawer 7, 9, 10; cabinet only when stooping). 21 grips, 8 held (5/11 mode A, 3/10 mode B). Height still separates held from dropped perfectly. At every release the game had put all three values back (player 75.03, controller 65.03, switch true), even in mode B.

Read the code: `BP_PRPlayerCharacter_IKv4` extracted from `pakchunk0` and from Six Mag Pouches (which replaces it; the decoded logic of all 235 functions is identical) with repak, converted with `UAssetGUI tojson ... VER_UE4_27` (UAssetAPI decodes the Kismet bytecode). Scratch copy on Joey's PC: `_scratch\bp` (`original\*.txt`, `sixmag\*.txt` pseudocode). In `ReceiveTick` (`ExecuteUbergraph`, offsets 27773-29951), every tick:

```
limitsOn = NOT GetConsoleVariableBoolValue('cm.EnableArmLengthSettings')
Left/RightMotionController.bCanUseDistanceHandLimits = limitsOn
arm = SettingsManager.GetArmLength()
Left/RightMotionController.MaxHandDistanceInGrip = 60 + (arm - 50)   -- 65.03 at arm 55.03
self.MaxHandDistance = 70 + (arm - 50)                               -- 75.03
for each hand: item = GetOneHeldItem(hand)
  if item is a GrippableActor and item.GetPrimaryGripType(true) == 6
     and bCanUseDistanceHandLimits
     and Distance(hand IK transform, SKBody socket 'ik_root_for_grip_r/l') > MaxHandDistanceInGrip:
        GrabRight/GrabLeft(false)   -- let go
```

- That is the one-frame drop: grip type 6 (doors and drawers), first tick after the grab, limit rewritten just before the check. Writing the values from Lua can never win.
- Also gated by the switch: a block (30619-33995) that teleports the hand collider and the gripped actor (`K2_SetActorLocation`) when the hand is beyond `MaxHandDistance` from `upperarm_l/r`, and the `LastGripRootLocation` update (29992-30618).
- `SetArmLength(hand)`: with the variable on, saves the current hand-to-shoulder distance as the arm length setting. `InteractLeft`/`InteractRight` call `SetArmLength(0)`, so with the variable on, pressing interact would overwrite the setting; the mod restores it on release.
- Not involved: `CheckHandStickBreak` (pistol two-hand stick), `OnGripOutOfRange`, `GetGripDistance_BP` (not used here).
- Still native and unread: `GrabRight` and `GetBestHandShiftForObjectByConditions`, which is called with `bUseArmLengthLimit = true` and the shoulder: a far handle may still get a poor pose.

Fix in v0.1.6: the console variable is on while a door or drawer is held. To confirm in game: the `arm switch on: cvar=true` line (a shipping build might refuse the command), `bCanUseDistanceHandLimits=false` on the release `controller:` line, low handles held standing up, and the arm length setting unchanged afterwards.

### Run 7 (v0.1.6, 2026-12-22): the fix works

Joey: all grabs held on the waist-high drawer and the low cabinet, standing normally, at widely varied angles; the snap to the pose didn't feel odd and the grip held strongly. One drawer try at the start didn't attach (it never reached `OnGrip`, so it isn't in the log). Two issues: a small hitch between letting go and the hand detaching, and about 3 feet of stretch when walking away holding grip.

- 21 grips, all held. `arm switch on: cvar=true` on every grip, `bCanUseDistanceHandLimits=false` at every release, `cvar=false` after. Drawer grabs at grip-root Z 921.5-924.1, where nearly all dropped before. Arm length 55.03 at every grip, never restored (unchanged).
- Walk-away: both broke at drift 80.6 and 80.2 = the tuned `ConstraintBreakDistance` (20 x `gripHold` 4), grip still pressed. Normal releases had drift 5.5-11.6 (run 3 max 32.5).
- Release hitch: our `OnGripRelease` callback blocked the game thread about 49 ms (grip about 50 ms). Most of it was whole-game searches, about 16 ms each: `FindAllOf("SettingsManager")` and `FindFirstOf("PlayerController")` in `arm_limit.lua` on every grip and release (players too), and the probe's player lookup.

v0.1.7: lookups cached (`Util.cached`: found once, reused while valid, prefetched when the hooks attach); `gripHold` default 2 (40 cm, over 3x the largest normal release drift). Open: `ArmLimit.reset` runs once per session (at attach), so a level change while holding a handle could leave the variable on; BeginPlay can't be used to reset it because furniture streams in while a handle may be held.

### Run 8 (v0.1.7, 2026-12-22): works

Joey: "It all works great now" (no release hitch, quick pulls hold, walk-away breaks at the shorter distance).

v0.1.8 check (Joey): normal drawer and cabinet grabs work the same. The level-change case was not tested in game (no container is near enough to a level transition to hold one while leaving), so the prune path is covered only by `tests/test_hooks.lua`.

v0.1.8 (before merge): a level change while holding a handle destroys the controller, so its release never arrives and the console variable would stay on. `ArmSwitch:prune` forgets holders whose controller is no longer valid; it runs on every grip, release and furniture `BeginPlay`, and switches the variable off (restoring the arm length) when none is left.

## 6. Magnet shut (checked in game in v1.0.3, released in 1.1.0)

Goal: a door or drawer let go near closed, or shoved closed with an open hand, ends up shut instead of rebounding.

### What the game does (Blueprint bytecode, read as in run 6)

Source on Joey's PC: `_scratch\bp\furniture` (`BP_Box.txt`, `BP_Door.txt`, `BP_SpawnFurnitureBySockets.txt`, `defaults_*.txt`). No installed pak overrides these three assets.

- **There is no latch.** Both are free physics bodies on a constraint. Closed is one end of its travel: drawers `SetLinearXLimit(limited, 0.75 * bounds X)` with the reference position shifted by the same amount, doors `SetAngularSwing1Limit(limited, AngleLimit)` with the frame rotated by `AngleLimit`. Nothing detects or holds "closed"; the `IsClosed` variable in the bytecode is only the gate of a do-once node.
- `OnGripRelease` only changes collision with channel 2 (and, for doors, starts a one-shot 2 s `CheckRotation`). It doesn't touch velocity, so the body keeps whatever speed it had.
- On wake, a 0.5 s looping timer runs `DoCheck`. While not held it counts up, and on the 11th check (about 5.5 s) it puts the body to sleep wherever it is. The sleep event clears the timer. For drawers `DoCheck` also resets Z to its value at wake.
- **Doors have a likely rebound source: `CheckRotation`** (3574-4680). With `s = GetCurrentSwing1() + SwingOffset (1)`, when `abs(s) > AngleLimit + 1` it teleports the door's yaw by `abs(s) - AngleLimit + 5` degrees. Closed is at one end of the limit, so a tiny overshoot at one end (about 2 degrees at the other) is enough to trigger it. It is presumably meant to turn the door back inside its limits, which at the closed end would pop it about 5 degrees open; the direction is not confirmed. It runs from `DoCheck` (every 0.5 s unless held and moving), 2 s after release, on the sleep event and on game save. Drawers have no equivalent.
- Damping: drawers linear 5, doors linear 1 and angular 5. Collision profile `Drawer`, CCD on. No drives are stored on the constraints.
- **Closed pose is known per actor:** `ConstructMesh` spawns each one as a child actor at its furniture socket, so `actor:GetParentComponent()` (a `UChildActorComponent`) sits at the closed transform. Saved or random openings are applied to the actor afterwards. A drawer's gap is its distance from that component, a door's is the yaw difference.
- `SaveMeshTransforms` saves each actor's transform, so a drawer that is really shut should also load shut.

Not established: how much of the door rebound is `CheckRotation`, and what causes the drawer rebound (the constraint limit, contact with the cabinet frame, or contents pushing back). The assets store no constraint restitution and no `bDisableCollision`, and native defaults were not read. Which body the open hand pushes with is also unknown. The proposal doesn't depend on either.

### Options

| Option | Verdict |
| --- | --- |
| Close on release only (`OnGripRelease`) | Cheap, no polling, but does nothing for open-hand shoves. |
| Hook `DoCheck` | Covers shoves with no extra polling, but it runs every 0.5 s: a rebound can be over before it's seen. |
| **Watch awake containers each frame, and act on release** | **Proposed.** Catches the closing motion before the rebound. Needs a per-frame hook, which returns at once when nothing is awake. |
| Spring (constraint drive) toward closed | Rejected: a drive pulls over the whole travel, so open doors would creep shut. |
| Zero bounce / more damping only | Rejected as the main fix: cause unproven, and damping makes them heavier to pull. |
| Pak edit of `BP_Door` / `BP_Box` | Rejected: conflicts with other paks, not needed. |

### First proposal (replaced by the spec after run 9)

Current behavior: `docs/superpowers/specs/2026-12-22-magnet-shut-design.md`.

- Joey (2026-12-22): the behavior is right, but 8 cm / 12 degrees sound too wide, so tune them down from the logged data. Catching a shove must not add jank or cost performance.
- Trigger, only when not held, not `Locked`, not broken, and inside the close zone (start: 8 cm for drawers, 12 degrees for doors): (a) released there, unless it is moving open quickly; or (b) moving toward closed.
- Action: set a gentle velocity toward closed; within about 1 cm / 1 degree, set the closed transform (doors: about 1 degree inside the limit, because putting the body to sleep runs `CheckRotation`, which must not trigger), zero the velocity and `PutRigidBodyToSleep` (the game's own calls for the last two kinds of step). Give up after about 0.6 s if something blocks it, so contents aren't forced through.
- Opening is unaffected: `OnGrip` already wakes the body, and pushing open never moves toward closed. Containers that spawn ajar stay ajar until touched.
- Watch list: add on the StaticMesh wake event, remove on sleep. Per-frame source: post-hook on the player Blueprint's `ReceiveTick`.
- Setting: one `magnetShut` strength in `config.ini`, 0 = off.

### To prove in game before building it all

1. The wake event and player `ReceiveTick` hooks attach and fire without a crash or a frame-time cost.
2. `GetParentComponent()` gives the closed pose (gap about 0 when shut).
3. The storage furniture in the player base uses `BP_Box_C` / `BP_Door_C`.
4. Gap and speed per frame during a rebound, to set the zones and see the cause; for doors also the swing before and after each `CheckRotation`.
5. Setting velocity and transform (struct parameters as Lua tables) works on these bodies, and stored items stay put.

### Logging build (v1.0.1, not released)

`motion_probe.lua` (since v1.0.2 part of `motion.lua`; dev flags `probe` + `probeMotion`) covers items 1, 2, 3 and 4 above, read-only. Per wake it writes a `motion` line and a per-frame trace to `probe.log` when the actor goes to sleep. Item 5 needs writes, so it waits for the first magnet build.

### Run 9 (v1.0.1, 2026-12-22): why doors bounce

Joey, in the base: gentle releases when it looked shut; one shoved cabinet door bounced right open; one shoved drawer stayed shut (others have bounced before). Logs: `_scratch\magnet-run9` on Joey's PC.

- All motion hooks attached, no crash, no Lua errors. The base's nightstand door is `BP_Door_C` and its desk drawer `BP_Box_C`. The closed pose is right: gap 0.00 degrees (door) and 0.13 cm (drawer) at rest.
- **Door shove:** hit closed at about 575 degrees/s and left at about 150 to 200, about 10 degrees open 56 ms later, ending at 86. A plain physics bounce. No `CheckRotation` jump appears in the trace, so it isn't the cause on this door.
- **Drawer shove:** started at about 300 cm/s, slowed by its damping to about 100 cm/s at closed, and stayed.
- Both fit the game's `BounceThresholdVelocity` of 200 cm/s (at a door's edge 575 degrees/s is roughly 350 cm/s): contacts slower than that don't bounce. So drawers should bounce when shoved harder or from less far open. Live constraint values: restitution 0, not soft, `bDisableCollision` false, so the bounce comes from contact with the furniture. Inferred, not proven; the magnet build tests it.
- Releases: door at 0.51 degrees, drawer at 0.13 cm. Both settled shut without help.
- **`CheckRotation` on the other door hand:** this door (`IsRight` true) rests shut at swing -60.02, well inside the check. A door that closes at the positive end would rest at +60.02, which with `SwingOffset` 1 is past the limit of 61, and would be turned about 6 degrees. Not seen yet (no such door tested). v1.0.2 sets `SwingOffset` to 0, which gives both ends the same 1 degree margin.
- **Cost:** 0.04 to 0.09 ms per frame while one is moving, trace included, at about 7 ms frames. Nothing is sampled when nothing moves.

### Run 10 (v1.0.2, 2026-12-24): one door jitters and pops open

Joey: the first cabinet's door closed, jittered and popped back open; the second cabinet and the drawer worked every time; the latch could reach a bit wider on a gentle release. Logs: `_scratch\magnet-run10` on Joey's PC. No Lua errors, 0.02 to 0.06 ms per frame with tracing.

- **The jittering door** (`SM_Furniture_Office_Table_door_01_a`) reached 0.04 degrees, then was pushed out again within about 50 ms, every time. The magnet pushed it back about 10 times in 0.6 s, which was the jitter. When it gave up, the door sped up to about 75 degrees/s within 2 degrees of closed, then coasted open. No jump in the trace, so not `CheckRotation`. So something near closed pushes this door out while it is awake, most likely its overlap with its own furniture; it only stays shut asleep.
- The other door (`SM_Furniture_Office_Bookcase_l_01_a`) and the drawer rest at closed without being pushed.
- A speed set in the player tick only shows in the next frame: one shove was slowed at 4 degrees but still landed at full speed and bounced 2.3 degrees.
- Drawer releases at 1.97 and 2.14 cm stayed open; door releases at 7.9 and 12 degrees too.

v1.0.3: puts it to sleep once closed, instead of pushing until it rests; slows a shove one frame earlier; zones 2.5 cm and 5 degrees. To confirm in game: that door stays shut, also when the shoving hand is still touching it.

### Run 11 (v1.0.3, 2026-12-30): works

Joey: everything worked and felt right, no strange forces: the desk door of run 10, a standalone drawer, the stacked drawers and a pair of double doors. Logs: `_scratch\magnet-run11` on Joey's PC. 106 movements, no Lua errors or failed hooks.

- The run 10 door (`SM_Furniture_Office_Table_door_01_a`) ended shut in every shove and near-closed release. When something woke a door right after it shut (6 movements), it went straight back to sleep.
- Left ajar stays ajar: doors at 6.2, 9.8 and 17 degrees, drawers at 5.7 and 20 cm.
- Cost with tracing on: 0.046 ms per frame on average while something moves. At most 3 were moving at once (limit 8).
- Harmless leftovers: one archive cabinet drawer rests at 0.62 cm, just outside the 0.5 cm limit, so the magnet nudges it for 0.6 s and gives up; it looks shut. Twice a hard shove drove the desk door past its frame (up to 48 degrees inward) before it came back and shut; the magnet only sets speeds up to 150 degrees/s, so that force came from the hand and the game's physics.

v1.1.0: `magnetShut` is on or off (Joey). It was a number that also scaled the zone. The latching limits are the ones tested here. Off is covered by `tests/test_magnet_off.lua`, not checked in game.

### 1.1.0 next to LootMap, and the 1.1.1 fix (2027-01-01)

Joey: 1.1.0 from Nexus didn't latch. Installed files matched the release, and the log showed the setting read as on and no errors.

- **Cause** (from the log and the source; run 12 supports it): UE4SS `c62ada0` keeps one entry per `RegisterHook` on a Blueprint function, but its dispatcher (`script_hook` / `find_function_hook_data` in `LuaMod.cpp`) runs only the first match. LootMap 2.0.1+ hooks the player's `ReceiveTick` and registered 23 s earlier, so the magnet's per-frame callback never ran. Run 11 passed because LootMap 2.0.1 didn't exist yet. Upstream fixed it later (UE4SS #1143).
- The LoadMap callbacks return after the first one too; the InitGameState callbacks run all.
- **Fix:** the frame clock is a hook on the native `SettingsManager:GetArmLength`. Native hooks are kept per mod. The player Blueprint calls it three times in every `ReceiveTick` (offsets 27982, 28185, 28388; same in Six Mag Pouches), so `GetFrameCount` limits the work to once per frame and `GetWorldDeltaSeconds` gives the frame time. Both are only called while something is being watched. The player no longer has to be searched for. Level changes are seen through `RegisterInitGameStatePostHook`.
- `tests/test_hooks.lua` now fakes the first-one-wins rule, with another mod already on the player's tick; 1.1.0 fails it.
- To confirm in game, with LootMap enabled: doors and drawers latch, `probe.log` has `frame clock runs`, and the cost line stays around run 11's.

### Run 12 (v1.1.1 test build with LootMap 2.1.0, 2027-01-01): latching works, the probe crashed the game

Joey: every step worked (shoves, near-closed releases, ajar stays ajar, LootMap's map and B button). Then the game crashed on grabbing a drawer. Logs and minidump: `_scratch\crash-1.1.1` on Joey's PC.

- **The fix works, which also supports the cause above:** with LootMap enabled, the shoved doors show `[slow]`, `[shut]` and `[sleep]` again and end at 0.06 and 0.17 degrees. Cost 0.09 to 0.11 ms per frame with tracing (run 11: 0.046).
- **Crash:** `EXCEPTION_ACCESS_VIOLATION` in a memory copy called by UE4SS. Both logs end at the probe's `overlap Right` line. `overlap Left` follows at once on every other grip, so it crashed reading the left hand's `OverlapGripLeft`. Most likely its `Object` still pointed at a destroyed object, which UE4SS reads while fetching the field, before a validity check is possible (inferred: the minidump has no symbols).
- **Only with `probe = true`.** Players don't have that; 1.0.0 and 1.1.0 contain the same probe code but never run it. The probe no longer reads `OverlapGrip*`, `SelectedGripTarget*` or the held objects; they answered runs 3 to 5 and nothing needs them now. `tests/test_hooks.lua` fails if they are read.
- To confirm in game: repeated drawer and door grabs, with the probe off as players have it, and no crash.

### Run 13 (v1.1.1, 992b6f5, probe off as players have it, 2027-01-01): works

Joey: "All tests look good" (about 10 drawers and 10 doors with both hands, shoves, LootMap enabled, no crash). The installed `config.ini` still said `magnetShut = on`. `magnetShut = false` is still only covered by `tests/test_magnet_off.lua`.
