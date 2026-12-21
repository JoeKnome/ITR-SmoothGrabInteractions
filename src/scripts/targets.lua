--[[
  Which actor classes the mod tunes, and which it reports while probing.
  Pure Lua, unit tested by scripts/Test-Config.ps1.

  Furniture (BP_SpawnFurnitureBySockets_C) spawns its cabinet doors as
  BP_Door_C and, by the type dump's GetDoorComponents(doors, Boxes), its
  drawers as BP_Box_C. Stash chests (BPA_Stash_C and children) are left alone:
  their grip is already easy.
]]

local Targets = {}

--- Blueprint classes whose grip settings are tuned, by short class name.
--- @type string[]
Targets.CLASSES = { "BP_Door_C", "BP_Box_C" }

--- Blueprint functions hooked on each target class, in registration order.
--- ReceiveBeginPlay tunes each new actor; OnGrip and OnGripRelease are for the
--- probe (and OnGrip also tunes an actor whose BeginPlay was missed).
--- @type string[]
Targets.FUNCTIONS = { "ReceiveBeginPlay", "OnGrip", "OnGripRelease" }

--- Lowercase name fragments of classes worth reporting while probing.
--- @type string[]
local CANDIDATE_WORDS = { "door", "drawer", "box", "cabinet", "locker", "furniture", "handle", "shelf", "desk", "safe", "fridge", "wardrobe", "hatch" }

--- Lowercase name fragments never tuned or reported (stash chests, boxes of ammo).
--- @type string[]
local EXCLUDED_WORDS = { "stash", "ammo", "hitbox", "collisionbox", "blockingvolume" }

--- Whether a short class name is one the mod tunes.
--- @param className string|nil e.g. "BP_Door_C"
--- @return boolean
function Targets.isTarget(className)
    if type(className) ~= "string" then
        return false
    end
    for _, name in ipairs(Targets.CLASSES) do
        if name == className then
            return true
        end
    end
    return false
end

--- Whether a class name looks like a door, drawer or other furniture part, so
--- the probe should report it. Targets always count; stashes never do.
--- @param className string|nil short class name
--- @return boolean
function Targets.isCandidate(className)
    if type(className) ~= "string" then
        return false
    end
    if Targets.isTarget(className) then
        return true
    end
    local lower = className:lower()
    for _, word in ipairs(EXCLUDED_WORDS) do
        if lower:find(word, 1, true) then
            return false
        end
    end
    for _, word in ipairs(CANDIDATE_WORDS) do
        if lower:find(word, 1, true) then
            return true
        end
    end
    return false
end

--- Pull the "/Game/..." class path out of a UClass full name
--- ("BlueprintGeneratedClass /Game/A/B.B_C" -> "/Game/A/B.B_C").
--- @param fullName string|nil result of GetClass():GetFullName()
--- @return string|nil path, or nil when there is none
function Targets.classPath(fullName)
    if type(fullName) ~= "string" then
        return nil
    end
    return fullName:match("%s(/.+)$")
end

return Targets
