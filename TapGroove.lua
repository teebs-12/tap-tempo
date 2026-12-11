-- @description TapGroove: tap a kick/snare beat, find matching drum grooves in your MIDI libraries
-- @version 0.1.0
-- @author TapGroove
-- @about
--   Tap a beat on the computer keyboard, MIDI pads / e-drums or the drum-kit picture. TapGroove detects the
--   tempo (or uses the project's), quantizes the taps, and searches your groove folders for the closest kick and
--   snare patterns near that tempo. Preview them through your own drum plugin (the "TapGroove Player" JSFX is put
--   first in the drum track's chain), then drag one onto a track: its notes are remapped to that track's drum
--   plugin (General MIDI, Superior Drummer 2, GetGood Drums or a map of your own).
--   Requires REAPER 6.0+ and ReaImGui 0.10+ (ReaPack: ReaTeam Extensions).
-- @provides
--   [nomain] lib/*.lua
--   [nomain] lib/json.LICENSE
--   [nomain] maps/*.lua
--   [nomain] img/*.png
--   [effect] Effects/TapGroove/TapGroove Player.jsfx

local SCRIPT_NAME = "TapGroove"
local MIN_REAPER = 6.0

local function fail(msg)
  reaper.ShowMessageBox(msg, SCRIPT_NAME, 0)
end

local ver = tonumber(reaper.GetAppVersion():match("^(%d+%.%d+)")) or 0
if ver < MIN_REAPER then
  fail(string.format("%s needs REAPER %.2f or newer (this is %s).", SCRIPT_NAME, MIN_REAPER, reaper.GetAppVersion()))
  return
end

if not reaper.ImGui_GetBuiltinPath then
  fail(SCRIPT_NAME .. " needs the ReaImGui extension.\n\n" ..
    "Install it: Extensions → ReaPack → Browse packages → search “ReaImGui” → right-click → Install → Apply,\n" ..
    "then restart REAPER.")
  return
end
local script_dir = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or "./"
package.path = script_dir .. "lib/?.lua;" .. script_dir .. "maps/?.lua;" .. reaper.ImGui_GetBuiltinPath() ..
    "/?.lua;" .. package.path
local ok, ImGui = pcall(function() return require("imgui")("0.10") end)
if not ok then
  fail(SCRIPT_NAME .. " needs ReaImGui 0.10 or newer (update it with Extensions → ReaPack → Synchronize packages).\n\n" ..
    tostring(ImGui))
  return
end

-- Re-running the action closes the window (toggle). Built-in since REAPER 7.03; optional.
if reaper.set_action_options then reaper.set_action_options(1) end

local Pf = require("platform")
local UI = require("ui")
UI.init(ImGui, script_dir)
reaper.atexit(function() UI.shutdown() end)

local function loop()
  local ok2, open = pcall(UI.frame)
  if not ok2 then
    local msg = "TapGroove error: " .. tostring(open) .. "\n"
    reaper.ShowConsoleMsg(msg)
    local f = io.open(Pf.join(Pf.data_dir(), "error.log"), "a")
    if f then f:write(os.date("%Y-%m-%d %H:%M:%S "), msg) f:close() end
    return
  end
  if open then reaper.defer(loop) end
end
reaper.defer(loop)
