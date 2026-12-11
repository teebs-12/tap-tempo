-- TapGroove: per-machine settings (SetExtState), adapted from Throw Editor's config.lua.
-- Lists and tables are stored as JSON strings.

local json = require("json")

local M = {}
local SECTION = "TapGroove"

M.defaults = {
  -- tapping
  keys_kick = "F,D",        -- computer keys per lane (comma-separated ImGui key names); two kick keys = double kick
  keys_snare = "J",
  keys_hat = "K",
  midi_kick = "36,35",      -- MIDI notes per lane (pads / e-drum), learnable
  midi_snare = "38,40,37",
  midi_hat = "42,44,46",
  tempo_mode = "detect",    -- "detect" or "project"
  grid = "auto",            -- "auto" or a quantize.GRIDS name
  strength = 1.0,
  bars = 0,                 -- 0 = from the taps, else 1 / 2 / 4
  -- search
  use_hat = false,
  exclude_fills = true,
  tempo_range = 0,          -- 0 = any tempo, else +/- percent
  -- preview / insert
  channel = 10,             -- MIDI channel (1-16) for preview and inserted notes
  sync_transport = false,   -- preview follows the transport when it is playing
  -- library: JSON array of { path, map }
  folders = "[]",
  -- drum maps: JSON { id -> { art -> {notes} } } edits made in Settings over the built-in maps
  map_overrides = "{}",
}

local NUMERIC = { strength = true, bars = true, tempo_range = true, channel = true }
local BOOLEAN = { use_hat = true, exclude_fills = true, sync_transport = true }

function M.get(key)
  local v = reaper.GetExtState(SECTION, key)
  if v == nil or v == "" then return M.defaults[key] end
  if NUMERIC[key] then return tonumber(v) or M.defaults[key] end
  if BOOLEAN[key] then return v == "1" end
  return v
end

function M.set(key, value)
  if BOOLEAN[key] then value = value and "1" or "0" end
  reaper.SetExtState(SECTION, key, tostring(value), true)
end

function M.get_json(key, fallback)
  local s = M.get(key)
  if not s or s == "" then return fallback end
  local ok, v = pcall(json.decode, s)
  if ok and v ~= nil then return v end
  return fallback
end

function M.set_json(key, value)
  M.set(key, json.encode(value))
end

-- "F, D" -> {"F", "D"}; "36,35" -> {36, 35} (numbers = true)
function M.list(key, numbers)
  local out = {}
  for item in (M.get(key) or ""):gmatch("[^,%s]+") do
    if numbers then
      local n = tonumber(item)
      if n then out[#out + 1] = math.floor(n) end
    else
      out[#out + 1] = item
    end
  end
  return out
end

function M.set_list(key, list)
  local t = {}
  for i, v in ipairs(list) do t[i] = tostring(v) end
  M.set(key, table.concat(t, ","))
end

return M
