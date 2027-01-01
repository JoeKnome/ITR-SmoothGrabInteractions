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
eq(cfg.magnetShut, true, "magnet on by default")
local f = assert(io.open(cfgPath, "rb")); local written = f:read("a"); f:close()
eq(written, CS.DEFAULT_TEXT, "default text on disk")
cfg = CS.load()
eq(cfg.status, "loaded", "second load reads it"); eq(#cfg.warnings, 0, "still no warnings")

cfg = loadText("gripHold = 0\r\npullStrength = 2.5\r\ngrabReach = 1\r\ndebugLogs = true\r\nprobe = yes\r\nprobePoses = on\r\nprobeMotion = 1\r\n")
eq(cfg.gripHold, 0, "hold 0"); eq(cfg.pullStrength, 2.5, "pull decimal"); eq(cfg.grabReach, 1, "reach 1")
assert(cfg.debugLogs and cfg.probe and cfg.probePoses and cfg.probeMotion, "dev flags")
eq(#cfg.warnings, 0, "good config has no warnings")
local mult = CS.multipliers(cfg)
eq(mult.hold, 0, "multipliers hold"); eq(mult.pull, 2.5, "multipliers pull"); eq(mult.reach, 1, "multipliers reach")

for _, off in ipairs({ "off", "false", "no", "0" }) do
    eq(loadText("magnetShut = " .. off .. "\n").magnetShut, false, "magnet " .. off)
end
for _, on in ipairs({ "true", "on", "yes", "1", "On" }) do
    cfg = loadText("magnetShut = " .. on .. "\n")
    assert(cfg.magnetShut and #cfg.warnings == 0, "magnet " .. on)
end
eq(loadText("gripHold = 2\n").magnetShut, true, "config.ini from before magnetShut: on")
eq(loadText("magnetShut =\n").magnetShut, true, "magnet empty: on")
cfg = loadText("magnetShut = maybe\n")
assert(cfg.magnetShut == true and warned(cfg, "maybe"), "bad magnetShut warns and stays on")
assert(warned(cfg, "not true or false; using true"), "warning names the standard values")

--- What config.ini holds now.
--- @return string
local function onDisk()
    local h = assert(io.open(cfgPath, "rb")); local t = h:read("a"); h:close()
    return t
end
-- Settings that an older config.ini lacks are added; the rest stays as it was.
local V100 = table.concat({
    "; Smooth Grab Interactions settings",
    "; Change a number, save, then restart the game (or UE4SS mods).",
    "; 1 = the game's normal behavior. Bigger numbers = easier.", "",
    "; gripHold: how far your hand can move away from a drawer or door handle",
    "gripHold = 7", "", "pullStrength = 1.5", "", "grabReach = 3", "",
}, "\r\n")
cfg = loadText(V100)
eq(table.concat(cfg.added, ","), "magnetShut", "1.0.0 file: only magnetShut added")
eq(#cfg.warnings, 0, "1.0.0 file: no warnings")
assert(cfg.gripHold == 7 and cfg.pullStrength == 1.5 and cfg.grabReach == 3 and cfg.magnetShut, "1.0.0 file: values kept")
local upgraded = onDisk()
eq(upgraded:sub(1, #V100), V100, "1.0.0 file: existing text untouched")
assert(upgraded:find("\r\n\r\n; magnetShut:", 1, true) and upgraded:find("\r\nmagnetShut = true\r\n$"), "setting added with its comment")
assert(not upgraded:gsub("\r\n", ""):find("[\r\n]"), "one kind of line ending")
for _, flag in ipairs({ "probe", "debugLogs" }) do
    assert(not upgraded:find(flag, 1, true), "dev flag not added: " .. flag)
end
cfg = CS.load()
eq(#cfg.added, 0, "second load adds nothing"); eq(onDisk(), upgraded, "second load leaves the file alone")
assert(cfg.gripHold == 7 and cfg.magnetShut and #cfg.warnings == 0, "second load reads the same")
loadText("; mine\nMAGNETSHUT = off\ngripHold = 5")
assert(onDisk():find("; mine\nMAGNETSHUT = off\ngripHold = 5\n\n; pullStrength:", 1, true) == 1, "no newline at the end, LF file")
cfg = CS.load()
assert(cfg.gripHold == 5 and cfg.magnetShut == false and cfg.pullStrength == 4 and #cfg.warnings == 0, "player values win, any letter case")
cfg = loadText("")
eq(#cfg.added, 4, "empty file gets every setting"); eq(#CS.load().warnings, 0, "and reads back clean")
cfg = loadText("magnetShut off\n")
eq(table.concat(cfg.added, ","), "gripHold,pullStrength,grabReach", "a setting on an unreadable line isn't added")
cfg = loadText("; magnetShut = off\n")
eq(#cfg.added, 4, "a commented-out setting is missing")
local utf16 = "\255\254g\0r\0i\0p\0"
loadText(utf16)
eq(onDisk(), utf16, "UTF-16 file left alone")
-- Read-only file: defaults, no error, no nagging.
local realOpen = io.open
--- Stand-in for io.open that refuses to append.
--- @param path string
--- @param mode string|nil
--- @return file*|nil
--- @return string|nil
io.open = function(path, mode)
    if mode == "ab" then return nil, "Permission denied" end
    return realOpen(path, mode)
end
cfg = loadText("gripHold = 5\n")
io.open = realOpen
assert(cfg.gripHold == 5 and cfg.magnetShut and #cfg.added == 0 and #cfg.warnings == 0, "read-only file")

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
-- Movement recorder.
local MotionTrace = require("motion_trace")
eq(MotionTrace.angleDelta(-179, 179), 2, "angle wraps past 180")
eq(MotionTrace.angleDelta(10, 30), -20, "angle keeps its sign")
local trace = MotionTrace.new()
eq(trace:range(), 0, "empty trace has no range")
trace:add(0, 10, nil, "wake")
trace:add(0.1, 10.01, nil, nil)
eq(#trace.samples, 1, "unchanged gap skipped")
trace:add(0.2, 2, nil, nil)
trace:add(0.2, 2, nil, "sleep")
eq(trace:range(), 8, "range")
eq(table.concat(trace:lines(), "|"), "[wake]0.000:10.00 0.200:2.00 [sleep]0.200:2.00", "trace text")
for i = 1, 1000 do trace:add(i, i, nil, nil) end
assert(#trace.samples <= 900 and trace.dropped > 0, "long trace drops its oldest samples")
eq(trace.samples[#trace.samples].t, 1000, "newest sample kept")

-- Magnet rule, against a small model of the game's physics: damping, a bounce
-- when it hits closed above a speed (run 9), speeds set by the rule that only
-- count from the next frame on, and furniture that pushes an awake door back
-- out near closed (run 10).
local MagnetRule = require("magnet_rule")
local BOUNCE_ABOVE = { door = 300, drawer = 200 }
local DAMPING = 5
--- Simulate a door or drawer nobody holds.
--- @param kind "door"|"drawer"
--- @param magnetOn boolean
--- @param gap number starting gap
--- @param speed number starting closing speed
--- @param hz number frame rate
--- @param opts { letGo: boolean|nil, wall: number|nil, eject: number|nil, wakeAt: number|nil }|nil letGo: held until the start; wall: something blocks it at this gap; eject: outward acceleration within 2 of closed; wakeAt: something wakes it this long after it was put to sleep
--- @return number gap after 3 seconds
--- @return integer writes speeds set by the rule
--- @return boolean asleep whether the rule put it to sleep
local function simulate(kind, magnetOn, gap, speed, hz, opts)
    opts = opts or {}
    local rule = magnetOn and MagnetRule.new(kind)
    local dt, writes, asleep, slept = 1 / hz, 0, false, 0
    if rule then rule:step(gap + speed * dt, dt, opts.letGo == true) end
    for _ = 1, 3 * hz do
        local set, why
        if rule and not asleep then
            set, why = rule:step(gap, dt, false)
            if set then writes = writes + 1 end
            if why == "shut" then asleep, speed, slept = true, 0, 0 end
        end
        if asleep then
            slept = slept + dt
            if opts.wakeAt and slept >= opts.wakeAt then
                opts.wakeAt, asleep = nil, false
                rule = MagnetRule.new(kind)
                rule:guard(MagnetRule.GUARD_SECONDS - slept)
            end
        else
            speed = speed * (1 - DAMPING * dt)
            if opts.eject and gap < 2 then speed = speed - opts.eject * dt end
            gap = gap - speed * dt
            if opts.wall and gap < opts.wall then gap = opts.wall; speed = 0 end
            if gap <= 0 then
                gap = 0
                speed = speed > BOUNCE_ABOVE[kind] and -0.3 * speed or 0
            end
            speed = set or speed
        end
    end
    return gap, writes, asleep
end
--- Assert that it ended shut and asleep.
--- @param kind "door"|"drawer"
--- @param gap number starting gap
--- @param speed number starting closing speed
--- @param hz number frame rate
--- @param opts table|nil see simulate
--- @param what string
--- @return nil
local function assertShut(kind, gap, speed, hz, opts, what)
    local at, _, asleep = simulate(kind, true, gap, speed, hz, opts)
    assert(at <= MagnetRule.LIMITS[kind].done and asleep, ("%s at %d Hz: gap %.2f asleep=%s"):format(what, hz, at, tostring(asleep)))
end
for _, hz in ipairs({ 45, 72, 90, 120, 144 }) do
    local at = " at " .. hz .. " Hz"
    assert(simulate("door", false, 60, 900, hz) > 10, "model: a shoved door bounces open without the magnet" .. at)
    assert(simulate("door", false, 0, 0, hz, { eject = 1000 }) > 5, "model: a door pushed out by its furniture opens" .. at)
    assertShut("door", 60, 900, hz, nil, "shoved door")
    assertShut("drawer", 20, 450, hz, nil, "shoved drawer")
    assertShut("door", 60, 900, hz, { eject = 1000 }, "shoved door that is pushed back out")
    assertShut("door", 4.5, 0, hz, { letGo = true }, "door let go nearly shut")
    assertShut("door", 0, 0, hz, { letGo = true, eject = 1000 }, "door let go at closed that is pushed back out")
    assertShut("door", 60, 900, hz, { eject = 1000, wakeAt = 0.3 }, "door touched again right after it shut")
    assertShut("drawer", 2.3, 0, hz, { letGo = true }, "drawer let go nearly shut")
    assert(simulate("door", true, 6, 0, hz, { letGo = true }) > 5.9, "door let go ajar stays" .. at)
    assert(simulate("drawer", true, 3, 0, hz, { letGo = true }) > 2.9, "drawer let go ajar stays" .. at)
    assert(simulate("door", true, 2, 0, hz) > 1.9, "resting ajar and untouched stays" .. at)
    assert(simulate("door", true, 0.5, -60, hz) > 5, "pushed open from shut is not fought" .. at)
    assert(simulate("door", true, 2, -200, hz, { letGo = true }) > 10, "flung open is not fought" .. at)
    local gap, writes, asleep = simulate("drawer", true, 1.4, 0, hz, { letGo = true, wall = 1 })
    assert(gap >= 1 and writes <= 0.7 * hz and not asleep, "blocked drawer gives up" .. at)
    gap, writes, asleep = simulate("door", true, 3, 0, hz, { letGo = true, wall = 0.8 })
    assert(gap == 0.8 and asleep, "door that can't get quite to closed rests there" .. at)
end
local guarded = MagnetRule.new("door")
guarded:guard(1)
guarded:step(0.1, 0.01, true)
guarded:step(0.1, 0.01, false)
eq(guarded.guarding, 0, "a grip ends the guard")
local heldRule = MagnetRule.new("door")
heldRule:step(10, 0.01, true)
eq(heldRule:step(1, 0.01, true), nil, "never acts while held")

print("PASS: tuning + targets + ini + config_store + util + motion_trace + magnet_rule")
