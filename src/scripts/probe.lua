--[[
  Read-only probe for door and drawer grips (dev only, gated by config.probe).

  Answers the open questions in docs/design.md: which classes furniture
  doors and drawers really are, what their grip settings are before and after
  tuning, which grip the hand gets, how far the hand had drifted when the
  grip let go, and (with probePoses) whether the handle has a hand pose.

  Every line goes to the console with "probe " in front and to probe.log in
  the mod folder, flushed per line, so a crash still leaves the last step.
  The probe never writes to the game.
]]

local Log = require("log")
local Paths = require("paths")
local Tuning = require("tuning")
local Util = require("util")

local Probe = {}

--- Grip-settings fields logged for every described actor (beyond Tuning.FIELDS).
--- @type string[][]
local EXTRA_GRIP_PATHS = {
    { "VRGripInterfaceSettings", "bDenyGripping" },
    { "VRGripInterfaceSettings", "bAllowMultipleGrips" },
    { "VRGripInterfaceSettings", "SlotDefaultGripType" },
    { "VRGripInterfaceSettings", "FreeDefaultGripType" },
    { "VRGripInterfaceSettings", "SecondaryGripType" },
    { "VRGripInterfaceSettings", "SecondarySlotRange" },
    { "VRGripInterfaceSettings", "AdvancedGripSettings", "GripPriority" },
    { "VRGripInterfaceSettings", "AdvancedGripSettings", "PhysicsSettings", "bUsePhysicsSettings" },
    { "VRGripInterfaceSettings", "AdvancedGripSettings", "PhysicsSettings", "PhysicsConstraintType" },
    { "VRGripInterfaceSettings", "AdvancedGripSettings", "PhysicsSettings", "LinearMaxForceCoefficient" },
    { "VRGripInterfaceSettings", "AdvancedGripSettings", "PhysicsSettings", "AngularMaxForceCoefficient" },
    { "VRGripInterfaceSettings", "AdvancedGripSettings", "PhysicsSettings", "bUseCustomAngularValues" },
    { "VRGripInterfaceSettings", "AdvancedGripSettings", "PhysicsSettings", "AngularStiffness" },
    { "VRGripInterfaceSettings", "AdvancedGripSettings", "PhysicsSettings", "AngularDamping" },
}

--- Fields read from any component that might hold its own grip settings
--- (UPRVRGripSMComponent, VR Expansion lever/slider/dial components).
--- @type string[]
local COMPONENT_GRIP_FIELDS = { "Stiffness", "Damping", "BreakDistance", "PrimarySlotRange", "GripPriority",
    "bDenyGripping", "AngleLimit", "AngleSnap", "MaxSlideDistance", "LeverLimitPositive" }

--- FBPActorGripInformation fields logged on grip and release.
--- @type string[]
local GRIP_INFO_FIELDS = { "GripID", "GripCollisionType", "bIsSlotGrip", "Stiffness", "Damping", "GripDistance",
    "bColliding", "bIsLerping" }

--- FGripOverlap fields of the player's selected grip target.
--- @type string[]
local OVERLAP_FIELDS = { "ImplementsInterface", "CanBeClimbed", "IsDistanceGrip", "IsSlotGrip", "GeometryType", "PoseNumer" }

--- Most candidate classes reported in one session (keeps the log readable).
--- @type integer
local MAX_CANDIDATES = 60

--- True when config.probe is on.
--- @type boolean
local enabled = false

--- True when config.probePoses is on (hand-pose UFunction calls).
--- @type boolean
local posesEnabled = false

--- probe.log handle, or nil when it couldn't be opened.
--- @type file*|nil
local file = nil

--- Classes already described, by short class name.
--- @type table<string, boolean>
local described = {}

--- Candidate classes already reported, by short class name.
--- @type table<string, boolean>
local candidates = {}

--- Number of candidate classes reported.
--- @type integer
local candidateCount = 0

--- Classes whose hand poses were read (once per class).
--- @type table<string, boolean>
local posesRead = {}

--- Per-actor state at grip time, by actor key.
--- @type table<any, { time: number|nil, loc: table|nil, rot: table|nil }>
local grips = {}

--- Game time of the last release per actor key, to spot the game re-gripping
--- right after a one-frame drop.
--- @type table<string, number>
local lastRelease = {}

--- Motion controller fields that may drop a grip (hand too far from it).
local CONTROLLER_FIELDS = { "MaxHandDistanceInGrip", "bCanUseDistanceHandLimits" }

--- Player fields about the hand state.
local PLAYER_HAND_FIELDS = { "MaxHandDistance", "RightHandStick", "LeftHandStick", "RGripPressed", "LGripPressed",
    "HandPoseRight", "HandPoseLeft" }

--- Turn the probe on or off for this session and open probe.log.
--- @param cfg ModConfig merged config
--- @return nil
function Probe.init(cfg)
    enabled = cfg.probe == true
    posesEnabled = enabled and cfg.probePoses == true
    if enabled then
        file = io.open(Paths.modRoot() .. "/probe.log", "w")
    end
end

--- Whether the probe is on.
--- @return boolean
function Probe.isEnabled()
    return enabled
end

--- Log one probe line to the console and probe.log (no-op when off).
--- @param fmt string string.format pattern
--- @param ... any format arguments
--- @return nil
function Probe.line(fmt, ...)
    if not enabled then
        return
    end
    local ok, msg = pcall(string.format, fmt, ...)
    if not ok then
        msg = "format error: " .. tostring(msg)
    end
    Log.always("probe %s", msg)
    if file then
        pcall(function()
            file:write(msg, "\n")
            file:flush()
        end)
    end
end

--- Write several lines to probe.log only, flushed once (no-op when off). For
--- bulk data that would stall the game if printed line by line.
--- @param lines string[]
--- @return nil
function Probe.block(lines)
    if not enabled or not file or #lines == 0 then
        return
    end
    pcall(function()
        file:write("  ", table.concat(lines, "\n  "), "\n")
        file:flush()
    end)
end

--- "name=value" pairs for a list of property paths on one object.
--- @param obj any UObject or struct
--- @param paths string[][] property paths
--- @return string
local function pairsFor(obj, paths)
    local parts = {}
    for _, path in ipairs(paths) do
        table.insert(parts, path[#path] .. "=" .. Util.fmt(Tuning.readPath(obj, path)))
    end
    return table.concat(parts, " ")
end

--- "name=value" pairs for flat field names on one object.
--- @param obj any UObject or struct
--- @param names string[] field names
--- @return string
local function fieldsFor(obj, names)
    local paths = {}
    for _, name in ipairs(names) do
        table.insert(paths, { name })
    end
    return pairsFor(obj, paths)
end

--- The class chain of an object, e.g. "BP_Door_C < GrippableActor < Actor".
--- @param obj any UObject
--- @return string
local function superChain(obj)
    local names = {}
    local cls = Util.try(function() return obj:GetClass() end)
    for _ = 1, 8 do
        if not Util.isValid(cls) then
            break
        end
        table.insert(names, Util.name(cls))
        cls = Util.try(function() return cls:GetSuperStruct() end)
    end
    return table.concat(names, " < ")
end

--- The class's own properties (not inherited) as "Name:Type" strings,
--- plus value or object class for simple ones. Empty when the UE4SS build
--- has no ForEachProperty.
--- @param obj any UObject instance
--- @return string[] lines
--- @return any[] components ObjectProperty values that are live UObjects, as { name, obj }
local function ownProperties(obj)
    local lines, objects = {}, {}
    local cls = Util.try(function() return obj:GetClass() end)
    if not Util.isValid(cls) then
        return lines, objects
    end
    pcall(function()
        cls:ForEachProperty(function(prop)
            local name = Util.try(function() return prop:GetFName():ToString() end) or "?"
            local ptype = Util.try(function() return prop:GetClass():GetFName():ToString() end) or "?"
            local value = Util.try(function() return obj[name] end)
            local shown
            if ptype == "ObjectProperty" and Util.isValid(value) then
                shown = Util.className(value) or "?"
                table.insert(objects, { name = name, obj = value })
            else
                shown = Util.fmt(value)
            end
            table.insert(lines, string.format("%s:%s=%s", name, ptype, shown))
        end)
    end)
    return lines, objects
end

--- Report a class name seen at spawn that looks like furniture (once per class).
--- Safe to call from NotifyOnNewObject: reads only the class, not the object.
--- @param obj any newly constructed UObject
--- @param className string its short class name
--- @return nil
function Probe.candidate(obj, className)
    if not enabled or candidates[className] or candidateCount >= MAX_CANDIDATES then
        return
    end
    candidates[className] = true
    candidateCount = candidateCount + 1
    Probe.line("class %s | %s | %s", className, superChain(obj), tostring(Util.classFullName(obj)))
end

--- True when a component is a primitive with a physics body, so GetMass
--- exists on it. Calling a UFunction an object doesn't have ends the whole
--- callback on UE4SS 3.0.1 (run 3: GetMass on an AudioComponent).
--- @param comp any valid component
--- @return boolean
local function hasBody(comp)
    local cls = Util.className(comp) or ""
    return cls:match("MeshComponent$") ~= nil or cls == "BoxComponent" or cls == "SphereComponent"
        or cls == "CapsuleComponent"
end

--- Describe one actor of a class in full (once per class): class chain, own
--- properties, grip settings, components that look grip-related, and the
--- body's mass and damping.
--- @param actor any door or drawer actor
--- @param className string its short class name
--- @param reason string what triggered it (sweep, BeginPlay, OnGrip)
--- @return nil
function Probe.describe(actor, className, reason)
    if not enabled or described[className] then
        return
    end
    described[className] = true
    Probe.line("step describe %s (%s) %s", className, reason, Util.name(actor))
    Probe.line("  chain: %s", superChain(actor))
    local props, objects = ownProperties(actor)
    Probe.line("  own properties (%d): %s", #props, table.concat(props, ", "))

    local gripPaths = {}
    for _, field in ipairs(Tuning.FIELDS) do
        table.insert(gripPaths, field.path)
    end
    Probe.line("  grip settings: %s", pairsFor(actor, gripPaths))
    Probe.line("  grip extra: %s", pairsFor(actor, EXTRA_GRIP_PATHS))

    for _, entry in ipairs(objects) do
        local comp = entry.obj
        local mass = nil
        if hasBody(comp) then
            mass = Util.try(function() return comp:GetMass() end)
        end
        Probe.line("  component %s (%s): %s mass=%s linDamp=%s angDamp=%s", entry.name, Util.className(comp) or "?",
            fieldsFor(comp, COMPONENT_GRIP_FIELDS), Util.fmt(mass),
            Util.fmt(Tuning.readPath(comp, { "BodyInstance", "LinearDamping" })),
            Util.fmt(Tuning.readPath(comp, { "BodyInstance", "AngularDamping" })))
    end
end

--- Log a tuning result for one actor (first few per class, see grip_hooks).
--- @param actor any door or drawer
--- @param originals table<string, number> values before tuning
--- @param writes table<string, number> values written
--- @param failed string[] field names whose write didn't read back
--- @return nil
function Probe.tuned(actor, originals, writes, failed)
    local parts = {}
    for _, field in ipairs(Tuning.FIELDS) do
        local before = originals[field.name]
        if before ~= nil then
            local after = Tuning.readPath(actor, field.path)
            table.insert(parts, string.format("%s %s->%s", field.name, Util.fmt(before), Util.fmt(after)))
        end
    end
    Probe.line("tuned %s: %s%s", Util.name(actor), table.concat(parts, ", "),
        #failed > 0 and (" | write did NOT stick: " .. table.concat(failed, ",")) or "")
end

--- Location and rotation of the part that moves (the StaticMesh component if
--- there is one, else the root component).
--- @param actor any door or drawer
--- @return table|nil loc { X, Y, Z }
--- @return table|nil rot { Pitch, Yaw, Roll }
local function pose(actor)
    local comp = Util.try(function() return actor.StaticMesh end)
    if not Util.isValid(comp) then
        comp = Util.try(function() return actor.RootComponent end)
    end
    if not Util.isValid(comp) then
        return nil, nil
    end
    local loc = Util.try(function()
        local l = comp.RelativeLocation
        return { X = l.X, Y = l.Y, Z = l.Z }
    end)
    local rot = Util.try(function()
        local r = comp.RelativeRotation
        return { Pitch = r.Pitch, Yaw = r.Yaw, Roll = r.Roll }
    end)
    return loc, rot
end

--- The player character, if one exists.
--- @return any|nil
local player = Util.cached(function()
    return Util.try(function() return FindFirstOf("BP_PRPlayerCharacter_IKv4_C") end)
end)

--- "X/Y/Z" of a vector field, or "?".
--- @param obj any UObject or struct
--- @param field string FVector field name
--- @return string
local function vec(obj, field)
    local v = Util.try(function()
        local f = obj[field]
        return string.format("%.1f/%.1f/%.1f", f.X, f.Y, f.Z)
    end)
    return v or "?"
end

--- One line of hand state at grip or release: controller distance limits,
--- the player's hand flags, and the overlap grip target of each hand.
--- Property reads only; object names go through Util.name (validity-checked).
--- @param controller any UGripMotionControllerComponent (unwrapped, from the hook)
--- @return nil
local function handState(controller)
    local ctl = "?"
    if Util.isValid(controller) then
        ctl = fieldsFor(controller, CONTROLLER_FIELDS) .. " LastGripRootLocation=" .. vec(controller, "LastGripRootLocation")
    end
    Probe.line("  controller: %s", ctl)
    local p = player()
    if not p then
        return
    end
    Probe.line("  hands: %s inRight=%s inLeft=%s", fieldsFor(p, PLAYER_HAND_FIELDS),
        Util.name(Util.try(function() return p.ObjectInRightHand end)),
        Util.name(Util.try(function() return p.ObjectInLeftHand end)))
    for _, side in ipairs({ "Right", "Left" }) do
        local target = Util.try(function() return p["OverlapGrip" .. side] end)
        if target ~= nil then
            Probe.line("  overlap %s: object=%s %s", side,
                Util.name(Util.try(function() return target.Object end)), fieldsFor(target, OVERLAP_FIELDS))
        end
    end
end

--- The live UPlayerHandsConfig data asset (not the class default), or nil.
--- @return any|nil
local function handsConfig()
    local found = Util.try(function() return FindAllOf("PlayerHandsConfig") end)
    if type(found) ~= "table" then
        return nil
    end
    for _, obj in pairs(found) do
        if Util.isValid(obj) then
            local full = Util.try(function() return obj:GetFullName() end) or ""
            if not full:find("Default__", 1, true) then
                return obj
            end
        end
    end
    return nil
end

--- Check whether an actor and its StaticMesh have a hand pose (probePoses
--- only, once per class). Calls UPlayerHandsConfig:HaveHandsPoseForObject;
--- on UE4SS 3.0.1 a failing UFunction call ends the whole callback, so this
--- runs last in OnGrip.
--- @param actor any door or drawer
--- @param className string its short class name
--- @return nil
local function readPoses(actor, className)
    if not posesEnabled or posesRead[className] then
        return
    end
    posesRead[className] = true
    Probe.line("step poses %s", className)
    local cfg = handsConfig()
    if not cfg then
        Probe.line("  PlayerHandsConfig not found")
        return
    end
    Probe.line("  PlayerHandsConfig %s", Util.name(cfg))
    local targets = { { label = "actor", obj = actor } }
    local mesh = Util.try(function() return actor.StaticMesh end)
    if Util.isValid(mesh) then
        table.insert(targets, { label = "StaticMesh", obj = mesh })
    end
    for _, t in ipairs(targets) do
        Probe.line("  pose check %s", t.label)
        local have = cfg:HaveHandsPoseForObject(0, t.obj)
        Probe.line("  %s has primary pose: %s", t.label, tostring(have))
        -- Never call GetHandsPoseForObject: on UE4SS 3.0.1 converting its
        -- returned FPRHandPoseInfosPair (maps, splines) hard-crashed the game
        -- on the first grip (run 2, v0.1.1).
    end
end

--- Radius of one of the player's grab spheres, read only when the component
--- is a valid object (a property read on a null object crashes UE4SS 3.0.1).
--- @param p any player character
--- @param field string "GrabSphereRight" or "GrabSphereLeft"
--- @return string formatted radius, or "?"
local function sphereRadius(p, field)
    local sphere = Util.try(function() return p[field] end)
    if not Util.isValid(sphere) then
        return "?"
    end
    return Util.fmt(Util.try(function() return sphere.SphereRadius end))
end

--- OnGrip: log the grip the hand got and remember the door's position.
--- @param actor any door or drawer
--- @param className string its short class name
--- @param controller any UGripMotionControllerComponent (unwrapped)
--- @param gripInfo any FBPActorGripInformation (unwrapped)
--- @return nil
function Probe.onGrip(actor, className, controller, gripInfo)
    if not enabled then
        return
    end
    local key = Util.key(actor)
    local loc, rot = pose(actor)
    local time = Util.try(function() return actor:GetGameTimeSinceCreation() end)
    local since = "-"
    if key ~= nil then
        grips[key] = { time = time, loc = loc, rot = rot }
        local last = lastRelease[key]
        if type(last) == "number" and type(time) == "number" then
            since = string.format("%.3fs", time - last)
        end
    end
    Probe.line("grip %s by %s | since last release %s | info: %s | now: %s", Util.name(actor), Util.name(controller),
        since, fieldsFor(gripInfo, GRIP_INFO_FIELDS),
        pairsFor(actor, { Tuning.FIELDS[1].path, Tuning.FIELDS[2].path, Tuning.FIELDS[4].path }))
    handState(controller)

    local p = player()
    if p then
        for _, side in ipairs({ "Right", "Left" }) do
            local target = Util.try(function() return p["SelectedGripTarget" .. side] end)
            if target ~= nil then
                local primitive = Util.try(function() return target.OverlapedPrimitive end)
                local trigger = Util.try(function() return target.TriggerPrimitive end)
                Probe.line("  selected %s: object=%s primitive=%s trigger=%s %s", side,
                    Util.name(Util.try(function() return target.Object end)),
                    Util.isValid(primitive) and Util.name(primitive) or "-",
                    Util.isValid(trigger) and Util.name(trigger) or "-",
                    fieldsFor(target, OVERLAP_FIELDS))
            end
        end
        Probe.line("  grab spheres: right=%s left=%s", sphereRadius(p, "GrabSphereRight"), sphereRadius(p, "GrabSphereLeft"))
    end

    readPoses(actor, className)
end

--- Difference of two {X,Y,Z} or {Pitch,Yaw,Roll} tables as "a/b/c".
--- @param a table|nil before
--- @param b table|nil after
--- @param keys string[] component names
--- @return string
local function delta(a, b, keys)
    if not a or not b then
        return "?"
    end
    local parts = {}
    for _, k in ipairs(keys) do
        local da, db = a[k], b[k]
        table.insert(parts, (type(da) == "number" and type(db) == "number") and string.format("%.1f", db - da) or "?")
    end
    return table.concat(parts, "/")
end

--- OnGripRelease: log how long the grip lasted, how far the hand had drifted
--- (GripDistance) and how far the door or drawer moved.
--- @param actor any door or drawer
--- @param controller any UGripMotionControllerComponent (unwrapped)
--- @param gripInfo any FBPActorGripInformation (unwrapped)
--- @param socketed any bWasSocketed (unwrapped)
--- @return nil
function Probe.onRelease(actor, controller, gripInfo, socketed)
    if not enabled then
        return
    end
    local key = Util.key(actor)
    local start = key ~= nil and grips[key] or nil
    if key ~= nil then
        grips[key] = nil
    end
    local loc, rot = pose(actor)
    local now = Util.try(function() return actor:GetGameTimeSinceCreation() end)
    local held = (start and type(start.time) == "number" and type(now) == "number") and (now - start.time) or nil
    if key ~= nil and type(now) == "number" then
        lastRelease[key] = now
    end
    Probe.line("release %s by %s after %ss | drift=%s breakDistance=%s socketed=%s | moved loc %s rot %s",
        Util.name(actor), Util.name(controller), held and string.format("%.3f", held) or "?",
        Util.fmt(Tuning.readPath(gripInfo, { "GripDistance" })),
        Util.fmt(Tuning.readPath(actor, Tuning.FIELDS[1].path)),
        Util.fmt(socketed),
        delta(start and start.loc, loc, { "X", "Y", "Z" }),
        delta(start and start.rot, rot, { "Pitch", "Yaw", "Roll" }))
    Probe.line("  release info: %s", fieldsFor(gripInfo, GRIP_INFO_FIELDS))
    handState(controller)
end

return Probe
