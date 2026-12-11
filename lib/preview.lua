-- TapGroove: preview through the drum plugin, via the "TapGroove Player" JSFX (gmem "TapGroove").
-- The JSFX sits first in the drum track's FX chain; see Effects/TapGroove/TapGroove Player.jsfx for the layout.

local M = {}

local JS_QUERY = "TapGroove Player"

-- The JSFX lives in the Effects folder that mirrors the script's Scripts folder: Effects/TapGroove/ for a copied
-- install (Scripts/TapGroove/), Effects/teebs-12/TapGroove/ for a ReaPack install (Scripts/teebs-12/TapGroove/).
local function own_effects_dir()
  local src = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("\\", "/")
  local scripts = (reaper.GetResourcePath():gsub("\\", "/")) .. "/Scripts/"
  if src:sub(1, #scripts):lower() ~= scripts:lower() then return nil end
  return src:sub(#scripts + 1):match("^(.*)/lib/[^/]+$")
end

local JS_ADD = { "JS:TapGroove/TapGroove Player.jsfx", "JS:TapGroove/TapGroove Player", "JS:TapGroove Player" }
do
  local dir = own_effects_dir()
  if dir and dir ~= "TapGroove" then table.insert(JS_ADD, 1, "JS:" .. dir .. "/TapGroove Player.jsfx") end
end
M._js_add = JS_ADD -- for tests

M.track = nil      -- track the preview plays on
M.playing = false
M.notes = {}       -- what is looping: { {qn, pitch, vel, ...} }
M.len = 0          -- its length (QN)
M.bpm = 120        -- its tempo
M.key = nil        -- what is playing (the UI compares it to highlight what is playing)

-- Two note buffers: new notes go into the one not playing, then one write switches over, so a running loop can
-- change without a gap or a restart.
local BUF = { 100, 12300 }
local MAX_NOTES = 4000
local active = 1

local seq = 0
local aud = 0
local heartbeat, heartbeat_t = nil, 0

function M.init()
  reaper.gmem_attach("TapGroove")
  seq = math.floor(reaper.gmem_read(0)) + 1
  aud = math.floor(reaper.gmem_read(6))
  active = reaper.gmem_read(12) == BUF[2] and 2 or 1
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

-- Anticipative FX processing renders a track up to ~200 ms ahead, and a tap would only sound after that. The preview
-- track gets the "Prevent anticipative FX" performance flag (I_PERFFLAGS & 2) while TapGroove uses it, so taps play
-- straight away; the track's own setting comes back when TapGroove moves on or closes.
local saved_perf = {} -- track -> its I_PERFFLAGS before TapGroove changed them

local function realtime(track, on)
  if on then
    if saved_perf[track] ~= nil then return end
    local f = math.floor(reaper.GetMediaTrackInfo_Value(track, "I_PERFFLAGS"))
    saved_perf[track] = f
    if f & 2 == 0 then reaper.SetMediaTrackInfo_Value(track, "I_PERFFLAGS", f | 2) end
  else
    local f = saved_perf[track]
    if f == nil then return end
    saved_perf[track] = nil
    if reaper.ValidatePtr(track, "MediaTrack*") then reaper.SetMediaTrackInfo_Value(track, "I_PERFFLAGS", f) end
  end
end

-- Use `track` for preview (enables its player, disables the previous track's).
function M.set_track(track)
  if M.track and M.track ~= track then
    if reaper.ValidatePtr(M.track, "MediaTrack*") then
      local old = M.find(M.track)
      if old >= 0 then reaper.TrackFX_SetParam(M.track, old, 0, 0) end
    end
    realtime(M.track, false)
  end
  M.track = track
  local fx = M.find(track)
  if fx >= 0 then
    reaper.TrackFX_SetParam(track, fx, 0, 1)
    realtime(track, true)
  end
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

local function write_notes(notes, len_qn)
  local n = math.min(#notes, MAX_NOTES)
  local nb = 3 - active
  local base = BUF[nb]
  for i = 1, n do
    local b = base + 2 + (i - 1) * 3
    reaper.gmem_write(b, notes[i][1])
    reaper.gmem_write(b + 1, notes[i][2])
    reaper.gmem_write(b + 2, notes[i][3])
  end
  reaper.gmem_write(base, n)
  reaper.gmem_write(base + 1, len_qn)
  reaper.gmem_write(12, base) -- the switch
  active = nb
end

--[[ Loop notes from the start. notes: { {qn, pitch, vel} } (target map), len_qn: loop length, bpm: tempo,
  key: any id. ]]
function M.play(notes, len_qn, bpm, chan, sync, key)
  reaper.gmem_write(1, 0)
  write_notes(notes, len_qn)
  reaper.gmem_write(2, bpm)
  reaper.gmem_write(10, sync and 1 or 0)
  reaper.gmem_write(11, chan or 10)
  seq = seq + 1
  reaper.gmem_write(0, seq)
  reaper.gmem_write(1, 1)
  M.playing, M.notes, M.len, M.bpm, M.key = true, notes, len_qn, bpm, key
end

-- Change the notes of what is looping, keeping its place in the loop.
function M.update(notes, len_qn)
  if not M.playing then return end
  write_notes(notes, len_qn)
  M.notes, M.len = notes, len_qn
end

function M.stop()
  reaper.gmem_write(1, 0)
  M.playing, M.key = false, nil
end

-- Change the tempo of what is looping (e.g. after x2 / /2).
function M.set_bpm(bpm)
  reaper.gmem_write(2, bpm)
  M.bpm = bpm
end

-- Play one note now. Notes go into a ring of AUD_RING slots, so several in one audio block all sound.
local AUD_RING, AUD_BASE = 16, 20
function M.audition(pitch, vel, chan)
  reaper.gmem_write(11, chan or 10)
  aud = aud + 1
  local b = AUD_BASE + (aud % AUD_RING) * 2
  reaper.gmem_write(b, pitch)
  reaper.gmem_write(b + 1, vel or 100)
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
  for track in pairs(saved_perf) do realtime(track, false) end
end

return M
