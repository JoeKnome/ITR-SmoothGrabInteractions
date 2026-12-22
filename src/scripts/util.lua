--[[
  Small guarded helpers for UE4SS objects. Every UObject access is wrapped in
  pcall: on UE4SS 3.0.1 a bad access can hard-error the whole mod.
]]

local Util = {}

--- Call fn under pcall and return its first result, or nil on error.
--- @param fn function code that may touch UObjects
--- @return any|nil
function Util.try(fn)
    local ok, v = pcall(fn)
    if ok then
        return v
    end
    return nil
end

--- Whether a value is a live UObject (userdata that reports IsValid()).
--- @param obj any value to check
--- @return boolean
function Util.isValid(obj)
    if type(obj) ~= "userdata" then
        return false
    end
    local ok, valid = pcall(function()
        return obj:IsValid()
    end)
    return ok and valid == true
end

--- Unwrap a hook param (RemoteUnrealParam) with :get(); nil on failure.
--- @param param any hook parameter
--- @return any|nil
function Util.unwrap(param)
    if param == nil then
        return nil
    end
    local ok, v = pcall(function()
        return param:get()
    end)
    if ok then
        return v
    end
    return nil
end

--- Object name (FName) of a UObject, or "?" when it isn't a valid object.
--- Checks IsValid first: UE4SS 3.0.1 wraps a null UObject pointer (an empty
--- object field, such as the grip target of an empty hand) in a userdata, and
--- calling GetFName on it reads address 0x18 and crashes the game. pcall does
--- not catch that.
--- @param obj any UObject
--- @return string
function Util.name(obj)
    if not Util.isValid(obj) then
        return "?"
    end
    return Util.try(function() return obj:GetFName():ToString() end) or "?"
end

--- Short class name of a UObject (e.g. "BP_Door_C"), or nil when it isn't a
--- valid object (see Util.name).
--- @param obj any UObject
--- @return string|nil
function Util.className(obj)
    if not Util.isValid(obj) then
        return nil
    end
    return Util.try(function() return obj:GetClass():GetFName():ToString() end)
end

--- Full name of a UObject's class ("BlueprintGeneratedClass /Game/....X_C"),
--- or nil when it isn't a valid object (see Util.name).
--- @param obj any UObject
--- @return string|nil
function Util.classFullName(obj)
    if not Util.isValid(obj) then
        return nil
    end
    return Util.try(function() return obj:GetClass():GetFullName() end)
end

--- Stable identity of an object while it lives: its address, else its full
--- name; nil when it isn't a valid object (see Util.name).
--- @param obj any UObject
--- @return any|nil
function Util.key(obj)
    if not Util.isValid(obj) then
        return nil
    end
    local addr = Util.try(function() return obj:GetAddress() end)
    if addr ~= nil then
        return addr
    end
    return Util.try(function() return obj:GetFullName() end)
end

--- Wrap an object lookup so the object is found once and reused while it
--- stays valid. FindFirstOf / FindAllOf scan every object in the game (about
--- 16 ms each in game, run 7), too slow to run on every grip.
--- @param find fun(): any lookup returning the object or nil
--- @return fun(): any getter returning the cached object, or a fresh lookup's
function Util.cached(find)
    local obj = nil
    return function()
        if obj ~= nil and Util.isValid(obj) then
            return obj
        end
        obj = find()
        if obj ~= nil and not Util.isValid(obj) then
            obj = nil
        end
        return obj
    end
end

--- Format a value compactly for logs: numbers with 4 significant digits,
--- booleans as true/false, strings as is, anything else as "?".
--- @param v any
--- @return string
function Util.fmt(v)
    local t = type(v)
    if t == "number" then
        if v == math.floor(v) and math.abs(v) < 1e15 then
            return string.format("%d", v)
        end
        return string.format("%.4g", v)
    end
    if t == "boolean" or t == "string" then
        return tostring(v)
    end
    return "?"
end

return Util
