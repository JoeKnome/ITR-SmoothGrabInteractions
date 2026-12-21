--[[
  Load the player's config.ini and merge it over hard defaults.

  The zip ships no config file. On first load, when config.ini is missing,
  the mod writes a commented default file, so later updates never overwrite
  the player's values. Missing settings fall back to defaults silently. A value
  that isn't usable, an unknown setting name (likely a typo) or a line that
  can't be read falls back too, with a player-facing warning printed even
  with debugLogs off. Loading never throws.
]]

local Paths = require("paths")
local Log = require("log")
local Tuning = require("tuning")
local Ini = require("ini")

local ConfigStore = {}

--- @class ModConfig
--- @field gripHold number hold multiplier (0 = never lets go)
--- @field pullStrength number pull multiplier (> 0)
--- @field grabReach number reach multiplier (> 0)
--- @field debugLogs boolean dev: verbose logs
--- @field probe boolean dev: probe lines and probe.log
--- @field probePoses boolean dev: also read hand-pose data during the probe
--- @field configPath string where config.ini lives
--- @field status "loaded"|"created"|"missing"
--- @field warnings string[] player-facing warnings

--- Multiplier settings: config key, field in ModConfig, Tuning kind, whether 0 is allowed.
--- @type { key: string, field: string, kind: string, allowZero: boolean }[]
local MULTIPLIERS = {
    { key = "gripHold", field = "gripHold", kind = "hold", allowZero = true },
    { key = "pullStrength", field = "pullStrength", kind = "pull", allowZero = false },
    { key = "grabReach", field = "grabReach", kind = "reach", allowZero = false },
}

--- Dev-only true/false settings (not in the generated file), default off.
--- @type string[]
local DEV_FLAGS = { "debugLogs", "probe", "probePoses" }

--- Text of the config.ini written on first load. Player settings only.
--- @type string
ConfigStore.DEFAULT_TEXT = table.concat({
    "; Smooth Grab Interactions settings",
    "; Change a number, save, then restart the game (or UE4SS mods).",
    "; 1 = the game's normal behavior. Bigger numbers = easier.",
    "",
    "; gripHold: how far your hand can move away from a drawer or door handle",
    ";   before it lets go. 4 = four times as far. 0 = never lets go until you",
    ";   release the grip button.",
    "gripHold = " .. string.format("%g", Tuning.DEFAULTS.hold),
    "",
    "; pullStrength: how strongly your hand pulls the drawer or door along.",
    "pullStrength = " .. string.format("%g", Tuning.DEFAULTS.pull),
    "",
    "; grabReach: how close your hand has to be to the handle to grab it.",
    ";   2 = grabs from twice as far.",
    "grabReach = " .. string.format("%g", Tuning.DEFAULTS.reach),
    "",
}, "\r\n")

--- Read a whole file.
--- @param path string filesystem path
--- @return string|nil text contents, or nil when the file can't be opened
local function readFile(path)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local text = f:read("a")
    f:close()
    return text or ""
end

--- Write the default config file.
--- @param path string filesystem path
--- @return boolean written
--- @return string|nil err reason when not written
local function writeDefault(path)
    local f, err = io.open(path, "wb")
    if not f then
        return false, tostring(err)
    end
    local ok, writeErr = f:write(ConfigStore.DEFAULT_TEXT)
    f:close()
    if not ok then
        return false, tostring(writeErr)
    end
    return true, nil
end

--- Parse a true/false setting.
--- @param entry IniEntry the setting's entry
--- @param warnings string[] list to append a warning to
--- @return boolean value (false when unreadable)
local function parseBool(entry, warnings)
    local v = entry.value:lower()
    if v == "true" or v == "yes" or v == "on" or v == "1" then
        return true
    end
    if v == "false" or v == "no" or v == "off" or v == "0" or v == "" then
        return false
    end
    table.insert(warnings, string.format(
        "config.ini line %d: %s = %q is not true or false; using false", entry.line, entry.key, entry.value))
    return false
end

--- The three multipliers of a config, keyed the way Tuning expects.
--- @param cfg ModConfig
--- @return { hold: number, pull: number, reach: number }
function ConfigStore.multipliers(cfg)
    return { hold = cfg.gripHold, pull = cfg.pullStrength, reach = cfg.grabReach }
end

--- Load config.ini (creating it with defaults when missing); always returns a
--- complete config table. Does not log; call ConfigStore.logStatus after Log.setEnabled.
--- @return ModConfig
function ConfigStore.load()
    --- @type ModConfig
    local cfg = {
        gripHold = Tuning.DEFAULTS.hold,
        pullStrength = Tuning.DEFAULTS.pull,
        grabReach = Tuning.DEFAULTS.reach,
        debugLogs = false,
        probe = false,
        probePoses = false,
        configPath = Paths.configFile(),
        status = "loaded",
        warnings = {},
    }

    local text = readFile(cfg.configPath)
    if text == nil then
        local written, err = writeDefault(cfg.configPath)
        if not written then
            cfg.status = "missing"
            table.insert(cfg.warnings, string.format(
                "could not create config.ini (%s); using defaults", tostring(err)))
            return cfg
        end
        cfg.status = "created"
        text = ConfigStore.DEFAULT_TEXT
    end

    local entries, problems = Ini.parse(text)
    for _, problem in ipairs(problems) do
        table.insert(cfg.warnings, "config.ini " .. problem)
    end

    local known = {}
    for _, m in ipairs(MULTIPLIERS) do
        known[m.key:lower()] = true
    end
    for _, flag in ipairs(DEV_FLAGS) do
        known[flag:lower()] = true
    end
    for lower, entry in pairs(entries) do
        if not known[lower] then
            table.insert(cfg.warnings, string.format(
                "config.ini line %d: unknown setting %q (ignored; check the spelling)", entry.line, entry.key))
        end
    end

    for _, m in ipairs(MULTIPLIERS) do
        local entry = entries[m.key:lower()]
        if entry and entry.value ~= "" then
            local value, problem = Tuning.parseMultiplier(entry.value, m.allowZero)
            if value then
                cfg[m.field] = value
            else
                table.insert(cfg.warnings, string.format("config.ini line %d: %s = %q %s; using %g",
                    entry.line, entry.key, entry.value, problem, cfg[m.field]))
            end
        end
    end
    for _, flag in ipairs(DEV_FLAGS) do
        local entry = entries[flag:lower()]
        if entry then
            cfg[flag] = parseBool(entry, cfg.warnings)
        end
    end
    return cfg
end

--- Print config warnings (always) and status lines (debug only).
--- Call once after Log.setEnabled.
--- @param cfg ModConfig result of ConfigStore.load
--- @return nil
function ConfigStore.logStatus(cfg)
    for _, warning in ipairs(cfg.warnings or {}) do
        Log.always("WARNING: %s", warning)
    end
    Log.debug("config %s: %s", cfg.status, tostring(cfg.configPath))
    Log.debug("%s, probe=%s, probePoses=%s",
        Tuning.describe(ConfigStore.multipliers(cfg)), tostring(cfg.probe), tostring(cfg.probePoses))
end

return ConfigStore
