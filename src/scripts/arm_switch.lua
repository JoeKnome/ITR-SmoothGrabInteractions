--[[
  When to switch the game's arm-length check off (pure, no UE4SS).

  Every tick the player Blueprint drops a door or drawer handle (grip type 6)
  when the hand is farther from the shoulder than the arm-length limit,
  unless the console variable cm.EnableArmLengthSettings is on. The mod turns
  it on while at least one hand holds a door or drawer, and off when the last
  one lets go. Hands are counted by controller, so letting go with one hand
  doesn't cut off the other.
]]

local ArmSwitch = {}

--- @class ArmSwitchState
--- @field holders table<any, boolean> controllers holding a door or drawer
--- @field count integer number of holders
local State = {}
State.__index = State

--- New switch state, off.
--- @return ArmSwitchState
function ArmSwitch.new()
    return setmetatable({ holders = {}, count = 0 }, State)
end

--- A controller grabbed a door or drawer.
--- @param key any controller identity
--- @return boolean turnOn true when this is the first holder
function State:grip(key)
    if self.holders[key] then
        return false
    end
    self.holders[key] = true
    self.count = self.count + 1
    return self.count == 1
end

--- A controller let go of a door or drawer.
--- @param key any controller identity
--- @return boolean turnOff true when no holder is left
function State:release(key)
    if not self.holders[key] then
        return false
    end
    self.holders[key] = nil
    self.count = self.count - 1
    return self.count == 0
end

--- Forget holders that no longer exist (a level change while holding a
--- handle destroys the controller, and its release never arrives).
--- @param isAlive fun(key: any): boolean whether a holder still exists
--- @return boolean turnOff true when this left no holder (and there was one)
function State:prune(isAlive)
    if self.count == 0 then
        return false
    end
    for key in pairs(self.holders) do
        if not isAlive(key) then
            self.holders[key] = nil
            self.count = self.count - 1
        end
    end
    return self.count == 0
end

--- Whether any controller holds a door or drawer.
--- @return boolean
function State:isOn()
    return self.count > 0
end

--- Forget every holder (level change, mod reload).
--- @return nil
function State:reset()
    self.holders = {}
    self.count = 0
end

return ArmSwitch
