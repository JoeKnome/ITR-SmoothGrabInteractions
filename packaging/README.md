# Smooth Grab Interactions

Makes drawer and cabinet door handles in Into the Radius easy to grab, hard to lose and easy to pull open. Low drawers and cabinets no longer slip out of your hand, and you can grab handles at almost any hand angle. Stash chests are unchanged, and your arm length setting is left as it is.

## Install

Needs UE4SS for ITR1. Install with Vortex, or copy the `SmoothGrabInteractions` folder into `IntoTheRadius\Content\Paks\LuaMods`.

## Settings

The mod creates `config.ini` in its folder the first time it loads. Change a number, save, then restart the game. 1 is the game's normal behavior; bigger is easier.

- `gripHold`: how far your hand can move from the handle before it lets go. Default 2. 0 means it never lets go until you release the grip button.
- `pullStrength`: how strongly your hand pulls the drawer or door. Default 4.
- `grabReach`: how close your hand has to be to the handle to grab it. Default 2.

Updates never overwrite your `config.ini`.
