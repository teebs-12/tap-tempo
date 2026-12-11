-- TapGroove: preview through the drum plugin, via the "TapGroove Player" JSFX (gmem "TapGroove").
-- The JSFX sits first in the drum track's FX chain; see Effects/TapGroove/TapGroove Player.jsfx for the layout.

local M = {}

local JS_QUERY = "TapGroove Player"
local JS_ADD = { "JS:TapGroove/TapGroove Player.jsfx", "JS:TapGroove/TapGroove Player", "JS:TapGroove Player" }

M.track = nil      -- track the preview plays on
M.playing = false
M.notes = {}       -- what is looping: { {qn, pitch, vel, ...} }
M.len = 0
M.key = nil        -- what is playing (the UI compares it to highlight the row)

local seq = 0
local aud = 0
local heartbeat, heartbeat_t = nil, 0

function M.init()
  reaper.gmem_attach("TapGroove")
  seq = math.floor(reaper.gmem_read(0)) + 1
  aud = math.floor(reaper.gmem_read(6))
  reaper.gmem_write(1, 0)
end

-- Index of the JSFX on a track, or -1.
function M.find(track)
  if not track then return -1 end
  return reaper.TrackFX_AddByName(track, JS_QUERY, false, 0)
end

-- Put the JSFX first in the track's chain (one undo step). Returns index or -1.
function M.attach(track)
  local fx = M.find(track)
  if fx >= 0 then return fx end
  reaper.Undo_BeginBlock()
  for _, name in ipairs(JS_ADD) do
    fx = reaper.TrackFX_AddByName(track, name, false, -1000)
    if fx >= 0 then break end
  end
  reaper.Undo_EndBlock("TapGroove: add preview player", -1)
  return fx
end

-- Use `track` for preview (enables its player, disables the previous track's).
function M.set_track(track)
  if M.track and M.track ~= track and reaper.ValidatePtr(M.track, "MediaTrack*") then
    local old = M.find(M.track)
    if old >= 0 then reaper.TrackFX_SetParam(M.track, old, 0, 0) end
  end
  M.track = track
  local fx = M.find(track)
  if fx >= 0 then reaper.TrackFX_SetParam(track, fx, 0, 1) end
  return fx
end

function M.ready()
  return M.track ~= nil and reaper.ValidatePtr(M.track, "MediaTrack*") and M.find(M.track) >= 0
end

-- True when the JSFX is running (its heartbeat moves). Takes a moment to notice.
function M.alive()
  local hb = reaper.gmem_read(9)
  local now = reaper.time_precise()
  if hb ~= heartbeat then
    heartbeat, heartbeat_t = hb, now
    return true
  end
  return now - heartbeat_t < 0.5
end

--[[ Loop notes. notes: { {qn, pitch, vel} } (target map), len_qn: loop length, bpm: tempo, key: any id. ]]
function M.play(notes, len_qn, bpm, chan, sync, key)
  local n = math.min(#notes, 4000)
  reaper.gmem_write(1, 0)
  for i = 1, n do
    local b = 100 + (i - 1) * 3
    reaper.gmem_write(b, notes[i][1])
    reaper.gmem_write(b + 1, notes[i][2])
    reaper.gmem_write(b + 2, notes[i][3])
  end
  reaper.gmem_write(4, n)
  reaper.gmem_write(3, len_qn)
  reaper.gmem_write(2, bpm)
  reaper.gmem_write(10, sync and 1 or 0)
  reaper.gmem_write(11, chan or 10)
  seq = seq + 1
  reaper.gmem_write(0, seq)
  reaper.gmem_write(1, 1)
  M.playing, M.notes, M.len, M.key = true, notes, len_qn, key
end

function M.stop()
  reaper.gmem_write(1, 0)
  M.playing, M.key = false, nil
end

-- Change the tempo of what is looping (e.g. after x2 / /2).
function M.set_bpm(bpm)
  reaper.gmem_write(2, bpm)
end

function M.audition(pitch, vel, chan)
  reaper.gmem_write(11, chan or 10)
  reaper.gmem_write(7, pitch)
  reaper.gmem_write(8, vel or 100)
  aud = aud + 1
  reaper.gmem_write(6, aud)
end

-- Playhead in QN, or nil when not playing.
function M.playhead()
  if not M.playing then return nil end
  local p = reaper.gmem_read(5)
  if p < 0 then return nil end
  return p
end

function M.shutdown()
  M.stop()
  if M.track and reaper.ValidatePtr(M.track, "MediaTrack*") then
    local fx = M.find(M.track)
    if fx >= 0 then reaper.TrackFX_SetParam(M.track, fx, 0, 0) end
  end
end

return M
