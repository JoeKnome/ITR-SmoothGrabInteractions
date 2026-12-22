--[[
  Unit tests for the pure modules: tuning.lua, targets.lua, ini.lua and
  config_store.lua. No game needed.

  Usage: lua tests/test_pure.lua <src/scripts dir> <scratch config.ini path>
  Run by scripts/Test-Config.ps1 on Windows; works with any Lua 5.3/5.4.
]]

local scripts, cfgPath = arg[1], arg[2]
assert(scripts and cfgPath, "usage: lua test_pure.lua <scripts dir> <config path>")
package.path = scripts .. "/?.lua;" .. package.path
package.preload["paths"] = function()
    return { configFile = function() return cfgPath end, modRoot = function() return "." end }
end

--- Assert two values are equal (numbers within 1e-9).
--- @param got any actual value
--- @param want any expected value
--- @param msg string what is checked
--- @return nil
local function eq(got, want, msg)
    local same = got == want
    if type(got) == "number" and type(want) == "number" then
        same = math.abs(got - want) < 1e-9
    end
    assert(same, msg .. ": got " .. tostring(got) .. " want " .. tostring(want))
end

-- tuning: parse
local T = require("tuning")
eq(T.parseMultiplier("4", false), 4, "plain number")
eq(T.parseMultiplier("1.5", false), 1.5, "decimal")
eq(T.parseMultiplier("0", true), 0, "zero allowed for hold")
eq(T.parseMultiplier("0", false), nil, "zero refused for pull")
eq(T.parseMultiplier("-2", true), nil, "negative refused")
eq(T.parseMultiplier("four", true), nil, "word refused")
eq(T.parseMultiplier("inf", true), nil, "infinity refused")
eq(T.parseMultiplier("nan", true), nil, "nan refused")

-- tuning: target
local M = { hold = 4, pull = 3, reach = 2 }
eq(T.target(10, "hold", M), 40, "hold scales")
eq(T.target(0, "hold", M), 0, "hold 0 stays never-break")
eq(T.target(10, "hold", { hold = 0, pull = 1, reach = 1 }), 0, "hold multiplier 0 = never break")
eq(T.target(500, "pull", M), 1500, "pull scales")
eq(T.target(0, "pull", M), 0, "pull of 0 stays 0")
eq(T.target(5, "reach", M), 10, "reach scales")

-- tuning: describe
eq(T.describe({ hold = 4, pull = 4, reach = 2 }), "hold 4x, pull 4x, reach 2x", "describe")
eq(T.describe({ hold = 0, pull = 1.5, reach = 1 }), "hold never lets go, pull 1.5x, reach 1x", "describe never")

-- tuning: paths on plain tables
local actor = { VRGripInterfaceSettings = { ConstraintBreakDistance = 10, ConstraintStiffness = 1000,
    ConstraintDamping = 200, PrimarySlotRange = 5 } }
eq(T.readPath(actor, { "VRGripInterfaceSettings", "ConstraintStiffness" }), 1000, "readPath")
eq(T.readPath(actor, { "Missing", "X" }), nil, "readPath missing")
eq(T.readPath(nil, { "A" }), nil, "readPath on nil")
assert(T.writePath(actor, { "VRGripInterfaceSettings", "PrimarySlotRange" }, 7), "writePath ok")
eq(actor.VRGripInterfaceSettings.PrimarySlotRange, 7, "writePath wrote")
assert(not T.writePath(actor, { "Missing", "X" }, 1), "writePath fails on missing parent")

-- tuning: registry never compounds
local R = T.newRegistry(M)
local cur = { breakDistance = 10, stiffness = 1000, damping = 200, slotRange = 5 }
local w, o = R:plan("a", cur)
eq(w.breakDistance, 40, "plan hold"); eq(w.stiffness, 3000, "plan stiffness"); eq(w.damping, 600, "plan damping")
eq(w.slotRange, 10, "plan reach"); eq(o.stiffness, 1000, "originals kept")
w = R:plan("a", { breakDistance = 40, stiffness = 3000, damping = 600, slotRange = 10 })
eq(next(w), nil, "second plan with written values does nothing")
w = R:plan("a", { breakDistance = 10, stiffness = 1000, damping = 200, slotRange = 5 })
eq(w.stiffness, 3000, "values reset by the game: tuned again from them")
w = R:plan("b", { stiffness = 1000 })
eq(w.stiffness, 3000, "partial fields"); eq(w.breakDistance, nil, "unreadable field not written")
local R1 = T.newRegistry({ hold = 1, pull = 1, reach = 1 })
eq(next((R1:plan("c", cur))), nil, "all 1x: nothing to write")
R:forget("a")
eq(R:plan("a", { stiffness = 3000 }).stiffness, 9000, "after forget, current values are originals")

-- targets
local G = require("targets")
assert(G.isTarget("BP_Door_C") and G.isTarget("BP_Box_C"), "targets")
assert(not G.isTarget("BPA_Stash_C") and not G.isTarget(nil), "not targets")
assert(G.isCandidate("BP_Door_C"), "target is candidate")
assert(G.isCandidate("BP_Drawer_Kitchen_C"), "drawer is candidate")
assert(G.isCandidate("BP_Cabinet_C"), "cabinet is candidate")
assert(not G.isCandidate("BP_Stash_Small_C"), "stash never candidate")
assert(not G.isCandidate("BPA_AmmoBox_L_C"), "ammo box never candidate")
assert(not G.isCandidate("BP_Zombie_C"), "unrelated")
eq(G.classPath("BlueprintGeneratedClass /Game/ITR/BPs/BP_Door.BP_Door_C"), "/Game/ITR/BPs/BP_Door.BP_Door_C", "classPath")
eq(G.classPath(nil), nil, "classPath nil")

-- ini + config_store (needs a Log without UE4SS print side effects: print is fine)
local CS = require("config_store")

--- Write config text and load it.
--- @param text string|nil file contents (nil = delete the file)
--- @return ModConfig
local function loadText(text)
    os.remove(cfgPath)
    if text then
        local f = assert(io.open(cfgPath, "wb")); f:write(text); f:close()
    end
    return CS.load()
end

--- Whether any warning contains a fragment.
--- @param cfg ModConfig
--- @param fragment string
--- @return boolean
local function warned(cfg, fragment)
    for _, w2 in ipairs(cfg.warnings) do
        if w2:find(fragment, 1, true) then
            return true
        end
    end
    return false
end

local cfg = loadText(nil)
eq(cfg.status, "created", "first load writes the default file")
eq(#cfg.warnings, 0, "default file has no warnings")
eq(cfg.gripHold, 2, "default hold"); eq(cfg.pullStrength, 4, "default pull"); eq(cfg.grabReach, 2, "default reach")
local f = assert(io.open(cfgPath, "rb")); local written = f:read("a"); f:close()
eq(written, CS.DEFAULT_TEXT, "default text on disk")
cfg = CS.load()
eq(cfg.status, "loaded", "second load reads it"); eq(#cfg.warnings, 0, "still no warnings")

cfg = loadText("gripHold = 0\r\npullStrength = 2.5\r\ngrabReach = 1\r\ndebugLogs = true\r\nprobe = yes\r\nprobePoses = on\r\n")
eq(cfg.gripHold, 0, "hold 0"); eq(cfg.pullStrength, 2.5, "pull decimal"); eq(cfg.grabReach, 1, "reach 1")
assert(cfg.debugLogs and cfg.probe and cfg.probePoses, "dev flags")
eq(#cfg.warnings, 0, "good config has no warnings")
local mult = CS.multipliers(cfg)
eq(mult.hold, 0, "multipliers hold"); eq(mult.pull, 2.5, "multipliers pull"); eq(mult.reach, 1, "multipliers reach")

cfg = loadText("pullStrength = 0\n")
eq(cfg.pullStrength, 4, "pull 0 -> default"); assert(warned(cfg, "pullStrength"), "pull 0 warns")
cfg = loadText("grabReach = far\n")
eq(cfg.grabReach, 2, "word -> default"); assert(warned(cfg, "far"), "word warning names it")
cfg = loadText("gripHold = -1\n")
eq(cfg.gripHold, 2, "negative -> default"); assert(warned(cfg, "negative"), "negative warns")
cfg = loadText("gripHold =\n")
eq(cfg.gripHold, 2, "empty -> default"); eq(#cfg.warnings, 0, "empty is not a warning")
cfg = loadText("gripHod = 3\n")
assert(warned(cfg, "gripHod"), "unknown key warns")
cfg = loadText("probe = maybe\n")
assert(cfg.probe == false and warned(cfg, "maybe"), "bad boolean")
cfg = loadText("gripHold 5\n")
assert(warned(cfg, "line 1"), "malformed line warns with its number")
cfg = loadText("GRIPHOLD = 6 ; inline comment\n")
eq(cfg.gripHold, 6, "case-insensitive key, inline comment")

-- util: never call into a UObject that isn't valid. UE4SS 3.0.1 hands back a
-- wrapper for a null UObject pointer, and GetFName on it reads address 0x18 and
-- crashes the game (v0.1.0 crash on the first handle grip), so the pcall in
-- Util.try is no protection.
local U = require("util")
local realIsValid = U.isValid
--- Test stand-in: tables are objects, valid unless marked.
--- @param obj any
--- @return boolean
U.isValid = function(obj) return type(obj) == "table" and obj.__invalid ~= true end
local touched = false
--- Fake method that records it was called.
--- @return nil
local function touch() touched = true end
local nullObj = { __invalid = true, GetFName = touch, GetClass = touch, GetFullName = touch, GetAddress = touch }
eq(U.name(nullObj), "?", "name of a null object")
eq(U.className(nullObj), nil, "className of a null object")
eq(U.classFullName(nullObj), nil, "classFullName of a null object")
eq(U.key(nullObj), nil, "key of a null object")
eq(U.name(nil), "?", "name of nil")
assert(not touched, "no method was called on a null object")
U.isValid = realIsValid

os.remove(cfgPath)
print("PASS: tuning + targets + ini + config_store + util")
