--[[
  Recorder for one door's or drawer's movement. Pure Lua (no UE4SS), unit
  tested by tests/test_pure.lua. Used by motion.lua, which only records when the
  dev flags probe and probeMotion are on.

  A sample is a time, the gap to the closed pose (cm for drawers, degrees for
  doors) and optionally the hinge angle the game reads. Samples that barely
  changed are skipped, and the oldest are dropped when the trace gets long:
  the end, where it closes and rebounds, is the part that matters.
]]

local MotionTrace = {}

--- Smallest change in gap worth a new sample (cm or degrees).
--- @type number
local MIN_CHANGE = 0.05

--- Most samples kept; the oldest DROP_COUNT go when it's exceeded.
--- @type integer
local MAX_SAMPLES = 900

--- @type integer
local DROP_COUNT = 300

--- Samples written per log line.
--- @type integer
local PER_LINE = 12

--- @class MotionTrace
--- @field samples { t: number, gap: number, swing: number|nil, mark: string|nil }[]
--- @field dropped integer samples removed from the front
--- @field low number|nil smallest gap seen
--- @field high number|nil largest gap seen
local Trace = {}
Trace.__index = Trace

--- New empty trace.
--- @return MotionTrace
function MotionTrace.new()
    return setmetatable({ samples = {}, dropped = 0, low = nil, high = nil }, Trace)
end

--- Smallest signed difference between two angles, in degrees (-180 to 180).
--- @param a number
--- @param b number
--- @return number a minus b
function MotionTrace.angleDelta(a, b)
    return (a - b + 180) % 360 - 180
end

--- Add a sample. Skipped when the gap barely changed, unless it has a mark.
--- @param t number seconds since the trace started
--- @param gap number distance or angle from closed
--- @param swing number|nil hinge angle as the game reads it (doors)
--- @param mark string|nil event at this moment, e.g. "grip"
--- @return nil
function Trace:add(t, gap, swing, mark)
    local last = self.samples[#self.samples]
    if last and mark == nil and math.abs(gap - last.gap) < MIN_CHANGE then
        return
    end
    table.insert(self.samples, { t = t, gap = gap, swing = swing, mark = mark })
    self.low = math.min(self.low or gap, gap)
    self.high = math.max(self.high or gap, gap)
    if #self.samples > MAX_SAMPLES then
        self.samples = table.move(self.samples, DROP_COUNT + 1, #self.samples, 1, {})
        self.dropped = self.dropped + DROP_COUNT
    end
end

--- How far it moved in total (largest minus smallest gap).
--- @return number
function Trace:range()
    if self.low == nil then
        return 0
    end
    return self.high - self.low
end

--- The trace as log lines: "t:gap" or "t:gap/swing" entries, with marks as
--- "[mark]" in front of the sample they belong to.
--- @return string[]
function Trace:lines()
    local lines, parts = {}, {}
    for _, s in ipairs(self.samples) do
        local text = string.format("%.3f:%.2f", s.t, s.gap)
        if s.swing ~= nil then
            text = text .. string.format("/%.2f", s.swing)
        end
        if s.mark ~= nil then
            text = "[" .. s.mark .. "]" .. text
        end
        table.insert(parts, text)
        if #parts == PER_LINE then
            table.insert(lines, table.concat(parts, " "))
            parts = {}
        end
    end
    if #parts > 0 then
        table.insert(lines, table.concat(parts, " "))
    end
    return lines
end

return MotionTrace
