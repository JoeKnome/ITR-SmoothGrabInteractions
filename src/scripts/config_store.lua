--[[
  Load the player's config.ini and merge it over hard defaults.

  The zip ships no config file. On first load, when config.ini is missing,
  the mod writes a commented default file, so later updates never overwrite
  the player's values. A player setting that an existing file lacks (a new one
  after an update) is added to it at its default. A value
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
--- @field magnetShut boolean ease doors and drawers shut (false = none of that code runs)
--- @field debugLogs boolean dev: verbose logs
--- @field probe boolean dev: probe lines and probe.log
--- @field probePoses boolean dev: also read hand-pose data during the probe
--- @field probeMotion boolean dev: also log how doors and drawers move while closing
--- @field configPath string where config.ini lives
--- @field status "loaded"|"created"|"missing"
--- @field added string[] settings added to an existing config.ini
--- @field warnings string[] player-facing warnings

--- Multiplier settings: config key, field in ModConfig, Tuning kind, whether 0 is allowed.
--- @type { key: string, field: string, kind: string, allowZero: boolean }[]
local MULTIPLIERS = {
    { key = "gripHold", field = "gripHold", kind = "hold", allowZero = true },
    { key = "pullStrength", field = "pullStrength", kind = "pull", allowZero = false },
    { key = "grabReach", field = "grabReach", kind = "reach", allowZero = false },
}

--- True/false settings: magnetShut is for players, the rest are dev only (not
--- in the generated file).
--- @type string[]
local FLAGS = { "magnetShut", "debugLogs", "probe", "probePoses", "probeMotion" }

--- Player settings as written to config.ini, in order: each with its comment
--- and default value. One that an existing file lacks is added to it, so a new
--- setting only needs an entry here.
--- @type { key: string, lines: string[] }[]
local PLAYER_SETTINGS = {
    { key = "gripHold", lines = {
        "; gripHold: how far your hand can move away from a drawer or door handle",
        ";   before it lets go. 2 = twice as far. 0 = never lets go until you",
        ";   release the grip button.",
        "gripHold = " .. string.format("%g", Tuning.DEFAULTS.hold),
    } },
    { key = "pullStrength", lines = {
        "; pullStrength: how strongly your hand pulls the drawer or door along.",
        "pullStrength = " .. string.format("%g", Tuning.DEFAULTS.pull),
    } },
    { key = "grabReach", lines = {
        "; grabReach: how close your hand has to be to the handle to grab it.",
        ";   2 = grabs from twice as far.",
        "grabReach = " .. string.format("%g", Tuning.DEFAULTS.reach),
    } },
    { key = "magnetShut", lines = {
        "; magnetShut: drawers and doors that are almost closed ease shut, and don't",
        ";   bounce back open when you shove them. true or false. false = the game's",
        ";   normal closing; the grabbing settings still work.",
        "magnetShut = true",
    } },
}

--- Settings as config.ini text: each after a blank line.
--- @param settings { key: string, lines: string[] }[]
--- @param newline string line ending
--- @return string
local function render(settings, newline)
    local parts = {}
    for _, setting in ipairs(settings) do
        table.insert(parts, newline .. table.concat(setting.lines, newline) .. newline)
    end
    return table.concat(parts)
end

--- Text of the config.ini written on first load. Player settings only.
--- @type string
ConfigStore.DEFAULT_TEXT = table.concat({
    "; Smooth Grab Interactions settings",
    "; Change a value, save, then restart the game (or UE4SS mods).",
    "; For the numbers, 1 = the game's normal behavior, bigger = easier.",
    "",
}, "\r\n") .. render(PLAYER_SETTINGS, "\r\n")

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

--- Player settings an existing config.ini doesn't have. One that is there on a
--- line that can't be read (no =) doesn't count as missing: once the player
--- fixes that line, an added one would override it.
--- @param text string file contents
--- @param entries table<string, IniEntry> its readable settings
--- @return { key: string, lines: string[] }[]
local function missingSettings(text, entries)
    local mentioned = {}
    for line in text:gsub("^\239\187\191", ""):gmatch("[^\r\n]+") do
        local word = line:match("^%s*([%w_]+)")
        if word then
            mentioned[word:lower()] = true
        end
    end
    local missing = {}
    for _, setting in ipairs(PLAYER_SETTINGS) do
        local lower = setting.key:lower()
        if not entries[lower] and not mentioned[lower] then
            table.insert(missing, setting)
        end
    end
    return missing
end

--- Add settings to the end of an existing config.ini. Only appends, so what
--- the player wrote can't be lost. Without write access nothing changes and
--- the defaults apply anyway.
--- @param path string filesystem path
--- @param text string its current contents
--- @param settings { key: string, lines: string[] }[]
--- @return boolean written
local function appendSettings(path, text, settings)
    if text:find("\0", 1, true) then
        return false -- saved as UTF-16: plain text would garble it
    end
    local newline = (text:find("\r\n", 1, true) or not text:find("\n", 1, true)) and "\r\n" or "\n"
    local f = io.open(path, "ab")
    if not f then
        return false
    end
    local lead = (text == "" or text:sub(-1) == "\n") and "" or newline
    local ok = f:write(lead .. render(settings, newline))
    return f:close() == true and ok ~= nil
end

--- Parse a true/false setting. on/off, yes/no and 1/0 work too: 1.1.0 wrote
--- "on" and told players to use "off".
--- @param entry IniEntry the setting's entry
--- @param default boolean value when empty or unreadable
--- @param warnings string[] list to append a warning to
--- @return boolean value
local function parseBool(entry, default, warnings)
    local v = entry.value:lower()
    if v == "true" or v == "yes" or v == "on" or v == "1" then
        return true
    end
    if v == "false" or v == "no" or v == "off" or v == "0" then
        return false
    end
    if v == "" then
        return default
    end
    table.insert(warnings, string.format(
        "config.ini line %d: %s = %q is not true or false; using %s", entry.line, entry.key, entry.value, tostring(default)))
    return default
end

--- The three multipliers of a config, keyed the way Tuning expects.
--- @param cfg ModConfig
--- @return { hold: number, pull: number, reach: number }
function ConfigStore.multipliers(cfg)
    return { hold = cfg.gripHold, pull = cfg.pullStrength, reach = cfg.grabReach }
end

--- Load config.ini (creating it with defaults when missing, and adding player
--- settings it lacks); always returns a
--- complete config table. Does not log; call ConfigStore.logStatus after Log.setEnabled.
--- @return ModConfig
function ConfigStore.load()
    --- @type ModConfig
    local cfg = {
        gripHold = Tuning.DEFAULTS.hold,
        pullStrength = Tuning.DEFAULTS.pull,
        grabReach = Tuning.DEFAULTS.reach,
        magnetShut = true,
        debugLogs = false,
        probe = false,
        probePoses = false,
        probeMotion = false,
        configPath = Paths.configFile(),
        status = "loaded",
        added = {},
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

    local missing = missingSettings(text, entries)
    if #missing > 0 and appendSettings(cfg.configPath, text, missing) then
        for _, setting in ipairs(missing) do
            table.insert(cfg.added, setting.key)
        end
    end

    local known = {}
    for _, m in ipairs(MULTIPLIERS) do
        known[m.key:lower()] = true
    end
    for _, flag in ipairs(FLAGS) do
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
    for _, flag in ipairs(FLAGS) do
        local entry = entries[flag:lower()]
        if entry then
            cfg[flag] = parseBool(entry, cfg[flag], cfg.warnings)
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
    if #cfg.added > 0 then
        Log.debug("config.ini: added %s", table.concat(cfg.added, ", "))
    end
    Log.debug("magnetShut=%s", tostring(cfg.magnetShut))
    Log.debug("%s, probe=%s, probePoses=%s, probeMotion=%s",
        Tuning.describe(ConfigStore.multipliers(cfg)), tostring(cfg.probe), tostring(cfg.probePoses),
        tostring(cfg.probeMotion))
end

return ConfigStore
