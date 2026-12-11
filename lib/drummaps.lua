-- TapGroove: drum maps. A map lists, for each canonical articulation, the MIDI note(s) a drum plugin or a
-- groove library uses for it. Built-in maps live in maps/*.lua; custom maps are tables of the same shape.
-- Pure Lua, unit-tested offline.

local M = {}

-- Canonical articulations, in display order.
M.ARTICULATIONS = {
  { "kick", "Kick" },
  { "snare", "Snare (center)" }, { "snare_rim", "Snare rimshot" }, { "snare_side", "Snare sidestick" },
  { "hh_closed", "Hi-hat closed" }, { "hh_tip", "Hi-hat tip" }, { "hh_open", "Hi-hat open" },
  { "hh_pedal", "Hi-hat pedal" },
  { "tom1", "Tom 1" }, { "tom2", "Tom 2" }, { "tom3", "Tom 3 (floor)" }, { "tom4", "Tom 4 (floor)" },
  { "crash1", "Crash 1" }, { "crash2", "Crash 2" }, { "ride", "Ride" }, { "ride_bell", "Ride bell" },
  { "china", "China" }, { "splash", "Splash" },
}

-- Which tap lane an articulation counts as when matching. Others are ignored for matching.
M.LANE = {
  kick = "kick",
  snare = "snare", snare_rim = "snare", snare_side = "snare",
  hh_closed = "hat", hh_tip = "hat", hh_open = "hat", ride = "hat", ride_bell = "hat",
}

-- When a target map has no note for an articulation, use the next one in this chain.
M.FALLBACK = {
  snare_rim = "snare", snare_side = "snare",
  hh_tip = "hh_closed", hh_open = "hh_closed", hh_pedal = "hh_closed",
  tom4 = "tom3", tom3 = "tom2", tom2 = "tom1",
  crash2 = "crash1", china = "crash2", splash = "crash1",
  ride_bell = "ride", ride = "hh_closed",
}

M.BUILTIN = { "gm", "gmx", "sd2", "ggd" }

local cache = {}
M.custom = {}    -- id -> map table (custom maps, set by the UI from saved settings)
M.overrides = {} -- id -> { art -> {notes} } edits made in Settings, applied over the map's own notes

-- Load a map by id (built-in via require, or custom). Returns the map with `base` maps merged in.
function M.get(id)
  if cache[id] then return cache[id] end
  local raw = M.custom[id]
  if not raw then
    local builtin = false
    for _, b in ipairs(M.BUILTIN) do if b == id then builtin = true end end
    if not builtin then return nil end -- only maps/*.lua are loaded with require
    local ok, m = pcall(require, id)
    if not ok or type(m) ~= "table" or not m.notes then return nil end
    raw = m
  end
  local notes = {}
  if raw.base and raw.base ~= id then
    local base = M.get(raw.base)
    if base then for art, list in pairs(base.notes) do notes[art] = list end end
  end
  for art, list in pairs(raw.notes) do notes[art] = list end
  local ov = M.overrides[id]
  if ov then
    for art, list in pairs(ov) do notes[art] = (#list > 0) and list or nil end
  end
  local m = { id = raw.id or id, name = raw.name or id, verified = raw.verified, base = raw.base, notes = notes }
  cache[id] = m
  return m
end

function M.forget(id)
  if id then cache[id] = nil else cache = {} end
end

-- All map ids: built-in then custom.
function M.ids()
  local out = {}
  for _, id in ipairs(M.BUILTIN) do out[#out + 1] = id end
  local extra = {}
  for id in pairs(M.custom) do extra[#extra + 1] = id end
  table.sort(extra)
  for _, id in ipairs(extra) do out[#out + 1] = id end
  return out
end

-- note number -> articulation, for reading a groove written with this map.
function M.source_lookup(map)
  local by_note = {}
  for _, a in ipairs(M.ARTICULATIONS) do
    local list = map.notes[a[1]]
    if list then
      for _, n in ipairs(list) do
        if by_note[n] == nil then by_note[n] = a[1] end
      end
    end
  end
  return by_note
end

-- Note to write for an articulation in this map, following the fallback chain; nil if none.
function M.target_note(map, art)
  local seen = {}
  while art and not seen[art] do
    seen[art] = true
    local list = map.notes[art]
    if list and list[1] then return list[1] end
    art = M.FALLBACK[art]
  end
  return nil
end

-- Suggest the map a library folder was written with, from a histogram {note -> count}.
-- The map whose notes cover the most hits wins (built-in maps only). General MIDI is the common exchange format and
-- the SD2 map recognises nearly every GM note too, so GM is kept unless another map covers clearly more hits
-- (GM packs often use a few extra notes, e.g. 34 or 61, that SD2's aliases happen to cover).
function M.guess(hist)
  local total = 0
  for _, c in pairs(hist) do total = total + c end
  local cover = {}
  local best, best_n = "gm", -1
  for _, id in ipairs(M.BUILTIN) do
    local map = M.get(id)
    if map then
      local lookup = M.source_lookup(map)
      local n = 0
      for note, c in pairs(hist) do if lookup[note] then n = n + c end end
      cover[id] = n
      if n > best_n then best, best_n = id, n end
    end
  end
  if best ~= "gm" and cover.gm and best_n - cover.gm <= 0.03 * total then return "gm" end
  return best
end

return M
