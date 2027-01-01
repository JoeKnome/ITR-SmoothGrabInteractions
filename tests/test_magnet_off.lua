--[[
  Checks that magnetShut = false means none of the closing code runs: no wake,
  sleep or frame clock hook, no search for the player, and no door is touched.
  The grip hooks are still registered.

  Usage: lua tests/test_magnet_off.lua <src/scripts dir>
]]

local scripts = arg[1]
assert(scripts, "usage: lua test_magnet_off.lua <scripts dir>")
package.path = scripts .. "/?.lua;" .. package.path
package.preload["paths"] = function()
    return { configFile = function() return "" end, modRoot = function() return "" end }
end

local hooks, searches = {}, 0
function RegisterHook(path) hooks[#hooks + 1] = path end
function FindFirstOf() searches = searches + 1 return nil end

local touched = false
--- A door that records any access.
local door = setmetatable({}, {
    __index = function() touched = true return nil end,
    __newindex = function() touched = true end,
})

local Motion = require("motion")
local PATH = "/Game/ITR/BPs/Furniture/BP_Door.BP_Door_C"
Motion.init({ magnetShut = false, probe = false, probeMotion = false })
Motion.attach("BP_Door_C", PATH)
Motion.onGrip(door, "BP_Door_C")
Motion.onRelease(door)
assert(#hooks == 0, "off: no hooks")
assert(searches == 0, "off: no search for the player")
assert(not touched, "off: door not touched")

-- The same calls do register hooks when it is on, so the checks above mean something.
Motion.init({ magnetShut = true, probe = false, probeMotion = false })
Motion.attach("BP_Door_C", PATH)
assert(#hooks == 3 and searches == 0, "on: wake, sleep and frame clock hooks")
Motion.attach("BP_Box_C", PATH:gsub("Door", "Box"))
assert(#hooks == 5, "second class: the frame clock is hooked once")

print("PASS: magnet off")
