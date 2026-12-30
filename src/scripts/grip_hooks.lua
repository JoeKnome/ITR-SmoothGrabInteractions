--[[
  Find furniture doors and drawers, tune their grip settings, and (with the
  probe on) log what happens when the player grabs them.

  Target classes (targets.lua) are Blueprints, so their hooks can only be
  registered once the class is in memory. A NotifyOnNewObject watcher on
  /Script/Engine.Actor spots the first actor of each target class and queues
  the attach; a FindFirstOf at startup covers hot reload. The class path
  always comes from the live object, never a guess.

  Per target class, post-hooks on:
    ReceiveBeginPlay -> tune the new actor
    OnGrip           -> tune (if BeginPlay was missed), then probe
    OnGripRelease    -> probe
  When the hooks attach, every actor of that class already in the level is
  tuned too.

  Rules from the other ITR mods: every UObject access is guarded, no
  ExecuteInGameThread inside an ExecuteInGameThread callback, no struct
  values passed to UFunctions.
]]

local Log = require("log")
local Probe = require("probe")
local ArmLimit = require("arm_limit")
local Motion = require("motion")
local Targets = require("targets")
local Tuning = require("tuning")
local Util = require("util")

local GripHooks = {}

--- Native class watched for new actors.
--- @type string
local WATCH_CLASS = "/Script/Engine.Actor"

--- Tuning results logged per class before going quiet (debug and probe).
--- @type integer
local LOG_FIRST_PER_CLASS = 3

--- Per-actor tuning state.
--- @type TuningRegistry|nil
local registry = nil

--- Target classes with hooks registered, by short class name.
--- @type table<string, boolean>
local attached = {}

--- Target classes with an attach queued, by short class name.
--- @type table<string, boolean>
local queued = {}

--- Number of target classes attached (to return early once all are).
--- @type integer
local attachedCount = 0

--- Actors tuned per class (for throttled logs).
--- @type table<string, integer>
local tunedCount = {}

--- Classes already reported as having no grip settings.
--- @type table<string, boolean>
local reportedNoSettings = {}

--- Scale one door's or drawer's grip settings once.
--- @param actor any door or drawer actor
--- @param className string its short class name
--- @param reason string what triggered it, for logs
--- @return nil
local function applyTuning(actor, className, reason)
    local key = Util.key(actor)
    if key == nil then
        return
    end
    local current = {}
    local any = false
    for _, field in ipairs(Tuning.FIELDS) do
        local v = Tuning.readPath(actor, field.path)
        if type(v) == "number" then
            current[field.name] = v
            any = true
        end
    end
    if not any then
        if not reportedNoSettings[className] then
            reportedNoSettings[className] = true
            Log.debug("%s has no VR grip settings; not tuned", className)
            Probe.line("%s has no VRGripInterfaceSettings; not tuned", className)
        end
        return
    end

    local writes, originals = registry:plan(key, current)
    if next(writes) == nil then
        return
    end
    local failed = {}
    for _, field in ipairs(Tuning.FIELDS) do
        local value = writes[field.name]
        if value ~= nil then
            Tuning.writePath(actor, field.path, value)
            if not Tuning.same(Tuning.readPath(actor, field.path), value) then
                table.insert(failed, field.name)
            end
        end
    end
    if #failed > 0 then
        registry:forget(key)
    end

    local n = (tunedCount[className] or 0) + 1
    tunedCount[className] = n
    if n <= LOG_FIRST_PER_CLASS or #failed > 0 then
        Log.debug("tuned %s (%s, #%d)%s", Util.name(actor), reason, n,
            #failed > 0 and (", write did not stick: " .. table.concat(failed, ",")) or "")
        Probe.tuned(actor, originals, writes, failed)
    end
end

--- Tune one door or drawer, then let the probe describe its class. Tuning
--- runs first so a probe error can never leave an actor untuned (run 3).
--- @param actor any door or drawer actor
--- @param className string its short class name
--- @param reason string what triggered it, for logs
--- @return nil
local function tune(actor, className, reason)
    applyTuning(actor, className, reason)
    Probe.describe(actor, className, reason)
end

--- ReceiveBeginPlay post-hook: tune the new actor.
--- @param className string target class
--- @param context any RemoteUnrealParam for the actor
--- @return nil
local function onBeginPlay(className, context)
    local actor = Util.unwrap(context)
    if Util.isValid(actor) then
        tune(actor, className, "BeginPlay")
        -- New furniture after a level change: forget hands that are gone.
        ArmLimit.prune(actor)
    end
end

--- OnGrip post-hook: tune (covers actors whose BeginPlay ran before the
--- hooks attached), then log the grip.
--- @param className string target class
--- @param context any RemoteUnrealParam for the actor
--- @param controller any RemoteUnrealParam, UGripMotionControllerComponent
--- @param gripInfo any RemoteUnrealParam, FBPActorGripInformation
--- @return nil
local function onGrip(className, context, controller, gripInfo)
    local actor = Util.unwrap(context)
    if not Util.isValid(actor) then
        return
    end
    tune(actor, className, "OnGrip")
    local ctl = Util.unwrap(controller)
    if Util.isValid(ctl) then
        ArmLimit.onGrip(ctl, actor)
    end
    if Probe.isEnabled() then
        Probe.onGrip(actor, className, ctl, Util.unwrap(gripInfo))
    end
    Motion.onGrip(actor, className)
end

--- OnGripRelease post-hook: log the release (probe only).
--- @param className string target class
--- @param context any RemoteUnrealParam for the actor
--- @param controller any RemoteUnrealParam, UGripMotionControllerComponent
--- @param gripInfo any RemoteUnrealParam, FBPActorGripInformation
--- @param socketed any RemoteUnrealParam, bool bWasSocketed
--- @return nil
local function onGripRelease(className, context, controller, gripInfo, socketed)
    local actor = Util.unwrap(context)
    if not Util.isValid(actor) then
        return
    end
    local ctl = Util.unwrap(controller)
    Motion.onRelease(actor)
    -- Probe first: its controller line shows the check's switch during the hold.
    if Probe.isEnabled() then
        Probe.onRelease(actor, ctl, Util.unwrap(gripInfo), Util.unwrap(socketed))
    end
    if Util.isValid(ctl) then
        ArmLimit.onRelease(ctl, actor)
    end
end

--- Hook callback factories by function name.
--- @type table<string, fun(className: string): function>
local CALLBACKS = {
    ReceiveBeginPlay = function(className)
        return function(context)
            onBeginPlay(className, context)
        end
    end,
    OnGrip = function(className)
        return function(context, controller, gripInfo)
            onGrip(className, context, controller, gripInfo)
        end
    end,
    OnGripRelease = function(className)
        return function(context, controller, gripInfo, socketed)
            onGripRelease(className, context, controller, gripInfo, socketed)
        end
    end,
}

--- Whether the arm switch was checked for a stale "on" (once per session).
local armReset = false

--- Tune every actor of a class that is already in the level. The first one
--- found is also the world context for switching off a stale arm switch.
--- @param className string target class
--- @return nil
local function sweep(className)
    local found = Util.try(function() return FindAllOf(className) end)
    if type(found) ~= "table" then
        return
    end
    local count = 0
    for _, actor in pairs(found) do
        if Util.isValid(actor) then
            local full = Util.try(function() return actor:GetFullName() end) or ""
            if not full:find("Default__", 1, true) then
                if not armReset then
                    armReset = true
                    ArmLimit.reset(actor)
                end
                tune(actor, className, "sweep")
                count = count + 1
            end
        end
    end
    Log.debug("sweep %s: %d in level", className, count)
    Probe.line("sweep %s: %d in level", className, count)
end

--- Register the hooks of one target class, then tune what's already loaded.
--- Runs once per class, on the game thread.
--- @param className string e.g. "BP_Door_C"
--- @param classPath string e.g. "/Game/.../BP_Door.BP_Door_C"
--- @return nil
local function attach(className, classPath)
    if attached[className] then
        return
    end
    attached[className] = true
    attachedCount = attachedCount + 1
    local count = 0
    for _, fn in ipairs(Targets.FUNCTIONS) do
        local path = classPath .. ":" .. fn
        local callback = CALLBACKS[fn](className)
        local ok, err = pcall(function()
            RegisterHook(path, callback)
        end)
        if ok then
            count = count + 1
            Log.debug("hooked %s", path)
        else
            Log.debug("could not hook %s: %s", path, tostring(err))
        end
        Probe.line("hook %s: %s", path, ok and "ok" or ("FAILED " .. tostring(err)))
    end
    Log.debug("%s hooks attached (%d/%d) on %s", className, count, #Targets.FUNCTIONS, classPath)
    Motion.attach(className, classPath)
    sweep(className)
end

--- Queue an attach on the game thread, outside the object-construction
--- callback (the pattern the other ITR mods use).
--- @param className string target class
--- @param classPath string its "/Game/..." path
--- @return nil
local function queueAttach(className, classPath)
    if attached[className] or queued[className] then
        return
    end
    queued[className] = true
    ExecuteWithDelay(0, function()
        ExecuteInGameThread(function()
            queued[className] = nil
            attach(className, classPath)
        end)
    end)
end

--- NotifyOnNewObject callback for every new actor. Cheap once every target
--- class is attached and the probe is off.
--- @param obj any newly constructed actor
--- @return nil
local function onNewActor(obj)
    if attachedCount >= #Targets.CLASSES and not Probe.isEnabled() then
        return
    end
    local className = Util.className(obj)
    if className == nil then
        return
    end
    if Targets.isTarget(className) and not attached[className] and not queued[className] then
        local path = Targets.classPath(Util.classFullName(obj))
        if path then
            queueAttach(className, path)
        end
    end
    if Probe.isEnabled() and Targets.isCandidate(className) then
        Probe.candidate(obj, className)
    end
end

--- Attach to target classes that already have an actor (hot reload, or a
--- level that was loaded before the mod).
--- @return nil
local function attachFromExisting()
    ExecuteInGameThread(function()
        for _, className in ipairs(Targets.CLASSES) do
            if not attached[className] then
                local actor = Util.try(function() return FindFirstOf(className) end)
                if Util.isValid(actor) then
                    local path = Targets.classPath(Util.classFullName(actor))
                    if path then
                        attach(className, path)
                    end
                end
            end
        end
    end)
end

--- Install the watcher. Call once at startup; hooks attach later.
--- @param multipliers { hold: number, pull: number, reach: number }
--- @return boolean watching true if the actor watcher is registered
function GripHooks.install(multipliers)
    registry = Tuning.newRegistry(multipliers)
    local ok, err = pcall(function()
        NotifyOnNewObject(WATCH_CLASS, onNewActor)
    end)
    if not ok then
        Log.always("could not watch for doors and drawers: %s", tostring(err))
    end
    attachFromExisting()
    return ok
end

return GripHooks
