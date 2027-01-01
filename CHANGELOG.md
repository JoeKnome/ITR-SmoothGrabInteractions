# Changelog

All notable changes to Smooth Grab Interactions. Versions follow semver and match `src/scripts/version.lua`. Each version's list is also its Nexus Mods changelog, so write entries for players.

## [Unreleased]

## [1.1.1] - 2027-01-01

- Fixed drawers and doors not latching shut when LootMap 2.0.1 or newer is also installed.
- magnetShut in config.ini now uses true and false. on and off still work, so you don't have to change anything.

## [1.1.0] - 2026-12-30

- Drawers and cabinet doors now latch: let go when they are almost closed and they close the rest of the way.
- Shoving a drawer or door shut with an open hand no longer makes it bounce back open.
- New setting magnetShut in SmoothGrabInteractions\config.ini, on by default. Set magnetShut = off to turn latching off and keep only the grabbing improvements.
- New settings are added to your existing config.ini automatically. Your own values stay as they are.

## [1.0.0] - 2026-12-22

- First release. Drawer and cabinet door handles are easy to grab at almost any hand angle, including low drawers and cabinets you used to have to crouch for.
- Once you have a handle, it stays in your hand while you pull, and drawers and doors open with little effort.
- Settings in SmoothGrabInteractions\config.ini: gripHold (how far your hand can move from the handle before it lets go), pullStrength (how strongly your hand pulls) and grabReach (how close your hand has to be to grab). 1 is the game's normal behavior; bigger is easier.
- Your arm length setting is not changed. Stash chests work as before.

## Development builds (not released)

### 1.0.3 - 2026-12-24

- Cabinet doors that touch their own frame no longer jitter and pop back open after closing.
- Drawers and doors latch from a little further open when you let go.

### 1.0.2 - 2026-12-22

- Drawers and doors that are almost closed ease shut, and no longer bounce back open when you shove them. New setting `magnetShut` (0 = off).

### 1.0.1 - 2026-12-22

- Logging-only test build: with the dev setting `probeMotion` on, records how doors and drawers move while closing. No change for players.

### 0.1.8 - 2026-12-22

- Changing levels while holding a drawer or door no longer leaves the game's arm-length check switched off.

### 0.1.7 - 2026-12-22

- Removed a short hitch when grabbing or letting go of a drawer or door.
- A drawer or door now lets go when your hand is about 40 cm away instead of 80 (`gripHold` default 2, was 4).

### 0.1.6 - 2026-12-22

- Low drawers and cabinets: your hand no longer lets go of a handle that is farther from your shoulder than your arm length setting. Your arm length setting is left as it was. The `armReach` setting from 0.1.4 is gone.

### 0.1.5 - 2026-12-22

- Second try at keeping low drawers and cabinets from letting go right after you grab them.

### 0.1.4 - 2026-12-22

- Low drawers and cabinets no longer let go right after you grab them. New setting `armReach` (default 3, 0 = no limit).

### 0.1.3 - 2026-12-22

- Fixed some drawers and doors not getting the easier grip when the dev probe is on.

### 0.1.2 - 2026-12-22

- Fixed a second game crash on the first drawer or door grab with the dev probe on.

### 0.1.1 - 2026-12-22

- Fixed a game crash on the first drawer or door grab with the dev probe on.

### 0.1.0 - 2026-12-21

- First development build, not released: makes furniture drawers and cabinet doors easier to grab, harder to lose and easier to pull, with three settings in `config.ini` (`gripHold`, `pullStrength`, `grabReach`). Includes a dev-only probe for the first in-game test.
