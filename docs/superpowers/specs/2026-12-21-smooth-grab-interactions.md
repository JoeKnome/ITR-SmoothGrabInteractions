# Smooth Grab Interactions — spec

Date: 2026-12-21. Agreed with Joey in the project thread.

## Problem

Drawer and cabinet door handles in Into the Radius 1 snap the hand into a set pose, but only when the hand is at just the right position and angle, and the grip drops as soon as the hand drifts while pulling. Players end up retrying or smacking the door open with physics.

## Requirements

1. Much easier to enter the handle grip.
2. Much harder to lose it while pulling.
3. No effort needed to pull a drawer or door open.
4. Furniture drawers and cabinet doors only (the special-pose grabs). Stash chests are not changed.
5. No replaced game assets if at all possible, so it works with pak mods.
6. Player settings in a `config.ini` written on first load, like Joey's other mods; three multipliers with 1 = vanilla.
7. Same repo layout, tooling, tests, release flow and logging rules as Longer Oil Spray and Fine Detail View.

## Decisions

- Repo `JoeKnome/ITR-SmoothGrabInteractions`, mod identifier `SmoothGrabInteractions`, name "Smooth Grab Interactions" (Joey, 2026-12-21).
- UE4SS Lua first. A pak only if the probe shows entry tolerance can't be reached from Lua.
- Settings: `gripHold` (default 4, 0 = never lets go), `pullStrength` (default 4), `grabReach` (default 2). Defaults to be tuned after the first in-game run.
- Manual VR checks are batched into one list for when Joey is at the VR PC.

## Out of scope

Stash chests, item grabs, building doors other than furniture `BP_Door_C` (they may share the class and get tuned too; to check in game), climbing.

## Success

In game: a door or drawer can be grabbed from a sloppy hand position, stays gripped through a careless pull, and opens with an easy pull. No new console lines in a normal session beyond the load line and config warnings.
