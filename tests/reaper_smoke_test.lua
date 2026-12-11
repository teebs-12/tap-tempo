-- TapGroove: smoke test inside REAPER (no window): library scan, search, preview player JSFX, insert + remap.
-- Runs only in a new, unsaved, empty project. Settings stay in memory (nothing is written to REAPER's ExtState);
-- files go to $TAPGROOVE_SMOKE_DIR (required). Writes <dir>/result.txt, ending with "ALL OK" or failures, then
-- "done".

local dir = os.getenv("TAPGROOVE_SMOKE_DIR")
if not dir or dir == "" then return end
local out = {}
local fails = 0
local SMOKE -- shared with the deferred part
local function log(s) out[#out + 1] = s end
local function check(c, msg)
  if not c then fails = fails + 1 log("FAIL: " .. msg) else log("ok: " .. msg) end
end
local function finish()
  log(fails == 0 and "ALL OK" or (fails .. " failure(s)"))
  log("done")
  local f = io.open(dir .. "/result.txt", "w")
  f:write(table.concat(out, "\n"), "\n")
  f:close()
end

local _, proj_name = reaper.EnumProjects(-1)
if (proj_name or "") ~= "" or reaper.CountTracks(0) > 0 then
  log("ABORT: run this only in a new, empty, unsaved project")
  fails = 1
  finish()
  return
end

local script_dir = debug.getinfo(1, "S").source:match("^@?(.*[/\\])")
local root = script_dir:gsub("tests[/\\]$", "")
package.path = root .. "lib/?.lua;" .. root .. "maps/?.lua;" .. package.path

-- settings in memory only
local C = require("config")
local mem = {}
C.get = function(k)
  local v = mem[k]
  if v == nil then return C.defaults[k] end
  return v
end
C.set = function(k, v) mem[k] = v end
local Pf = require("platform")
Pf.data_dir = function() return dir end

local smf = require("smf")
local P = require("pattern")
local D = require("drummaps")
local Lib = require("library")
local Match = require("match")
local Ins = require("insert")
local Pv = require("preview")
local remap = require("remap")

local ok, err = pcall(function()
  -- 1. a small GM groove library
  local libdir = dir .. "/lib/Rock"
  reaper.RecursiveCreateDirectory(libdir, 0)
  local function groove(name, kicks, snares, bpm)
    local notes = {}
    for b = 0, 1 do
      for _, k in ipairs(kicks) do notes[#notes + 1] = { (b * 16 + k) * 120, 36, 100, 9, 60 } end
      for _, s in ipairs(snares) do notes[#notes + 1] = { (b * 16 + s) * 120, 38, 110, 9, 60 } end
      for h = 0, 14, 2 do notes[#notes + 1] = { (b * 16 + h) * 120, 42, 80, 9, 60 } end
    end
    Pf.write_file(libdir .. "/" .. name .. ".mid",
      smf.write({ ppq = 480, bpm = bpm, num = 4, den = 4, notes = notes, length = 2 * 16 * 120 }))
  end
  groove("Verse 01", { 0, 8, 10 }, { 4, 12 }, 120)
  groove("Verse 02", { 0, 6, 8 }, { 4, 12 }, 120)
  groove("Chorus 01 Fill", { 0, 8, 10 }, { 4, 12 }, 120)

  Lib.load()
  local okf, e = Lib.add_folder(dir .. "/lib", "gm")
  check(okf, "add folder " .. tostring(e))
  Lib.start_scan()
  for _ = 1, 100 do
    Lib.tick(0.5)
    if Lib.scan.done then break end
  end
  check(Lib.scan.done and #Lib.records == 3, "scan: " .. tostring(Lib.scan.status))
  check(Pf.file_exists(dir .. "/index.txt"), "index cache written")
  -- rescan reads nothing new
  Lib.start_scan()
  for _ = 1, 100 do
    Lib.tick(0.5)
    if Lib.scan.done then break end
  end
  check(Lib.scan.read == 0, "rescan reads 0 files: " .. Lib.scan.status)

  -- 2. search
  local q = P.new(2, 4, 4)
  for b = 0, 1 do
    for _, k in ipairs({ 0, 8, 10 }) do P.add(q, "kick", (b * 16 + k) * 6) end
    for _, s in ipairs({ 4, 12 }) do P.add(q, "snare", (b * 16 + s) * 6) end
  end
  local res = Match.search(q, Lib.records, { bpm = 120 })
  check(#res == 2 and res[1].rec.name == "Verse 01", "search: best is Verse 01, fill skipped")

  -- 3. drum track with a custom map, preview player
  reaper.InsertTrackAtIndex(0, false)
  local tr = reaper.GetTrack(0, 0)
  D.custom.smoke = { id = "smoke", name = "Smoke kit", notes = { kick = { 24 }, snare = { 26 }, hh_closed = { 30 } } }
  remap.set_track_map(tr, "smoke")
  check(remap.for_track(tr) == "smoke", "per-track map stored")
  local fx = Pv.attach(tr)
  check(fx == 0, "preview JSFX added first in chain (index " .. tostring(fx) .. ")")
  if fx >= 0 then
    local _, name = reaper.TrackFX_GetFXName(tr, fx)
    check(name:find("TapGroove Player", 1, true) ~= nil, "JSFX name: " .. name)
  end
  Pv.init()
  check(Pv.set_track(tr) == 0, "preview track set")
  check(reaper.TrackFX_GetParam(tr, 0, 0) == 1, "player enabled")

  -- 4. insert, remapped
  local notes, len, src = Lib.window_notes(res[1].rec, 0, 2)
  check(len == 8 and src == "gm", "window notes len " .. tostring(len))
  local mapped, unknown = Ins.remap(notes, src, "smoke")
  check(unknown == 0, "all notes known")
  local item = Ins.insert(tr, 0.3, mapped, len, "Verse 01", 9, 2)
  SMOKE = { tr = tr, item = item, mapped = mapped, len = len }
  local take = reaper.GetActiveTake(item)
  local _, n = reaper.MIDI_CountEvts(take)
  check(n == 2 * #notes, "inserted notes " .. n .. " (want " .. 2 * #notes .. ")")
  local pitches = {}
  for i = 0, n - 1 do
    local _, _, _, _, _, chan, pitch = reaper.MIDI_GetNote(take, i)
    pitches[pitch] = true
    if chan ~= 9 then check(false, "channel " .. chan) break end
  end
  check(pitches[24] and pitches[26] and pitches[30] and not pitches[36], "pitches remapped to the smoke kit")
  check(reaper.GetMediaItemInfo_Value(item, "D_POSITION") == 0, "snapped to bar 1")
  local _, tname = reaper.GetSetMediaItemTakeInfo_String(take, "P_NAME", "", false)
  check(tname == "Verse 01", "take named")

  check(math.floor(reaper.GetMediaTrackInfo_Value(tr, "I_PERFFLAGS")) & 2 == 2,
    "preview track plays live (no anticipative FX)")

  -- 5. start the preview; the heartbeat check runs after a second (deferred)
  Pv.play(mapped, len, 120, 10, false, "x")
  -- the loop's notes change without a restart: written to the other buffer, then [12] switches to it
  local buf = reaper.gmem_read(12)
  local beat = P.new(1, 4, 4)
  P.add(beat, "kick", 0); P.add(beat, "snare", 24); P.add(beat, "hat", 12)
  local some = Ins.pattern_notes(beat, "smoke", { hat = true })
  check(#some == 2, "drawn beat's notes, a muted lane left out: " .. #some)
  Pv.update(some, 4)
  local nb = reaper.gmem_read(12)
  check(nb ~= buf and reaper.gmem_read(nb) == 2 and reaper.gmem_read(nb + 1) == 4, "loop updated in the other buffer")
  Pv.update(mapped, len)
  check(reaper.gmem_read(12) == buf and reaper.gmem_read(buf) == #mapped, "and back")
  return true
end)
if not ok then
  check(false, "error: " .. tostring(err))
  finish()
  return
end

local t0 = reaper.time_precise()
local hb0 = reaper.gmem_read(9)
local _, mode = reaper.GetAudioDeviceInfo("MODE")
local _, sr = reaper.GetAudioDeviceInfo("SRATE")
log("audio device: " .. tostring(mode) .. " @ " .. tostring(sr))
local phase = "stopped"
local function wait()
  if reaper.time_precise() - t0 < 1.5 then reaper.defer(wait) return end
  local hb = reaper.gmem_read(9)
  if hb ~= hb0 then
    check(true, "JSFX running while " .. phase .. " (heartbeat " .. hb0 .. " -> " .. hb .. ")")
    local head = reaper.gmem_read(5)
    check(head >= 0 and head < 8, "JSFX playhead in the loop: " .. head)
  else
    log("note: JSFX heartbeat did not move while " .. phase)
  end
  if phase == "stopped" then
    -- same check with the transport playing
    phase = "playing"
    reaper.OnPlayButton()
    t0, hb0 = reaper.time_precise(), reaper.gmem_read(9)
    reaper.defer(wait)
    return
  end
  reaper.OnStopButton()
  -- Offline render (needs no audio device): the player is the only MIDI source, ReaSynth after it makes it
  -- audible. A non-silent file means the JSFX compiled, ran and sent notes.
  local R = { [41824] = "File: Render project, using the most recent render settings",
    [42230] = "File: Render project, using the most recent render settings, auto-close render dialog" }
  local cmd = 42230
  if reaper.kbd_getTextFromCmd(cmd, reaper.SectionFromUniqueID(0)) ~= R[cmd] then
    log("note: render action not found by name, render check skipped")
    Pv.stop()
    finish()
    return
  end
  local tr = SMOKE.tr
  reaper.DeleteTrackMediaItem(tr, SMOKE.item)
  check(reaper.TrackFX_AddByName(tr, "ReaSynth", false, -1) == 1, "ReaSynth after the player")
  -- a GM kit map so the notes are in ReaSynth's audible range doesn't matter: any note sounds
  Pv.play(SMOKE.mapped, SMOKE.len, 120, 10, false, "render")
  reaper.GetSetProjectInfo(0, "PROJECT_SRATE", 48000, true)
  reaper.GetSetProjectInfo(0, "PROJECT_SRATE_USE", 1, true)
  reaper.GetSetProjectInfo_String(0, "RENDER_FILE", dir, true)
  reaper.GetSetProjectInfo_String(0, "RENDER_PATTERN", "render", true)
  reaper.GetSetProjectInfo_String(0, "RENDER_FORMAT", "evaw", true)
  reaper.GetSetProjectInfo(0, "RENDER_SETTINGS", 0, true)
  reaper.GetSetProjectInfo(0, "RENDER_BOUNDSFLAG", 0, true)
  reaper.GetSetProjectInfo(0, "RENDER_STARTPOS", 0, true)
  reaper.GetSetProjectInfo(0, "RENDER_ENDPOS", 2, true)
  local hb_before = reaper.gmem_read(9)
  reaper.Main_OnCommand(cmd, 0)
  local hb_after = reaper.gmem_read(9)
  check(hb_after > hb_before, "JSFX ran during render (heartbeat " .. hb_before .. " -> " .. hb_after .. ")")
  local wav = Pf.read_file(dir .. "/render.wav")
  check(wav ~= nil, "render.wav written")
  if wav then
    local data_at = wav:find("data", 13, true)
    local nonzero = 0
    if data_at then
      for i = data_at + 8, #wav, 97 do
        if wav:byte(i) ~= 0 then nonzero = nonzero + 1 end
      end
    end
    check(nonzero > 100, "render is not silent (" .. nonzero .. " sampled non-zero bytes)")
  end
  Pv.stop()
  finish()
end
reaper.defer(wait)
