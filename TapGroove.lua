-- @description TapGroove: draw or tap a kick/snare/hi-hat beat, find matching drum grooves in your MIDI libraries
-- @version 0.2.0
-- @author teebs-12
-- @link https://github.com/teebs-12/tap-tempo
-- @changelog
--   First ReaPack release: grid-first Finder (draw or tap kick, snare and hi-hat), folder path finder, General MIDI +
--   Toontrack extras drum map.
-- @about
--   Draw a beat on a step grid (kick, snare, hi-hat), or tap it on the computer keyboard or MIDI pads / e-drums
--   and it lands on the grid. TapGroove ranks the grooves in your folders by how close they are to it, near its
--   tempo. Hear the beat and the grooves through your own drum plugin (the "TapGroove Player" JSFX is put first in
--   the drum track's chain), then drag one onto a track: its notes are remapped to that track's drum plugin
--   (General MIDI, Superior Drummer 2, GetGood Drums or a map of your own).
--   Requires REAPER 6.0+ and ReaImGui 0.10+ (ReaPack: ReaTeam Extensions).
-- @provides
--   [nomain] lib/*.lua
--   [nomain] lib/json.LICENSE
--   [nomain] maps/*.lua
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

-- Re-running the action closes the window (toggle), and the action shows as on (e.g. a lit toolbar button) while
-- the window is open. Built-in since REAPER 7.03; optional.
if reaper.set_action_options then reaper.set_action_options(1 | 4) end

local Pf = require("platform")
local UI = require("ui")
UI.init(ImGui)
reaper.atexit(function()
  UI.shutdown()
  if reaper.set_action_options then reaper.set_action_options(8) end
end)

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
