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
        K2_GetComponentRotation = function(self) return self.RelativeRotation end,
        StaticMesh = { GetFName = function() return fname("SM_Cabinet_Door") end },
        RelativeLocation = { X = 0, Y = 0, Z = 0 }, RelativeRotation = { Pitch = 0, Yaw = 0, Roll = 0 },
        BodyInstance = { LinearDamping = 0.01, AngularDamping = 0 } }
    return {
        AngleLimit = 60, IsRight = true, Locked = false,
        DoorConstraint = { GetCurrentSwing1 = function() return 60 - mesh.RelativeRotation.Yaw end,
            ConstraintInstance = { ProfileInstance = { bDisableCollision = false, ConeLimit = { Restitution = 0 } } } },
        GetParentComponent = function() return { K2_GetComponentLocation = function() return { X = 0, Y = 0, Z = 0 } end,
            K2_GetComponentRotation = function() return { Yaw = 0 } end } end,
        SwingOffset = 1, IsBroken = false, Broken = false,
        StaticMesh = mesh, Audio = audio(),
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

-- A grip target the player no longer uses can still point at a destroyed
-- object. Just reading that field crashed the game (1.1.1 test build, before
-- any validity check can run), so here any read of it is recorded.
local staleReads = {}
--- A fake FGripOverlap whose object fields must not be read.
--- @return table
local function staleTarget()
    return setmetatable({ IsSlotGrip = false }, { __index = function(_, k)
        table.insert(staleReads, k)
        return nullObj
    end })
end

-- The player, with the left hand empty (its grip target holds a null object).
local playerClass = class("BP_PRPlayerCharacter_IKv4_C", "/Game/ITR/BPs/Player/BP_P.BP_P_C", nil)
local player = {
    GetClass = function() return playerClass end, GetAddress = function() return 5 end,
    SelectedGripTargetRight = staleTarget(), SelectedGripTargetLeft = staleTarget(),
    GrabSphereRight = { SphereRadius = 8 },
    GrabSphereLeft = nullObj,
    OverlapGripRight = staleTarget(), OverlapGripLeft = staleTarget(),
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
local statics
-- Frame clock: the frame number and the seconds since the last one.
local frame = 100
ksl.GetFrameCount = function() return frame end
statics = { GetWorldDeltaSeconds = function(_, ctx)
    assert(type(ctx) == "table" and not ctx.__invalid, "frame time needs a valid world context")
    return 0.011
end }
local playerController = { GetFName = function() return fname("PC") end }
function StaticFindObject(path)
    if path == "/Script/Engine.Default__KismetSystemLibrary" then return ksl end
    if path == "/Script/Engine.Default__GameplayStatics" then return statics end
    return nil
end

-- Fake UE4SS globals.
local watchers, hooks, delayed, levelDoors = {}, {}, {}, {}
function NotifyOnNewObject(cls, fn) watchers[cls] = fn end
-- As on UE4SS 3.0.1: of several hooks on one Blueprint function only the first
-- registered ever runs, across all mods, and the others fail silently. Hooks on
-- native (/Script/) functions are separate per mod.
function RegisterHook(path, fn)
    if path:find("^/Game/") and hooks[path] then return end
    hooks[path] = fn
end
-- LootMap hooks the player's tick first.
local PLAYER_TICK = "/Game/ITR/BPs/Player/BP_P.BP_P_C:ReceiveTick"
local function otherModsTick() end
RegisterHook(PLAYER_TICK, otherModsTick)
-- Level-load callbacks: LoadMap ones also only run for the first registrant.
local newWorld = {}
function RegisterInitGameStatePostHook(fn) table.insert(newWorld, fn) end
function RegisterLoadMapPreHook() error("only the first mod's callback runs") end
RegisterLoadMapPostHook = RegisterLoadMapPreHook
function ExecuteWithDelay(_, fn) table.insert(delayed, fn) end
function ExecuteInGameThread(fn) fn() end
function FName(s) return fname(s) end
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
f:write("gripHold = 4\npullStrength = 2\ngrabReach = 3\ndebugLogs = true\nprobe = true\nprobePoses = true\nprobeMotion = true\n")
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
local gi = { GripID = 1, GripCollisionType = 2, bIsSlotGrip = true, Stiffness = 3000, Damping = 400, GripDistance = 2.5 }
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
assert(#staleReads == 0, "the probe read a grip target that may be destroyed: " .. table.concat(staleReads, ","))
assert(log:find("grab spheres: right=8 left=?", 1, true), "null grab sphere not read")
assert(log:find("actor has primary pose: true", 1, true), "pose check logged")
assert(poseStructCalls == 0, "GetHandsPoseForObject was called (crashes the game)")
assert(log:find("controller: MaxHandDistanceInGrip=30 bCanUseDistanceHandLimits=true LastGripRootLocation=1.0/2.0/3.0", 1, true), "controller limits logged")
assert(log:find("RGripPressed=true", 1, true) and log:find("HandPoseRight=20", 1, true), "hand flags logged")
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
-- One search by the probe (cached).
assert((searches["BP_PRPlayerCharacter_IKv4_C"] or 0) <= 1, "player searched per grip: " .. tostring(searches["BP_PRPlayerCharacter_IKv4_C"]))
assert(#missingCalls == 0, "called a function the component doesn't have: " .. table.concat(missingCalls, ","))
assert(#nullTouched == 0, "a null object was touched: " .. table.concat(nullTouched, ","))

-- Movement logger: wake, shove shut, rebound, sleep.
local wake = base .. "BndEvt__StaticMesh_K2Node_ComponentBoundEvent_1_ComponentWakeSignature__DelegateSignature"
local sleep = base .. "BndEvt__StaticMesh_K2Node_ComponentBoundEvent_2_ComponentSleepSignature__DelegateSignature"
local clock = hooks["/Script/IntoTheRadius.SettingsManager:GetArmLength"]
assert(hooks[wake] and hooks[sleep], "motion hooks registered from live class paths")
assert(clock, "per-frame work runs off a native function, so another mod's player tick hook can't block it")
assert(hooks[PLAYER_TICK] == otherModsTick, "the other mod's player tick hook is left alone")
--- One frame: the player's tick reads the arm length three times.
--- @return nil
local function tick()
    frame = frame + 1
    for _ = 1, 3 do
        assert(clock(param(settings)) == nil, "the arm length the game reads is not changed")
    end
end
--- Set a door's yaw and run one frame.
--- @param d table fake door
--- @param yaw number
--- @return nil
local function step(d, yaw)
    d.StaticMesh.RelativeRotation.Yaw = yaw
    tick()
end
--- Current probe.log text.
--- @return string
local function probeLog()
    return assert(io.open(scratch .. "/probe.log", "rb")):read("a")
end
hooks[sleep](param(d1)); hooks[sleep](param(d2))
local d3 = door()
d3.StaticMesh.RelativeRotation.Yaw = 20
hooks[wake](param(d3))
step(d3, 10); step(d3, 0.5); step(d3, 5.5)
hooks[sleep](param(d3))
log = probeLog()
assert(log:find("slept | 0.03s | deg gap low=0.50 high=20.00 end=5.50 | limit=60 right=true locked=false", 1, true), "motion summary logged")
assert(log:find("[wake]0.000:20.00/40.00 0.011:10.00/50.00 0.022:0.50/59.50 [slow]0.022:0.50 0.033:5.50/54.50 [glide]0.033:5.50 [sleep]0.033:5.50/54.50", 1, true), "motion samples logged")
assert(log:find("ms per tick over 3 ticks", 1, true), "sampling cost logged")
assert(log:find("constraint BP_Door_C: bDisableCollision=false", 1, true), "constraint logged")
-- A wake without movement (furniture streaming in) writes nothing.
local size = #probeLog()
local d4 = door()
hooks[wake](param(d4)); step(d4, 0); hooks[sleep](param(d4))
assert(#probeLog() == size, "no trace for a door that didn't move")
-- After a level change, old actors are not touched.
local d5 = door()
hooks[wake](param(d5)); step(d5, 1)
local touched = false
d5.StaticMesh.K2_GetComponentRotation = function() touched = true return { Yaw = 0 } end
assert(#newWorld == 1, "told about new levels")
newWorld[1]()
tick(); tick()
assert(not touched, "traces from the previous level dropped untouched")
-- Doors destroyed while watched (a zone streamed out) make room for new ones.
for _ = 1, 8 do
    local lost = door()
    hooks[wake](param(lost))
    lost.__invalid = true
end
tick()
local d8 = door()
d8.StaticMesh.RelativeRotation.Yaw = 20
hooks[wake](param(d8)); step(d8, 9)
size = #probeLog()
hooks[sleep](param(d8))
assert(#probeLog() > size, "a door is watched after 8 destroyed ones")
-- Magnet: a shoved door is slowed for the hit, in the closing direction.
local d6 = door()
local set = {}
d6.StaticMesh.SetPhysicsAngularVelocityInDegrees = function(_, v, add, bone)
    assert(add == false and bone:ToString() == "None", "all parameters passed")
    table.insert(set, v.Z)
end
d6.StaticMesh.RelativeRotation.Yaw = -20
hooks[wake](param(d6))
assert(d6.SwingOffset == 0, "door correction margin set")
step(d6, -18); step(d6, -15)
assert(#set == 0, "not touched while still far from closed")
step(d6, -9)
assert(#set == 1 and set[1] == 150, "slowed, turning toward closed: " .. tostring(set[1]))
hooks[sleep](param(d6))
local d7 = door()
d7.StaticMesh.SetPhysicsAngularVelocityInDegrees = d6.StaticMesh.SetPhysicsAngularVelocityInDegrees
d7.StaticMesh.RelativeRotation.Yaw = 2
hooks[base .. "OnGrip"](param(d7), param(fresh), param(gi))
step(d7, 2)
hooks[base .. "OnGripRelease"](param(d7), param(fresh), param(gi), param(false))
set = {}
step(d7, 2)
assert(#set == 1 and set[1] == -40, "let go nearly shut: eased the other way for a door that opens positive")
-- At closed it is put to sleep, and again if something wakes it right after.
local slept = 0
d7.StaticMesh.PutRigidBodyToSleep = function(_, bone)
    assert(bone:ToString() == "None", "bone passed")
    slept = slept + 1
end
step(d7, 0.2)
assert(slept == 0, "not on the first frame at closed")
step(d7, 0.1)
assert(slept == 1, "put to sleep at closed")
hooks[sleep](param(d7))
hooks[wake](param(d7))
step(d7, 0.1)
assert(slept == 2, "woken right after it shut: put back to sleep")
hooks[sleep](param(d7))
assert(#nullTouched == 0, "motion watcher touched a null object")
print("PASS: grip_hooks + probe smoke test")
