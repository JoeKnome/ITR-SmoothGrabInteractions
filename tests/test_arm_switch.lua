--[[
  Unit tests for arm_switch.lua (pure): when to turn the game's arm-length
  check off and back on as hands grab and let go of doors and drawers.

  Usage: lua tests/test_arm_switch.lua <src/scripts dir>
]]

local scripts = arg[1]
assert(scripts, "usage: lua test_arm_switch.lua <scripts dir>")
package.path = scripts .. "/?.lua;" .. package.path

local ArmSwitch = require("arm_switch")

local sw = ArmSwitch.new()
assert(sw:grip("R") == true, "first hand on: switch on")
assert(sw:grip("R") == false, "same hand again: no change")
assert(sw:grip("L") == false, "second hand: already on")
assert(sw:release("R") == false, "one hand still holds: stays on")
assert(sw:release("R") == false, "release twice: no change")
assert(sw:release("L") == true, "last hand off: switch off")
assert(sw:release("L") == false, "nothing held: no change")
assert(sw:isOn() == false, "off at the end")
assert(sw:grip("R") == true, "on again")
sw:reset()
assert(sw:isOn() == false and sw:release("R") == false, "reset forgets holders")
-- prune: holders whose controller no longer exists (a level change while
-- holding: the release never arrives).
sw = ArmSwitch.new()
assert(sw:grip("old") == true, "old hand on")
assert(sw:prune(function(k) return k ~= "old" end) == true, "pruning the last holder: switch off")
assert(sw:isOn() == false, "off after prune")
assert(sw:grip("new") == true, "new hand after a level change turns it on again")
assert(sw:release("new") == true, "and its release turns it off (no stale count)")
sw:grip("a"); sw:grip("b")
assert(sw:prune(function(k) return k == "a" end) == false, "one holder left: stays on")
assert(sw:release("a") == true, "remaining holder's release turns it off")
assert(sw:prune(function() return false end) == false, "pruning nothing held: no change")
print("PASS: arm_switch")
