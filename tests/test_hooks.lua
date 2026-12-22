--[[
  Smoke test for grip_hooks.lua and probe.lua against a fake UE4SS: no game.
  Checks that the watcher attaches the hooks from a live actor's class path,
  that BeginPlay and the sweep tune grip settings once, and that the probe's
  grip and release lines run without Lua errors.

  Usage: lua tests/test_hooks.lua <src/scripts dir> <scratch dir>
]]

local scripts, scratch = arg[1], arg[2]
assert(scripts and scratch, "usage: lua test_hooks.lua <scripts dir> <scratch dir>")
package.path = scripts .. "/?.lua;" .. package.path
package.preload["paths"] = function()
    return { configFile = function() return scratch .. "/config.ini" end, modRoot = function() return scratch end }
end

-- Fake UObjects are tables; Util.isValid accepts them for this test only.
local Util = require("util")
--- Test stand-in for Util.isValid: any table not marked invalid.
--- @param obj any
--- @return boolean
Util.isValid = function(obj)
    return type(obj) == "table" and obj.__invalid ~= true
end

--- A fake FName / FString.
--- @param s string
--- @return table
local function fname(s)
    return { ToString = function() return s end }
end

--- A fake UClass.
--- @param short string class name
--- @param path string asset path
--- @param super table|nil super class
--- @return table
local function class(short, path, super)
    local cls = {}
    cls.GetFName = function() return fname(short) end
    cls.GetFullName = function() return "BlueprintGeneratedClass " .. path end
    cls.GetSuperStruct = function() return super end
    cls.ForEachProperty = function(_, fn)
        fn({ GetFName = function() return fname("AngleLimit") end, GetClass = function() return { GetFName = function() return fname("FloatProperty") end } end })
        fn({ GetFName = function() return fname("StaticMesh") end, GetClass = function() return { GetFName = function() return fname("ObjectProperty") end } end })
        fn({ GetFName = function() return fname("Audio") end, GetClass = function() return { GetFName = function() return fname("ObjectProperty") end } end })
    end
    return cls
end

local actorClass = class("Actor", "/Script/Engine.Actor", nil)
local doorClass = class("BP_Door_C", "/Game/ITR/BPs/Furniture/BP_Door.BP_Door_C", actorClass)
local meshClass = class("StaticMeshComponent", "/Script/Engine.StaticMeshComponent", nil)

local audioClass = class("AudioComponent", "/Script/Engine.AudioComponent", nil)

-- Functions called on a component class that doesn't have them. On UE4SS
-- 3.0.1 that ends the whole callback ("UObject instance is nullptr"), which
-- in run 3 stopped two actors from being tuned.
local missingCalls = {}
--- A fake AudioComponent: any field it doesn't have is a missing function.
--- @return table
local function audio()
    return setmetatable({ GetClass = function() return audioClass end }, {
        __index = function(_, k)
            -- Property reads of missing fields just come back nil; calls fail.
            if k:match("^Get") or k:match("^K2_") then
                table.insert(missingCalls, k)
                return function() error("UObject instance is nullptr") end
            end
            return nil
        end,
    })
end

local nextAddr = 1000
--- A fake door actor with VR grip settings.
--- @return table
local function door()
    nextAddr = nextAddr + 1
    local addr = nextAddr
    local mesh = { GetClass = function() return meshClass end, GetMass = function() return 12 end,
        RelativeLocation = { X = 0, Y = 0, Z = 0 }, RelativeRotation = { Pitch = 0, Yaw = 0, Roll = 0 },
        BodyInstance = { LinearDamping = 0.01, AngularDamping = 0 } }
    return {
        AngleLimit = 90, StaticMesh = mesh, Audio = audio(),
        VRGripInterfaceSettings = { ConstraintBreakDistance = 10, ConstraintStiffness = 1500, ConstraintDamping = 200,
            PrimarySlotRange = 5, AdvancedGripSettings = { GripPriority = 1, PhysicsSettings = { bUsePhysicsSettings = false } } },
        GetClass = function() return doorClass end,
        GetFName = function() return fname("BP_Door_C_" .. addr) end,
        GetFullName = function() return "BP_Door_C /Game/Maps/L.L:PersistentLevel.BP_Door_C_" .. addr end,
        GetAddress = function() return addr end,
        GetGameTimeSinceCreation = function() return addr end,
    }
end

-- A null UObject as UE4SS 3.0.1 returns it for an empty object field: any
-- method call or property read on it crashes the real game, so here it
-- records that it was touched.
local nullTouched = {}
local nullObj = setmetatable({ __invalid = true }, {
    __index = function(_, k)
        table.insert(nullTouched, k)
        return function() end
    end,
})

-- The player, with the left hand empty (its grip target holds a null object).
local player = {
    SelectedGripTargetRight = { Object = nil, IsSlotGrip = true, GeometryType = 0, PoseNumer = 0 },
    SelectedGripTargetLeft = { Object = nullObj, OverlapedPrimitive = nullObj, TriggerPrimitive = nullObj, IsSlotGrip = false },
    GrabSphereRight = { SphereRadius = 8 },
    GrabSphereLeft = nullObj,
    OverlapGripRight = { Object = nil, IsSlotGrip = true, GeometryType = 0, PoseNumer = 2 },
    OverlapGripLeft = { Object = nullObj, IsSlotGrip = false },
    RightHandStick = false, RGripPressed = true, HandPoseRight = 20,
    ObjectInLeftHand = nullObj,
}

-- The console variable and the settings the arm-length switch uses.
local cvarOn = false
local commands = {}
local ksl = {
    ExecuteConsoleCommand = function(_, ctx, cmd, pc)
        assert(type(ctx) == "table" and not ctx.__invalid, "console command needs a valid world context")
        assert(type(cmd) == "string", "command is a Lua string")
        table.insert(commands, cmd)
        local v = cmd:match("^cm%.EnableArmLengthSettings (%d)$")
        if v then cvarOn = v == "1" end
    end,
    GetConsoleVariableBoolValue = function(_, name)
        assert(name == "cm.EnableArmLengthSettings", "cvar name")
        return cvarOn
    end,
}
local settings = { arm = 55.03,
    GetFullName = function() return "SettingsManager /Engine/Transient.SettingsManager_0" end }
settings.GetArmLength = function(self) return self.arm end
settings.SetArmLength = function(self, v) self.arm = v end
local playerController = { GetFName = function() return fname("PC") end }
function StaticFindObject(path)
    if path == "/Script/Engine.Default__KismetSystemLibrary" then return ksl end
    return nil
end

-- Fake UE4SS globals.
local watchers, hooks, delayed, levelDoors = {}, {}, {}, {}
function NotifyOnNewObject(cls, fn) watchers[cls] = fn end
function RegisterHook(path, fn) hooks[path] = fn end
function ExecuteWithDelay(_, fn) table.insert(delayed, fn) end
function ExecuteInGameThread(fn) fn() end
-- Whole-game object searches cost ~16 ms each in game (run 7): count them.
local searches = {}
function FindFirstOf(name)
    searches[name] = (searches[name] or 0) + 1
    if name == "BP_Door_C" then return levelDoors[1] end
    if name == "BP_PRPlayerCharacter_IKv4_C" then return player end
    if name == "PlayerController" then return playerController end
    return nil
end
-- The hand-pose data asset. HaveHandsPoseForObject is safe on UE4SS 3.0.1;
-- GetHandsPoseForObject returns a big struct (maps, splines) and crashed the
-- game (run 2), so here it records that it was called.
local poseStructCalls = 0
local handsConfig = {
    GetFullName = function() return "PlayerHandsConfig /Game/ITR/DA_PlayerHandsConfig.DA_PlayerHandsConfig" end,
    GetFName = function() return fname("DA_PlayerHandsConfig") end,
    HaveHandsPoseForObject = function() return true end,
    GetHandsPoseForObject = function() poseStructCalls = poseStructCalls + 1; return {} end,
}
function FindAllOf(name)
    searches[name] = (searches[name] or 0) + 1
    if name == "BP_Door_C" then return levelDoors end
    if name == "PlayerHandsConfig" then return { handsConfig } end
    if name == "SettingsManager" then return { settings } end
    return nil
end

--- Wrap a value like a hook RemoteUnrealParam.
--- @param v any
--- @return table
local function param(v)
    return { get = function() return v end }
end

-- Dev config with probe on.
local f = assert(io.open(scratch .. "/config.ini", "wb"))
f:write("gripHold = 4\npullStrength = 2\ngrabReach = 3\ndebugLogs = true\nprobe = true\nprobePoses = true\n")
f:close()

dofile(scripts .. "/main.lua")
assert(watchers["/Script/Engine.Actor"], "actor watcher registered")

-- A door already in the level when its class is first seen.
local d1 = door()
table.insert(levelDoors, d1)
watchers["/Script/Engine.Actor"](d1)
assert(#delayed == 1, "attach queued once")
watchers["/Script/Engine.Actor"](door())
assert(#delayed == 1, "no second attach queued")
cvarOn = true -- left on by a session that ended mid-grip
delayed[1]()
assert(cvarOn == false and commands[#commands] == "cm.EnableArmLengthSettings 0", "attach switched a stale arm switch off")
local base = "/Game/ITR/BPs/Furniture/BP_Door.BP_Door_C:"
assert(hooks[base .. "ReceiveBeginPlay"] and hooks[base .. "OnGrip"] and hooks[base .. "OnGripRelease"], "three hooks")

local s = d1.VRGripInterfaceSettings
assert(s.ConstraintBreakDistance == 40 and s.ConstraintStiffness == 3000 and s.ConstraintDamping == 400
    and s.PrimarySlotRange == 15, "sweep tuned the level door")

-- New door: BeginPlay tunes it; a second BeginPlay doesn't compound.
local d2 = door()
hooks[base .. "ReceiveBeginPlay"](param(d2))
hooks[base .. "ReceiveBeginPlay"](param(d2))
assert(d2.VRGripInterfaceSettings.ConstraintStiffness == 3000, "BeginPlay tuned once")

-- Grip and release with the probe on.
local controller = { GetFName = function() return fname("MC_Right") end, GetAddress = function() return 77 end,
    MaxHandDistanceInGrip = 30,
    bCanUseDistanceHandLimits = true, LastGripRootLocation = { X = 1, Y = 2, Z = 3 } }
player.SelectedGripTargetRight.Object = d2
local gi = { GripID = 1, GripCollisionType = 2, bIsSlotGrip = true, Stiffness = 3000, Damping = 400, GripDistance = 2.5 }
player.OverlapGripRight.Object = d2
hooks[base .. "OnGrip"](param(d2), param(controller), param(gi))
assert(cvarOn == true, "grip switched the arm-length check off (cvar on)")
-- Interact pressed while holding: the game saves a new arm length.
settings.arm = 41
local leftCtl = { GetFName = function() return fname("MC_Left") end, GetAddress = function() return 78 end }
hooks[base .. "OnGrip"](param(d1), param(leftCtl), param(gi))
hooks[base .. "OnGripRelease"](param(d1), param(leftCtl), param(gi), param(false))
assert(cvarOn == true, "other hand still holds: switch stays")
d2.StaticMesh.RelativeRotation.Yaw = 45
hooks[base .. "OnGripRelease"](param(d2), param(controller), param(gi), param(false))
assert(cvarOn == false, "last release switched the check back on (cvar off)")
assert(settings.arm == 55.03, "release restored the player's arm length setting")
assert(d2.VRGripInterfaceSettings.ConstraintStiffness == 3000, "OnGrip didn't retune")

local log = assert(io.open(scratch .. "/probe.log", "rb")):read("a")
assert(log:find("describe BP_Door_C", 1, true), "probe described the class")
assert(log:find("tuned BP_Door_C", 1, true), "probe logged tuning")
assert(log:find("grip BP_Door_C", 1, true), "probe logged the grip")
assert(log:find("release BP_Door_C", 1, true) and log:find("rot 0.0/45.0/0.0", 1, true), "probe logged the release and rotation")
assert(log:find("selected Left: object=? primitive=- trigger=-", 1, true), "empty hand logged without touching its null target")
assert(log:find("grab spheres: right=8 left=?", 1, true), "null grab sphere not read")
assert(log:find("actor has primary pose: true", 1, true), "pose check logged")
assert(poseStructCalls == 0, "GetHandsPoseForObject was called (crashes the game)")
assert(log:find("controller: MaxHandDistanceInGrip=30 bCanUseDistanceHandLimits=true LastGripRootLocation=1.0/2.0/3.0", 1, true), "controller limits logged")
assert(log:find("RGripPressed=true", 1, true) and log:find("HandPoseRight=20", 1, true), "hand flags logged")
assert(log:find("overlap Right: object=BP_Door_C", 1, true), "overlap target logged")
assert(log:find("overlap Left: object=? ", 1, true), "null overlap target not touched")
assert(log:find("release info: GripID=1", 1, true), "release grip info logged")
assert(log:find("arm switch on: cvar=true armLength=55.03", 1, true), "arm switch on logged")
assert(log:find("arm switch off: cvar=false armLength 41 -> 55.03 (restored)", 1, true), "arm switch off logged")
-- Grip again right after the release: the gap is logged.
hooks[base .. "OnGrip"](param(d2), param(controller), param(gi))
log = assert(io.open(scratch .. "/probe.log", "rb")):read("a")
assert(log:find("since last release 0.000s", 1, true), "re-grip gap logged")
hooks[base .. "OnGripRelease"](param(d2), param(controller), param(gi), param(false))
assert(cvarOn == false, "re-grip released")
-- Level change while holding: the controller is destroyed and its release
-- never arrives. The next furniture BeginPlay switches the check back on.
local gone = { GetFName = function() return fname("MC_Old") end, GetAddress = function() return 90 end }
hooks[base .. "OnGrip"](param(d2), param(gone), param(gi))
assert(cvarOn == true, "held before the level change")
gone.__invalid = true
hooks[base .. "ReceiveBeginPlay"](param(door()))
assert(cvarOn == false, "BeginPlay after a level change switched a stale arm switch off")
local fresh = { GetFName = function() return fname("MC_New") end, GetAddress = function() return 91 end }
hooks[base .. "OnGrip"](param(d2), param(fresh), param(gi))
assert(cvarOn == true, "new grip after the level change")
hooks[base .. "OnGripRelease"](param(d2), param(fresh), param(gi), param(false))
assert(cvarOn == false, "its release switches off (no stale holder left)")
assert((searches["SettingsManager"] or 0) <= 1, "SettingsManager searched once, then cached: " .. tostring(searches["SettingsManager"]))
assert((searches["PlayerController"] or 0) <= 1, "PlayerController searched once, then cached: " .. tostring(searches["PlayerController"]))
assert((searches["BP_PRPlayerCharacter_IKv4_C"] or 0) <= 1, "player searched once, then cached: " .. tostring(searches["BP_PRPlayerCharacter_IKv4_C"]))
assert(#missingCalls == 0, "called a function the component doesn't have: " .. table.concat(missingCalls, ","))
assert(#nullTouched == 0, "a null object was touched: " .. table.concat(nullTouched, ","))
print("PASS: grip_hooks + probe smoke test")
