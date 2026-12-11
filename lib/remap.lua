-- TapGroove: move a groove's notes from the map it was written with to the drum plugin's map.
-- source note -> articulation (source map) -> note (target map). Pure Lua except detect_track.

local D = require("drummaps")

local M = {}

-- Rules for recognising the drum plugin from an FX name (lower-case substring -> map id). Editable in Settings.
M.DEFAULT_RULES = {
  { "superior drummer", "sd2" },
  { "modern and massive 2", "ggd" },
  { "getgood", "ggd" },
  { "ggd", "ggd" },
}

--[[ Remap notes. notes: { {tick or qn, pitch, vel, ...} } (pitch at index 2).
  Returns a new list (other fields copied) and the number of notes whose pitch was unknown to the source map
  (those keep their pitch). If both maps are the same, notes are copied unchanged. ]]
function M.notes(notes, src_map, dst_map)
  local out, unknown = {}, 0
  local same = src_map == dst_map or (src_map and dst_map and src_map.id == dst_map.id)
  local lookup = (not same and src_map) and D.source_lookup(src_map) or {}
  local memo = {}
  for i, n in ipairs(notes) do
    local c = {}
    for k, v in pairs(n) do c[k] = v end
    if not same and src_map and dst_map then
      local art = lookup[n[2]]
      if art then
        if memo[art] == nil then memo[art] = D.target_note(dst_map, art) or false end
        if memo[art] then c[2] = memo[art] end
      else
        unknown = unknown + 1
      end
    end
    out[i] = c
  end
  return out, unknown
end

-- Map id for a list of FX names (first rule that matches any name), or nil.
function M.detect(fx_names, rules)
  rules = rules or M.DEFAULT_RULES
  for _, name in ipairs(fx_names) do
    local low = name:lower()
    for _, r in ipairs(rules) do
      if low:find(r[1], 1, true) then return r[2] end
    end
  end
  return nil
end

-- The map of a track: the per-track override (P_EXT:TapGroove_map), else detected from its FX names.
-- Returns map id (or nil) and how it was found ("track", "fx" or nil).
function M.for_track(track, rules)
  if not track then return nil end
  local ok, v = reaper.GetSetMediaTrackInfo_String(track, "P_EXT:TapGroove_map", "", false)
  if ok and v ~= "" then return v, "track" end
  local names = {}
  for i = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, name = reaper.TrackFX_GetFXName(track, i)
    names[#names + 1] = name
  end
  local id = M.detect(names, rules)
  if id then return id, "fx" end
  return nil
end

function M.set_track_map(track, id)
  reaper.GetSetMediaTrackInfo_String(track, "P_EXT:TapGroove_map", id or "", true)
end

return M
