--[[
  Smooth Grab Interactions — Into the Radius 1 (UE4SS Lua)

  Entry point only: load config, start the probe, install hooks, print the load line.
  Design: docs/design.md
]]

local VERSION = require("version")
local Log = require("log")
local ConfigStore = require("config_store")
local Tuning = require("tuning")
local Probe = require("probe")
local GripHooks = require("grip_hooks")
local Motion = require("motion")

--- Merged player config (defaults + config.ini, created if missing).
local config = ConfigStore.load()

-- Gate debug logging before any further Log.debug calls. Config warnings
-- print regardless of debugLogs.
Log.setEnabled(config.debugLogs == true)
ConfigStore.logStatus(config)
Probe.init(config)
Motion.init(config)

-- Door and drawer hooks attach later, when the first one exists (see grip_hooks.lua).
local multipliers = ConfigStore.multipliers(config)
local watching = GripHooks.install(multipliers)

-- Always-on load confirmation (with config warnings, the only unconditional prints).
Log.always("Smooth Grab Interactions v%s loaded (%s%s)",
    VERSION, Tuning.describe(multipliers), watching and "" or ", door watcher FAILED")
