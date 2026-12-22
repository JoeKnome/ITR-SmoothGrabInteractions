--[[
  Grip tuning math. Pure Lua (no UE4SS), unit tested by scripts/Test-Config.ps1.

  A door or drawer's grip settings are scaled by three player multipliers:
    hold  -> ConstraintBreakDistance: how far the hand may drift from the
             handle before the grip lets go (0 = never lets go)
    pull  -> ConstraintStiffness and ConstraintDamping: how hard the hand's
             grip pulls the door or drawer along
    reach -> PrimarySlotRange: how close the hand must be to the handle to get
             the snapped (posed) grip
  1 means vanilla for each.

  The Registry remembers each actor's original values and the values written,
  so applying twice never compounds the scaling.
]]

local Tuning = {}

--- Default multipliers (also used for a missing or unusable setting).
--- @type { hold: number, pull: number, reach: number }
Tuning.DEFAULTS = { hold = 2, pull = 4, reach = 2 }

--- One tuned field: where it lives on the actor and which multiplier scales it.
--- @class TunedField
--- @field name string short name for logs and the registry
--- @field path string[] property path from the actor
--- @field kind "hold"|"pull"|"reach" multiplier that applies

--- Fields written on actors that carry VR Expansion grip settings
--- (AGrippableActor.VRGripInterfaceSettings).
--- @type TunedField[]
Tuning.FIELDS = {
    { name = "breakDistance", path = { "VRGripInterfaceSettings", "ConstraintBreakDistance" }, kind = "hold" },
    { name = "stiffness", path = { "VRGripInterfaceSettings", "ConstraintStiffness" }, kind = "pull" },
    { name = "damping", path = { "VRGripInterfaceSettings", "ConstraintDamping" }, kind = "pull" },
    { name = "slotRange", path = { "VRGripInterfaceSettings", "PrimarySlotRange" }, kind = "reach" },
}

--- Values closer than this count as equal (floats read back from the game).
--- @type number
local EPSILON = 1e-3

--- Parse a multiplier from config text.
--- @param text string trimmed value from config.ini
--- @param allowZero boolean whether 0 is meaningful (hold: never let go)
--- @return number|nil value, or nil when unusable
--- @return string|nil problem why it's unusable (for the player warning)
function Tuning.parseMultiplier(text, allowZero)
    local n = tonumber(text)
    if n == nil or n ~= n or n == math.huge or n == -math.huge then
        return nil, "is not a number"
    end
    if n < 0 then
        return nil, "is negative"
    end
    if n == 0 and not allowZero then
        return nil, "must be above 0"
    end
    return n, nil
end

--- Scaled value for one field.
--- A hold multiplier of 0 means "never let go", which VR Expansion spells as a
--- break distance of 0. An original of 0 already means that, so it stays 0.
--- @param original number the game's value
--- @param kind "hold"|"pull"|"reach" which multiplier applies
--- @param multipliers { hold: number, pull: number, reach: number }
--- @return number value to write
function Tuning.target(original, kind, multipliers)
    local m = multipliers[kind]
    if kind == "hold" and (m == 0 or original == 0) then
        return 0
    end
    return original * m
end

--- Whether two field values are equal within read-back precision.
--- @param a number|nil
--- @param b number|nil
--- @return boolean
function Tuning.same(a, b)
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= EPSILON
end

--- Describe one multiplier, e.g. "pull 4x" or "hold never lets go".
--- @param label string multiplier name
--- @param m number multiplier value
--- @return string
local function one(label, m)
    if label == "hold" and m == 0 then
        return "hold never lets go"
    end
    return string.format("%s %sx", label, string.format("%g", m))
end

--- Describe the multipliers for the load line, e.g. "hold 4x, pull 4x, reach 2x".
--- @param multipliers { hold: number, pull: number, reach: number }
--- @return string
function Tuning.describe(multipliers)
    return table.concat({
        one("hold", multipliers.hold),
        one("pull", multipliers.pull),
        one("reach", multipliers.reach),
    }, ", ")
end

--- @class TuningRegistry
--- @field multipliers { hold: number, pull: number, reach: number }
--- @field entries table<any, { originals: table<string, number>, written: table<string, number> }>
local Registry = {}
Registry.__index = Registry

--- New registry for one session.
--- @param multipliers { hold: number, pull: number, reach: number }
--- @return TuningRegistry
function Tuning.newRegistry(multipliers)
    return setmetatable({ multipliers = multipliers, entries = {} }, Registry)
end

--- Plan the writes for one actor from its current values.
--- If the actor was tuned before and still holds the values written then,
--- nothing is written again. Otherwise (new actor, or the game reset the
--- values, or another actor reused the key) the current values are taken as
--- the originals.
--- @param key any stable actor identity
--- @param current table<string, number> current value per field name (missing = unreadable)
--- @return table<string, number> writes value per field name; empty when nothing to do
--- @return table<string, number> originals the originals the writes were scaled from
function Registry:plan(key, current)
    local entry = self.entries[key]
    if entry then
        local unchanged = true
        for name, value in pairs(entry.written) do
            if not Tuning.same(current[name], value) then
                unchanged = false
                break
            end
        end
        if unchanged then
            return {}, entry.originals
        end
    end

    local writes, originals = {}, {}
    for _, field in ipairs(Tuning.FIELDS) do
        local value = current[field.name]
        if type(value) == "number" then
            originals[field.name] = value
            local target = Tuning.target(value, field.kind, self.multipliers)
            if not Tuning.same(target, value) then
                writes[field.name] = target
            end
        end
    end
    self.entries[key] = { originals = originals, written = writes }
    return writes, originals
end

--- Read a value by property path (e.g. {"VRGripInterfaceSettings", "ConstraintStiffness"}).
--- Works on UE4SS objects and plain tables; every access is guarded.
--- @param obj any object or table to read from
--- @param path string[] property names, outermost first
--- @return any|nil value, or nil when any step fails
function Tuning.readPath(obj, path)
    local ok, value = pcall(function()
        local v = obj
        for _, name in ipairs(path) do
            v = v[name]
            if v == nil then
                return nil
            end
        end
        return v
    end)
    if ok then
        return value
    end
    return nil
end

--- Write a value by property path, in place (the last name is set on the
--- struct reached by the names before it).
--- @param obj any object or table to write to
--- @param path string[] property names, outermost first
--- @param value any value to set
--- @return boolean written false when any step failed
function Tuning.writePath(obj, path, value)
    local ok = pcall(function()
        local parent = obj
        for i = 1, #path - 1 do
            parent = parent[path[i]]
        end
        parent[path[#path]] = value
    end)
    return ok
end

--- Forget an actor (destroyed, or its writes didn't stick).
--- @param key any actor identity
--- @return nil
function Registry:forget(key)
    self.entries[key] = nil
end

return Tuning
