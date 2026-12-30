--[[
  Decides when a door or drawer that nobody holds needs help closing, and how
  fast it should move. Pure Lua (no UE4SS), unit tested by tests/test_pure.lua.

  Two cases, both only while it is moving shut or was just let go:
    shove: it is about to hit closed too fast. The game bounces hits above a
           speed threshold (run 9), so it is slowed to just under that for the
           last frame or two. It was going to arrive anyway, so nothing is
           pulled in from afar.
    ajar:  it is within a small zone of closed. It is eased shut.
  Once started, an attempt keeps it moving shut until it is at closed, then
  asks for it to be put to sleep ("shut"). Some furniture touches its own door
  at closed and pushes it back open for as long as it is awake (run 10), so
  pushing harder only makes it jitter; asleep, it stays. An attempt gives up
  when something is in the way.
]]

local MagnetRule = {}

--- Limits per kind; distances in cm (drawer) or degrees (door), speeds per second.
--- @class MagnetLimits
--- @field zone number close enough to ease shut
--- @field done number counts as closed
--- @field near number counts as closed when it won't go further
--- @field cap number fastest it may hit closed
--- @field glide number speed it is eased shut with
--- @field still number slower than this counts as not moving

--- @type table<string, MagnetLimits>
MagnetRule.LIMITS = {
    drawer = { zone = 2.5, done = 0.3, near = 0.5, cap = 100, glide = 20, still = 1 },
    door = { zone = 5, done = 0.4, near = 1, cap = 150, glide = 40, still = 2 },
}

--- Frames of travel looked ahead for a hit: a speed set now only counts from
--- the next frame on, and frame times vary.
--- @type number
local LOOK_AHEAD = 2.5

--- Seconds an attempt may take before it gives up.
--- @type number
local MAX_SECONDS = 0.6

--- Frames in a row at closed before it is put to sleep, so it lands first.
--- @type integer
local SHUT_FRAMES = 2

--- Seconds after shutting it during which being woken at closed (the hand that
--- shoved it still touches it) puts it back to sleep at once. Not renewed by
--- that, so a hand can't be kept from opening it.
--- @type number
MagnetRule.GUARD_SECONDS = 1

--- @class MagnetState
--- @field limits MagnetLimits
--- @field prev number|nil gap at the previous step
--- @field wasHeld boolean whether a hand held it at the previous step
--- @field active number|nil seconds the current attempt has run
--- @field settled integer frames in a row at closed
--- @field guarding number seconds left of the guard after it was shut
--- @field blocked boolean gave up; waits until it leaves the zone or is held
local State = {}
State.__index = State

--- New state for one door or drawer.
--- @param kind "door"|"drawer"
--- @return MagnetState
function MagnetRule.new(kind)
    return setmetatable({ limits = MagnetRule.LIMITS[kind], prev = nil, wasHeld = false,
        active = nil, settled = 0, guarding = 0, blocked = false }, State)
end

--- It was shut a moment ago: put it back to sleep if it is woken at closed.
--- @param seconds number how long
--- @return nil
function State:guard(seconds)
    self.guarding = seconds
end

--- Continue an attempt: keep it closing, not too fast, until it rests.
--- @param gap number distance from closed
--- @param speed number closing speed (negative when opening)
--- @param dt number seconds since the previous step
--- @return number|nil speed closing speed to set, nil to leave it alone
--- @return string|nil why "slow", "glide", "blocked" or "shut" (put it to sleep)
function State:continue(gap, speed, dt)
    local limits = self.limits
    self.active = self.active + dt
    if gap <= limits.done then
        return nil, nil
    end
    if self.active > MAX_SECONDS then
        self.active = nil
        if gap <= limits.near then
            self:guard(MagnetRule.GUARD_SECONDS)
            return nil, "shut"
        end
        self.blocked = true
        return nil, "blocked"
    end
    if speed > limits.cap * 1.1 then
        return limits.cap, "slow"
    end
    if speed < limits.glide * 0.5 then
        return limits.glide, "glide"
    end
    return nil, nil
end

--- Advance one frame.
--- @param gap number distance from closed, 0 or more
--- @param dt number seconds since the previous step
--- @param held boolean whether a hand holds it
--- @return number|nil speed closing speed to set, nil to leave it alone
--- @return string|nil why reason; "shut" asks for it to be put to sleep
function State:step(gap, dt, held)
    local prev, wasHeld = self.prev, self.wasHeld
    self.prev, self.wasHeld = gap, held
    if held then
        self.active, self.blocked, self.settled, self.guarding = nil, false, 0, 0
        return nil, nil
    end
    local limits = self.limits
    self.settled = gap <= limits.done and self.settled + 1 or 0
    self.guarding = math.max(0, self.guarding - dt)
    if self.active ~= nil and self.settled >= SHUT_FRAMES then
        self.active = nil
        self:guard(MagnetRule.GUARD_SECONDS)
        return nil, "shut"
    end
    if self.active == nil and self.guarding > 0 and self.settled > 0 then
        return nil, "shut"
    end
    if prev == nil or dt <= 0 then
        return nil, nil
    end
    local speed = (prev - gap) / dt
    if self.active ~= nil then
        return self:continue(gap, speed, dt)
    end
    if speed > limits.cap and gap - speed * dt * LOOK_AHEAD <= 0 then
        self.blocked = false
        self.active = 0
        return limits.cap, "slow"
    end
    if gap > limits.zone then
        self.blocked = false
        return nil, nil
    end
    if self.blocked then
        return nil, nil
    end
    local letGo = wasHeld and speed > -limits.glide
    if letGo or speed > limits.still then
        self.active = 0
        if speed < limits.glide and gap > limits.done then
            return limits.glide, "glide"
        end
    end
    return nil, nil
end

return MagnetRule
