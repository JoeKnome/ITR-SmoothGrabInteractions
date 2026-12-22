--[[
  Switch off the game's arm-length check while a door or drawer is held.

  The player Blueprint (BP_PRPlayerCharacter_IKv4, ReceiveTick) drops a held
  handle with grip type 6 when the hand is farther from the shoulder socket
  than MaxHandDistanceInGrip (arm length setting + 10 cm). It rewrites that
  limit every tick right before the check, so raising it from Lua never sticks
  (runs 5 and 6). The same tick reads the console variable
  cm.EnableArmLengthSettings: when it is on, bCanUseDistanceHandLimits is
  false and the check is skipped. So the mod turns it on from the first grip
  until the last release.

  Side effect handled here: with the variable on, pressing interact makes the
  game save the current hand-to-shoulder distance as the arm length setting.
  The setting is read at the first grip and put back at the last release.
]]

local Util = require("util")
local Log = require("log")
local Probe = require("probe")
local ArmSwitch = require("arm_switch")

local ArmLimit = {}

--- Console variable the player Blueprint reads every tick.
local CVAR = "cm.EnableArmLengthSettings"

--- Holders and the on/off decision.
local state = ArmSwitch.new()

--- Arm length setting read at the first grip, restored at the last release.
--- @type number|nil
local savedArmLength = nil

--- Controllers holding a door or drawer, by key, to spot ones a level change
--- destroyed before their release arrived.
--- @type table<any, any>
local holders = {}

--- The KismetSystemLibrary default object (static functions), or nil.
--- @type fun(): any|nil
local kismet = Util.cached(function()
    return Util.try(function() return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end)
end)

--- The live USettingsManager (not the class default), or nil.
--- @type fun(): any|nil
local settingsManager = Util.cached(function()
    local found = Util.try(function() return FindAllOf("SettingsManager") end)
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
end)

--- The player controller, or nil.
--- @type fun(): any|nil
local playerController = Util.cached(function()
    return Util.try(function() return FindFirstOf("PlayerController") end)
end)

--- Current value of the console variable, or nil when unreadable.
--- @param k any KismetSystemLibrary
--- @return boolean|nil
local function readCvar(k)
    return Util.try(function() return k:GetConsoleVariableBoolValue(CVAR) end)
end

--- Set the console variable through a console command.
--- @param k any KismetSystemLibrary
--- @param context any valid world context object (a door or drawer)
--- @param on boolean
--- @return nil
local function setCvar(k, context, on)
    local pc = playerController()
    Util.try(function() k:ExecuteConsoleCommand(context, CVAR .. (on and " 1" or " 0"), pc) end)
end

--- Current arm length setting, or nil.
--- @return number|nil
local function armLength()
    local sm = settingsManager()
    if not sm then
        return nil
    end
    local v = Util.try(function() return sm:GetArmLength() end)
    return type(v) == "number" and v or nil
end

--- Switch the check back on and restore the arm length setting if the
--- game changed it while the variable was on.
--- @param k any KismetSystemLibrary
--- @param context any valid world context object
--- @param why string for logs
--- @return nil
local function switchOff(k, context, why)
    setCvar(k, context, false)
    local now = readCvar(k)
    local current = armLength()
    local note = ""
    if savedArmLength ~= nil and current ~= nil and math.abs(current - savedArmLength) > 1e-3 then
        local sm = settingsManager()
        if sm then
            local saved = savedArmLength
            Util.try(function() sm:SetArmLength(saved) end)
            note = string.format(" armLength %s -> %s (restored)", Util.fmt(current), Util.fmt(saved))
        end
    end
    savedArmLength = nil
    Log.debug("arm switch off (%s): %s = %s%s", why, CVAR, Util.fmt(now), note)
    Probe.line("arm switch off%s: cvar=%s%s", why == "release" and "" or (" (" .. why .. ")"), Util.fmt(now), note)
end

--- Forget holders whose controller no longer exists, and switch the check
--- back on if none is left. Cheap when nothing is held.
--- @param context any valid world context object
--- @return nil
function ArmLimit.prune(context)
    local empty = state:prune(function(key)
        local alive = Util.isValid(holders[key])
        if not alive then
            holders[key] = nil
        end
        return alive
    end)
    if empty then
        local k = kismet()
        if k then
            switchOff(k, context, "hand gone")
        end
    end
end

--- A hand grabbed a door or drawer: switch the arm-length check off when it's
--- the first one held.
--- @param ctl any UGripMotionControllerComponent (unwrapped)
--- @param context any the door or drawer (world context)
--- @return nil
function ArmLimit.onGrip(ctl, context)
    local key = Util.key(ctl)
    if key == nil then
        return
    end
    ArmLimit.prune(context)
    holders[key] = ctl
    if not state:grip(key) then
        return
    end
    local k = kismet()
    if not k then
        Log.debug("arm switch: KismetSystemLibrary not found")
        return
    end
    savedArmLength = armLength()
    setCvar(k, context, true)
    local now = readCvar(k)
    Log.debug("arm switch on: %s = %s", CVAR, Util.fmt(now))
    Probe.line("arm switch on: cvar=%s armLength=%s", Util.fmt(now), Util.fmt(savedArmLength))
end

--- A hand let go of a door or drawer: switch the check back on after the
--- last one, and restore the arm length setting if the game changed it.
--- @param ctl any UGripMotionControllerComponent (unwrapped)
--- @param context any the door or drawer (world context)
--- @return nil
function ArmLimit.onRelease(ctl, context)
    local key = Util.key(ctl)
    if key == nil then
        return
    end
    holders[key] = nil
    if not state:release(key) then
        ArmLimit.prune(context)
        return
    end
    local k = kismet()
    if not k then
        return
    end
    switchOff(k, context, "release")
end

--- Switch a stale check back on (a reload or level change mid-grip): when
--- the variable is on and no hand is known to hold a door or drawer.
--- @param context any valid world context object
--- @return nil
function ArmLimit.reset(context)
    state:reset()
    holders = {}
    savedArmLength = nil
    -- Find the objects now, so the first grip doesn't pay for the searches.
    settingsManager()
    playerController()
    local k = kismet()
    if k and readCvar(k) == true then
        setCvar(k, context, false)
        Log.debug("arm switch: stale %s turned off", CVAR)
        Probe.line("arm switch reset: was on, now %s", Util.fmt(readCvar(k)))
    end
end

return ArmLimit
