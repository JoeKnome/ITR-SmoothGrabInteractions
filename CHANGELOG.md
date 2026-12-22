# Changelog

All notable changes to Smooth Grab Interactions. Versions follow [semver](https://semver.org/).

## [Unreleased]

## [0.1.8] - 2026-12-22

- Changing levels while holding a drawer or door no longer leaves the game's arm-length check switched off.

## [0.1.7] - 2026-12-22

- Removed a short hitch when grabbing or letting go of a drawer or door.
- A drawer or door now lets go when your hand is about 40 cm away instead of 80 (`gripHold` default 2, was 4).

## [0.1.6] - 2026-12-22

- Low drawers and cabinets: your hand no longer lets go of a handle that is farther from your shoulder than your arm length setting. Your arm length setting is left as it was. The `armReach` setting from 0.1.4 is gone.

## [0.1.5] - 2026-12-22

- Second try at keeping low drawers and cabinets from letting go right after you grab them.

## [0.1.4] - 2026-12-22

- Low drawers and cabinets no longer let go right after you grab them. New setting `armReach` (default 3, 0 = no limit).

## [0.1.3] - 2026-12-22

- Fixed some drawers and doors not getting the easier grip when the dev probe is on.

## [0.1.2] - 2026-12-22

- Fixed a second game crash on the first drawer or door grab with the dev probe on.

## [0.1.1] - 2026-12-22

- Fixed a game crash on the first drawer or door grab with the dev probe on.

## [0.1.0] - 2026-12-21

- First development build, not released: makes furniture drawers and cabinet doors easier to grab, harder to lose and easier to pull, with three settings in `config.ini` (`gripHold`, `pullStrength`, `grabReach`). Includes a dev-only probe for the first in-game test.
