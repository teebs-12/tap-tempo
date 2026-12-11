-- TapGroove: put a groove on a track as a new MIDI item (remapped to the track's drum plugin).

local D = require("drummaps")
local remap = require("remap")

local M = {}

-- "View: Move edit cursor to mouse cursor". Not in the API docs, so its name is checked before it is used.
local MOVE_CURSOR_TO_MOUSE = 40513
local MOVE_CURSOR_NAME = "View: Move edit cursor to mouse cursor"

local function undo_block(desc, fn)
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  local ok, err = pcall(fn)
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock(desc, -1)
  if not ok then error(err, 0) end
end
M.undo_block = undo_block

-- Start of the bar nearest to project time t (QN).
function M.bar_qn_near(t)
  local qn = reaper.TimeMap2_timeToQN(0, t)
  local _, start_qn, end_qn = reaper.TimeMap_QNToMeasures(0, qn)
  if qn - start_qn > (end_qn - start_qn) / 2 then return end_qn end
  return start_qn
end

-- Where a drag from the window was dropped: track and time under the mouse, if it is over the arrange view.
-- Returns track, time; or nil + message.
function M.drop_target()
  local x, y = reaper.GetMousePosition()
  local track = reaper.GetTrackFromPoint(x, y)
  local _, info = reaper.GetThingFromPoint(x, y)
  if not track or not info or not info:find("^arrange") then
    return nil, "Drop the groove on a track in the arrange view."
  end
  local name = reaper.kbd_getTextFromCmd(MOVE_CURSOR_TO_MOUSE, reaper.SectionFromUniqueID(0))
  if name ~= MOVE_CURSOR_NAME then
    -- not the expected action: insert at the edit cursor instead of guessing
    return track, reaper.GetCursorPosition()
  end
  local old = reaper.GetCursorPosition()
  reaper.Main_OnCommand(MOVE_CURSOR_TO_MOUSE, 0)
  local t = reaper.GetCursorPosition()
  reaper.SetEditCurPos(old, false, false)
  return track, t
end

--[[ Insert notes as a MIDI item.
  notes: { {qn, pitch, vel, chan, len_qn} } relative to the groove start (pitches already in the target map).
  len_qn: groove length; t: project time (snapped to the nearest bar); repeats: how many times to lay it down.
  Returns the item. ]]
function M.insert(track, t, notes, len_qn, name, chan, repeats)
  repeats = math.max(1, repeats or 1)
  local item
  undo_block("TapGroove: insert groove", function()
    local start_qn = M.bar_qn_near(t)
    item = reaper.CreateNewMIDIItemInProj(track, start_qn, start_qn + len_qn * repeats, true)
    local take = reaper.GetActiveTake(item)
    for r = 0, repeats - 1 do
      for _, n in ipairs(notes) do
        local q = start_qn + r * len_qn + n[1]
        local s = reaper.MIDI_GetPPQPosFromProjQN(take, q)
        local e = reaper.MIDI_GetPPQPosFromProjQN(take, q + math.max(n[5] or 0.1, 1 / 64))
        reaper.MIDI_InsertNote(take, false, false, s, e, chan, n[2], n[3], true)
      end
    end
    reaper.MIDI_Sort(take)
    reaper.GetSetMediaItemTakeInfo_String(take, "P_NAME", name or "TapGroove", true)
  end)
  return item
end

-- Remap notes from the groove's map to the track's map (ids). Returns notes, unknown count.
function M.remap(notes, src_id, dst_id)
  local src, dst = D.get(src_id or "gm"), D.get(dst_id or "gm")
  if not src or not dst then return notes, 0 end
  return remap.notes(notes, src, dst)
end

-- Notes for a drawn beat (pattern.lua) in a map: kick, snare (center), closed hi-hat. silent: { lane = true } for
-- lanes to leave out.
function M.pattern_notes(p, map_id, silent)
  local map = D.get(map_id or "gm") or D.get("gm")
  local pitch = {
    kick = D.target_note(map, "kick"), snare = D.target_note(map, "snare"), hat = D.target_note(map, "hh_closed"),
  }
  local out = {}
  for lane, list in pairs(p.lanes) do
    if pitch[lane] and not (silent and silent[lane]) then
      for _, s in ipairs(list) do out[#out + 1] = { s / 24, pitch[lane], lane == "hat" and 80 or 100, 9, 0.125 } end
    end
  end
  table.sort(out, function(a, b) return a[1] < b[1] end)
  return out
end

-- The first selected MIDI item as a list of taps-like onsets for "find similar": returns qtaps ({qn, lane}),
-- bpm, num, den, bars; or nil + message. `map_id`: the map the item's notes are in.
function M.item_query(map_id)
  local item = reaper.GetSelectedMediaItem(0, 0)
  if not item then return nil, "Select a MIDI item first." end
  local take = reaper.GetActiveTake(item)
  if not take or not reaper.TakeIsMIDI(take) then return nil, "The selected item is not MIDI." end
  local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  local start_qn = M.bar_qn_near(pos)
  local end_qn = reaper.TimeMap2_timeToQN(0, pos + len)
  local num, den, bpm = reaper.TimeMap_GetTimeSigAtTime(0, pos)
  local lookup = D.source_lookup(D.get(map_id or "gm") or D.get("gm"))
  local q = {}
  local _, n_notes = reaper.MIDI_CountEvts(take)
  for i = 0, n_notes - 1 do
    local _, _, muted, sppq, _, _, pitch = reaper.MIDI_GetNote(take, i)
    local art = lookup[pitch]
    local lane = art and D.LANE[art]
    if lane and not muted then
      q[#q + 1] = { qn = reaper.MIDI_GetProjQNFromPPQPos(take, sppq) - start_qn, lane = lane }
    end
  end
  if #q == 0 then return nil, "No kick or snare notes in the selected item (for its drum map)." end
  local bar_qn = num * 4 / den
  local bars = math.max(1, math.floor((end_qn - start_qn) / bar_qn + 0.5))
  if bars > 2 then bars = 4 end
  return q, bpm, num, den, bars
end

return M
