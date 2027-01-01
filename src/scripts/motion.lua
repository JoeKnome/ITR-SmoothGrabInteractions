--[[
  Watches doors and drawers while they move. Two uses:
    magnet (magnetShut true): helps one that nobody holds to close without
      bouncing back open; the decision is in magnet_rule.lua.
    trace (dev only, probe and probeMotion): logs the movement to probe.log.

  Hooks, all post-callbacks:
    StaticMesh wake event (door, drawer)  -> watch it
    StaticMesh sleep event (door, drawer) -> stop watching, write the trace
    SettingsManager:GetArmLength          -> look at every watched one
  GetArmLength is only a frame clock: the player Blueprint calls it three times
  in every tick. Its own ReceiveTick can't be used, because UE4SS 3.0.1 runs
  only the first hook registered on a Blueprint function, across all mods, and
  LootMap hooks that one too (1.1.0 never latched next to it). Hooks on native
  functions are separate per mod.
  With magnetShut false (and no trace) none of these are registered, and nothing
  here runs or touches a door or drawer.
  The per-frame callback returns at once when nothing moves. Trace samples are
  kept in memory and written once at the end, so logging doesn't disturb the
  movement it measures.

  Closed is where the actor's parent component (its furniture socket) sits.
  The magnet only sets velocities; the game's own physics does the closing, so
  items in the way still stop it. Once closed it puts the body to sleep, as the
  game itself does after a few seconds. design.md section 6.
]]

local Log = require("log")
local MagnetRule = require("magnet_rule")
local MotionTrace = require("motion_trace")
local Probe = require("probe")
local Tuning = require("tuning")
local Util = require("util")

local Motion = {}

local WAKE = "BndEvt__StaticMesh_K2Node_ComponentBoundEvent_1_ComponentWakeSignature__DelegateSignature"
local SLEEP = "BndEvt__StaticMesh_K2Node_ComponentBoundEvent_2_ComponentSleepSignature__DelegateSignature"

--- Native function the player Blueprint calls every tick (see the top).
local CLOCK = "/Script/IntoTheRadius.SettingsManager:GetArmLength"

--- Most actors traced at once (furniture wakes in bulk when it streams in).
--- @type integer
local MAX_TRACED = 8

--- Seconds a trace may run without being held before it's written anyway.
--- @type number
local MAX_FREE_SECONDS = 12

--- Traces that moved less than this (cm or degrees) aren't written.
--- @type number
local MIN_RANGE = 0.3

--- Constraint values logged once per class (they aren't stored in the assets).
--- @type string[][]
local CONSTRAINT_PATHS = {
    { "bDisableCollision" }, { "bEnableProjection" },
    { "LinearLimit", "Limit" }, { "LinearLimit", "Restitution" }, { "LinearLimit", "ContactDistance" },
    { "LinearLimit", "bSoftConstraint" }, { "LinearLimit", "Stiffness" }, { "LinearLimit", "Damping" },
    { "ConeLimit", "Swing1LimitDegrees" }, { "ConeLimit", "Restitution" }, { "ConeLimit", "ContactDistance" },
    { "ConeLimit", "bSoftConstraint" },
}

--- @class TracedActor
--- @field actor any door or drawer
--- @field className string its short class name
--- @field mesh any its StaticMesh component
--- @field home table { X, Y, Z, Yaw } closed pose in the world
--- @field constraint any|nil DoorConstraint of a door
--- @field trace MotionTrace|nil dev trace
--- @field rule MagnetState|nil magnet decision state
--- @field side number 1 or -1: sign of the door's gap when open
--- @field t number seconds since the trace started
--- @field free number seconds since it was last held
--- @field held boolean whether a hand holds it

--- True when movement is traced to probe.log.
--- @type boolean
local tracing = false

--- The magnetShut setting.
--- @type boolean
local magnetOn = false

--- Static function libraries, or nil: frame number and frame time.
--- @type fun(): any|nil
local kismet = Util.cached(function()
    return Util.try(function() return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end)
end)

--- @type fun(): any|nil
local gameplay = Util.cached(function()
    return Util.try(function() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end)
end)

--- Number of the last frame handled.
--- @type integer|nil
local lastFrame = nil

--- FName "None" for the bone parameter, made on first use.
--- @type any|nil
local noBone = nil

--- Actors being traced, by actor key, and how many.
--- @type table<any, TracedActor>
local traced = {}

--- @type integer
local tracedCount = 0

--- When the magnet last shut an actor (os.clock()), by actor key.
--- @type table<any, number>
local shutAt = {}

--- Sampling cost since the last written trace: ticks that sampled, and their
--- total time in seconds (os.clock is coarse, so only the average means much).
--- @type integer
local costTicks = 0

--- @type number
local costSeconds = 0

--- Whether the frame clock was hooked.
--- @type boolean
local clockHooked = false

--- Whether the clock's first frame was logged.
--- @type boolean
local clockSeen = false

--- Classes whose constraint was logged.
--- @type table<string, boolean>
local described = {}

--- Read the settings for this session.
--- @param cfg ModConfig merged config
--- @return nil
function Motion.init(cfg)
    tracing = cfg.probe == true and cfg.probeMotion == true
    magnetOn = cfg.magnetShut == true
end

--- Whether anything needs movement watched.
--- @return boolean
local function enabled()
    return tracing or magnetOn
end

--- Current gap to the closed pose: signed degrees for a door, cm for a
--- drawer, with the drawer's location.
--- @param e TracedActor
--- @return number|nil gap nil when unreadable
--- @return table|nil location world location of a drawer
local function measure(e)
    if not Util.isValid(e.mesh) then
        return nil, nil
    end
    if e.constraint ~= nil then
        return Util.try(function()
            return MotionTrace.angleDelta(e.mesh:K2_GetComponentRotation().Yaw, e.home.Yaw)
        end), nil
    end
    local at = Util.try(function()
        local l = e.mesh:K2_GetComponentLocation()
        return { X = l.X, Y = l.Y, Z = l.Z }
    end)
    if at == nil then
        return nil, nil
    end
    return math.sqrt((at.X - e.home.X) ^ 2 + (at.Y - e.home.Y) ^ 2 + (at.Z - e.home.Z) ^ 2), at
end

--- Hinge angle as the game reads it (dev trace of doors only).
--- @param e TracedActor
--- @return number|nil
local function swingOf(e)
    if e.constraint == nil or not Util.isValid(e.constraint) then
        return nil
    end
    return Util.try(function() return e.constraint:GetCurrentSwing1() end)
end

--- Set how fast a door or drawer moves toward closed.
--- @param e TracedActor
--- @param gap number current gap (signed for doors)
--- @param at table|nil a drawer's location
--- @param speed number degrees or cm per second
--- @return nil
local function push(e, gap, at, speed)
    noBone = noBone or FName("None")
    if e.constraint ~= nil then
        Util.try(function()
            e.mesh:SetPhysicsAngularVelocityInDegrees({ X = 0, Y = 0, Z = -e.side * speed }, false, noBone)
        end)
    elseif at ~= nil and gap > 0 then
        local k = speed / gap
        Util.try(function()
            e.mesh:SetPhysicsLinearVelocity({ X = (e.home.X - at.X) * k, Y = (e.home.Y - at.Y) * k,
                Z = (e.home.Z - at.Z) * k }, false, noBone)
        end)
    end
end

--- Seconds left in which an actor the magnet shut is put back to sleep when
--- something wakes it.
--- @param key any actor key
--- @return number seconds 0 when it wasn't shut recently
local function guardLeft(key)
    local at = shutAt[key]
    local left = at and MagnetRule.GUARD_SECONDS - (os.clock() - at) or 0
    if left <= 0 then
        shutAt[key] = nil
        return 0
    end
    return left
end

--- Put a closed door or drawer to sleep, so nothing pushes it back open.
--- @param e TracedActor
--- @return nil
local function putToSleep(e)
    noBone = noBone or FName("None")
    Util.try(function() e.mesh:PutRigidBodyToSleep(noBone) end)
end

--- Stop tracing an actor, without touching it.
--- @param key any actor key
--- @return nil
local function drop(key)
    if traced[key] then
        traced[key] = nil
        tracedCount = tracedCount - 1
    end
end

--- Log a class's live constraint values, once per class.
--- @param e TracedActor
--- @return nil
local function describe(e)
    if described[e.className] then
        return
    end
    described[e.className] = true
    local constraint = e.constraint or Util.try(function() return e.actor.BoxConstraint end)
    if not Util.isValid(constraint) then
        return
    end
    local parts = {}
    for _, path in ipairs(CONSTRAINT_PATHS) do
        local full = { "ConstraintInstance", "ProfileInstance", table.unpack(path) }
        table.insert(parts, table.concat(path, ".") .. "=" .. Util.fmt(Tuning.readPath(constraint, full)))
    end
    Probe.line("constraint %s: %s", e.className, table.concat(parts, " "))
end

--- Write an actor's trace to the log if it moved, and stop tracing it.
--- @param key any actor key
--- @param why string what ended the trace
--- @return nil
local function finish(key, why)
    local e = traced[key]
    drop(key)
    if e == nil or e.trace == nil or e.trace:range() < MIN_RANGE or not Util.isValid(e.actor) then
        return
    end
    describe(e)
    local unit = e.constraint and "deg" or "cm"
    local meshAsset = Util.name(Util.try(function() return e.mesh.StaticMesh end))
    local samples = e.trace.samples
    Probe.line("motion %s | mesh %s | %s | %.2fs | %s gap low=%.2f high=%.2f end=%.2f | limit=%s right=%s locked=%s | %s",
        e.className, meshAsset, why, e.t, unit, e.trace.low, e.trace.high, samples[#samples].gap,
        Util.fmt(Util.try(function() return e.actor.AngleLimit end)),
        Util.fmt(Util.try(function() return e.actor.IsRight end)),
        Util.fmt(Util.try(function() return e.actor.Locked end)),
        Util.try(function() return e.actor:GetFullName() end) or "?")
    if e.trace.dropped > 0 then
        Probe.line("  (first %d samples dropped)", e.trace.dropped)
    end
    Probe.block(e.trace:lines())
    if costTicks > 0 then
        Probe.line("motion cost: %.3f ms per tick over %d ticks", costSeconds / costTicks * 1000, costTicks)
        costTicks, costSeconds = 0, 0
    end
end

--- Take one sample of an actor for the trace.
--- @param key any actor key
--- @param mark string|nil event at this moment
--- @return number|nil gap nil when it could not be read (it is dropped then)
--- @return table|nil location a drawer's location
local function sample(key, mark)
    local e = traced[key]
    if e == nil then
        return nil, nil
    end
    local gap, at = measure(e)
    if type(gap) ~= "number" then
        drop(key)
        return nil, nil
    end
    if e.trace ~= nil then
        e.trace:add(e.t, gap, swingOf(e), mark)
    end
    return gap, at
end

--- Let the magnet act on one watched actor for this frame.
--- @param key any actor key
--- @param e TracedActor
--- @param gap number current gap (signed for doors)
--- @param at table|nil a drawer's location
--- @param dt number frame time in seconds
--- @return nil
local function magnet(key, e, gap, at, dt)
    if math.abs(gap) > MagnetRule.LIMITS.door.done then
        e.side = gap < 0 and -1 or 1
    end
    local speed, why = e.rule:step(math.abs(gap), dt, e.held)
    if speed ~= nil then
        push(e, gap, at, speed)
    elseif why == "shut" then
        if guardLeft(key) <= 0 then
            shutAt[key] = os.clock()
        end
        putToSleep(e)
    end
    if why ~= nil and e.trace ~= nil then
        e.trace:add(e.t, gap, nil, why)
    end
end

--- World pose of the component at an actor's closed position.
--- @param actor any valid door or drawer
--- @return table|nil home { X, Y, Z, Yaw }
local function closedPose(actor)
    local parent = Util.try(function() return actor:GetParentComponent() end)
    if not Util.isValid(parent) then
        return nil
    end
    return Util.try(function()
        local l, r = parent:K2_GetComponentLocation(), parent:K2_GetComponentRotation()
        return { X = l.X, Y = l.Y, Z = l.Z, Yaw = r.Yaw }
    end)
end

--- Start watching an actor, unless it's watched already or too many are.
--- @param actor any valid door or drawer
--- @param className string its short class name
--- @param mark string first event
--- @return any|nil key actor key when it is being watched
local function start(actor, className, mark)
    local key = Util.key(actor)
    if key == nil then
        return nil
    end
    if traced[key] == nil then
        if tracedCount >= MAX_TRACED then
            return nil
        end
        local mesh = Util.try(function() return actor.StaticMesh end)
        local home = closedPose(actor)
        if not Util.isValid(mesh) or home == nil then
            return nil
        end
        local constraint = nil
        if className == "BP_Door_C" then
            constraint = Util.try(function() return actor.DoorConstraint end)
            if not Util.isValid(constraint) then
                return nil
            end
        end
        local rule = nil
        local free = Util.try(function() return not actor.Locked and not actor.Broken end)
        if magnetOn and free then
            rule = MagnetRule.new(constraint and "door" or "drawer")
            rule:guard(guardLeft(key))
            if constraint ~= nil then
                -- The game adds this offset (1) to the hinge angle when it
                -- checks for a door turned too far. On doors that close at the
                -- positive end that leaves no margin: resting shut counts as
                -- too far, and it turns them about 6 degrees back open.
                Util.try(function() actor.SwingOffset = 0 end)
            end
        end
        traced[key] = { actor = actor, className = className, mesh = mesh, home = home, constraint = constraint,
            trace = tracing and MotionTrace.new() or nil, rule = rule, side = 1, t = 0, free = 0, held = false }
        tracedCount = tracedCount + 1
    end
    sample(key, mark)
    return traced[key] and key or nil
end

--- Seconds since the previous frame, or nil when they can't be read or this
--- frame was handled already (the clock fires several times per frame).
--- @return number|nil
local function newFrame()
    local k, g = kismet(), gameplay()
    local number = k and Util.try(function() return k:GetFrameCount() end)
    if type(number) ~= "number" or number == lastFrame or g == nil then
        return nil
    end
    for key, e in pairs(traced) do
        if not Util.isValid(e.actor) then
            drop(key)
        else
            local dt = Util.try(function() return g:GetWorldDeltaSeconds(e.actor) end)
            if type(dt) == "number" then
                lastFrame = number
                return dt
            end
        end
    end
    return nil
end

--- Frame clock: advance every watched actor and take a sample. Returns
--- nothing, so the value the game asked for is left as it is.
--- @return nil
local function onFrame()
    if tracedCount == 0 then
        return
    end
    local began = tracing and os.clock() or 0
    local dt = newFrame()
    if dt == nil then
        return
    end
    if not clockSeen then
        clockSeen = true
        Log.debug("frame clock runs")
        Probe.line("frame clock runs: dt=%s", Util.fmt(dt))
    end
    local keys = {}
    for key in pairs(traced) do
        table.insert(keys, key)
    end
    for _, key in ipairs(keys) do
        local e = traced[key]
        e.t = e.t + dt
        e.free = e.held and 0 or e.free + dt
        local gap, at = sample(key, nil)
        if gap ~= nil and e.rule ~= nil then
            magnet(key, e, gap, at, dt)
        end
        if e.free > MAX_FREE_SECONDS then
            finish(key, "still awake")
        end
    end
    if tracing then
        costTicks = costTicks + 1
        costSeconds = costSeconds + (os.clock() - began)
    end
end

--- A new world replaces the old one and its doors and drawers: forget them
--- without touching them.
--- @return nil
local function onNewWorld()
    traced, tracedCount, shutAt = {}, 0, {}
end

--- Register one hook and log the result.
--- @param path string UFunction path
--- @param callback function post-callback
--- @return boolean registered
local function hook(path, callback)
    local ok, err = pcall(function() RegisterHook(path, callback) end)
    Log.debug("motion hook %s: %s", path, ok and "ok" or tostring(err))
    Probe.line("motion hook %s: %s", path, ok and "ok" or ("FAILED " .. tostring(err)))
    return ok
end

--- Hook the frame clock and level loads, once. Not the LoadMap callbacks:
--- like Blueprint hooks, they only run for the first mod that registers one.
--- @return nil
local function hookClock()
    if clockHooked then
        return
    end
    clockHooked = hook(CLOCK, onFrame)
    local ok, err = pcall(function() RegisterInitGameStatePostHook(onNewWorld) end)
    Log.debug("motion level load callback: %s", ok and "ok" or tostring(err))
end

--- A hand grabbed a door or drawer: trace it and mark the moment.
--- @param actor any valid door or drawer
--- @param className string its short class name
--- @return nil
function Motion.onGrip(actor, className)
    if not enabled() then
        return
    end
    local key = start(actor, className, "grip")
    if key ~= nil then
        traced[key].held = true
        shutAt[key] = nil
    end
end

--- A hand let go of a door or drawer: mark the moment.
--- @param actor any valid door or drawer
--- @return nil
function Motion.onRelease(actor)
    if not enabled() then
        return
    end
    local key = Util.key(actor)
    if key ~= nil and traced[key] then
        traced[key].held = false
        traced[key].free = 0
        sample(key, "release")
    end
end

--- Hook the wake and sleep events of a door or drawer class. Call on the game
--- thread once the class is loaded. The first call also hooks the frame clock.
--- @param className string target class
--- @param classPath string its "/Game/..." path
--- @return nil
function Motion.attach(className, classPath)
    if not enabled() then
        return
    end
    hookClock()
    hook(classPath .. ":" .. WAKE, function(context)
        local actor = Util.unwrap(context)
        if not Util.isValid(actor) then
            return
        end
        start(actor, className, "wake")
    end)
    hook(classPath .. ":" .. SLEEP, function(context)
        local key = Util.key(Util.unwrap(context))
        if key ~= nil and traced[key] then
            -- The game's own sleep handler (door angle correction) has run.
            sample(key, "sleep")
            finish(key, "slept")
        end
    end)
end

return Motion
