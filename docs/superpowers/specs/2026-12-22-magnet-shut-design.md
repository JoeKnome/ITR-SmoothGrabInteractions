# Magnet shut — design

**Why:** drawers and cabinet doors have no latch and can bounce back open. Most annoying in the player base, where things are stored and should stay shut (Joey, 2026-12-22).

**Goals:** let go nearly shut and it closes; shove it with an open hand and it stays shut. **Anti-goals (Joey):** released ajar but "sucks shut as if haunted"; jank or a performance cost from detecting a shove; forcing a drawer through its contents.

**Approaches:** close on release only (no help for shoves); hook the game's 0.5 s `DoCheck` (too slow, run 9: the bounce was 10 degrees out within 60 ms); **look at moving, unheld ones each frame (chosen)**. Joey agreed to the behavior in chat, with smaller thresholds than the first 8 cm / 12 degrees.

**Behavior** (`magnet_rule.lua`, limits in `MagnetRule.LIMITS`):

- *Shove:* when it would hit closed within 2.5 frames faster than 100 cm/s (drawer) or 150 degrees/s (door), slow it to that. Below the game's bounce threshold it lands and stays. It was arriving anyway, so nothing is pulled from afar.
- *Nearly shut:* within 2.5 cm or 5 degrees, just let go or already moving shut: ease it shut at 20 cm/s or 40 degrees/s.
- After 2 frames within 0.3 cm or 0.4 degrees of closed it is put to sleep (`PutRigidBodyToSleep`), and again if something wakes it there within 1 s (not after a grip). An attempt gives up after 0.6 s; within 0.5 cm or 1 degree it is put to sleep there instead. Why: run 10, design.md section 6.
- Never while held, `Locked` or `Broken`; never when it's moving open; one that rests ajar is left alone.
- Only velocities and sleep are set. No teleports, so contents can still block it.
- Doors: `SwingOffset` set to 0 when first watched (design.md section 6).
- Setting `magnetShut`: true or false, default true; on/off still accepted (1.1.0 used those) (Joey, 2026-12-30: a way out if it misbehaves on someone's setup). False registers none of the wake, sleep and frame clock hooks and never touches a door or drawer; only the grip improvements run. A `config.ini` from 1.0.0 has no such line; the mod adds it on load.
