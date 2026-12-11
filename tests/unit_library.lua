-- SMF round trip, index records, matching and remapping.
local H = dofile("tests/helper.lua")
local smf = require("smf")
local index = require("index")
local match = require("match")
local D = require("drummaps")
local remap = require("remap")
local P = require("pattern")

local PPQ = 480
local SIX = PPQ / 4 -- ticks per 16th

-- Build a GM groove file: kick/snare positions in 16ths per bar, 8th hats, `bars` bars.
local function groove(kicks, snares, bars, bpm)
  local notes = {}
  for b = 0, bars - 1 do
    for _, k in ipairs(kicks) do notes[#notes + 1] = { (b * 16 + k) * SIX, 36, 100, 9, 60 } end
    for _, s in ipairs(snares) do notes[#notes + 1] = { (b * 16 + s) * SIX, 38, 110, 9, 60 } end
    for h = 0, 14, 2 do notes[#notes + 1] = { (b * 16 + h) * SIX, 42, 80, 9, 60 } end
  end
  return smf.write({ ppq = PPQ, bpm = bpm, num = 4, den = 4, notes = notes, length = bars * 16 * SIX })
end

-- round trip
do
  local data = groove({ 0, 8, 10 }, { 4, 12 }, 2, 123)
  local p = assert(smf.parse(data))
  H.check(p.ppq == PPQ, "ppq")
  H.near(p.bpm, 123, 0.01, "bpm")
  H.check(p.num == 4 and p.den == 4, "time sig")
  H.check(#p.notes == 2 * (3 + 2 + 8), "note count " .. #p.notes)
  H.check(p.notes[1][1] == 0 and p.notes[1][5] == 60, "first note tick/len")
  H.check(p.length == 2 * 16 * SIX, "length " .. p.length)
  H.check(smf.parse("garbage") == nil, "rejects non-MIDI")
end

-- running status + note-on velocity 0 as note-off (hand-made format 1 file, two tracks)
do
  local trk1 = "\x00\xFF\x51\x03\x07\xA1\x20" .. "\x00\xFF\x2F\x00"            -- 120 BPM
  local trk2 = "\x00\x99\x24\x64" .. "\x60\x24\x00" .. "\x00\x26\x50" .. "\x60\x26\x00" .. "\x00\xFF\x2F\x00"
  local data = "MThd" .. string.pack(">I4 I2 I2 I2", 6, 1, 2, 96) ..
    "MTrk" .. string.pack(">I4", #trk1) .. trk1 .. "MTrk" .. string.pack(">I4", #trk2) .. trk2
  local p = assert(smf.parse(data))
  H.near(p.bpm, 120, 0.001, "fmt1 bpm")
  H.check(#p.notes == 2, "fmt1 notes " .. #p.notes)
  H.check(p.notes[2][1] == 96 and p.notes[2][2] == 38 and p.notes[2][5] == 96, "running status note")
end

-- records + encode/decode
local gm = D.get("gm")
local function rec_for(name, kicks, snares, bars, bpm)
  local data = groove(kicks, snares, bars, bpm)
  local r = index.record(assert(smf.parse(data)), gm, "/lib/" .. name .. ".mid", name .. ".mid", #data)
  return index.decode(index.encode(r))
end

do
  local r = rec_for("Verse Fill 01", { 0, 8, 10 }, { 4, 12 }, 2, 120)
  H.check(r.name == "Verse Fill 01", "name " .. r.name)
  H.check(r.tags.fill and r.tags.verse, "tags")
  H.check(#r.lanes.kick == 6 and r.lanes.kick[2] == 48, "kick lane")
  H.check(#r.lanes.hat == 16, "hat lane")
  H.check(r.len == 192, "len " .. r.len)
  H.check(index.bpm_from_name("Groove 128bpm") == 128, "bpm from name")
  H.check(index.bpm_from_name("Groove 2") == nil, "no bpm in name")
end

-- matching: an exact copy ranks first, a one-step variant second, an unrelated beat last
do
  local q = P.new(2, 4, 4)
  for b = 0, 1 do
    for _, k in ipairs({ 0, 8, 10 }) do P.add(q, "kick", (b * 16 + k) * 6) end
    for _, s in ipairs({ 4, 12 }) do P.add(q, "snare", (b * 16 + s) * 6) end
  end
  local recs = {
    rec_for("unrelated", { 0, 2, 6, 14 }, { 8 }, 2, 120),
    rec_for("variant", { 0, 8, 11 }, { 4, 12 }, 2, 120),
    rec_for("exact", { 0, 8, 10 }, { 4, 12 }, 2, 120),
    rec_for("exact but slow", { 0, 8, 10 }, { 4, 12 }, 2, 80),
    rec_for("exact fill", { 0, 8, 10 }, { 4, 12 }, 2, 120),
    rec_for("one bar loop", { 0, 8, 10 }, { 4, 12 }, 1, 120),
    rec_for("later in a long file", { 0, 8, 10 }, { 4, 12 }, 4, 120),
  }
  local res = match.search(q, recs, { bpm = 120 })
  local order = {}
  for i, r in ipairs(res) do order[r.rec.name] = i end
  H.check(order["exact fill"] == nil, "fills excluded")
  H.near(res[1].sim, 1, 1e-9, "best sim")
  H.check(order["one bar loop"] and res[order["one bar loop"]].sim > 0.999, "1-bar groove looped to 2 bars")
  H.check(order["variant"] > order["exact"], "variant after exact")
  H.check(order["exact but slow"] > order["exact"], "tempo counts")
  H.check(order["unrelated"] == #res, "unrelated last")
  H.check(res[order["variant"]].sim > 0.85, "variant similar: " .. res[order["variant"]].sim)

  local f, label = match.tempo_factor(60, 120)
  H.check(label == "half-time" and f > 0.7, "half-time label")
  H.check(match.lane_score({}, {}) == nil and match.lane_score({ 0 }, {}) == 0, "empty lanes")
end

-- remap: GM -> custom target with different notes and missing articulations
do
  D.custom.test = { id = "test", name = "Test kit", notes = { kick = { 24 }, snare = { 26 }, hh_closed = { 30 } } }
  local tgt = D.get("test")
  local notes = { { 0, 36, 100 }, { 10, 40, 90 }, { 20, 46, 80 }, { 30, 99, 70 } }
  local out, unknown = remap.notes(notes, gm, tgt)
  H.check(out[1][2] == 24, "kick -> 24")
  H.check(out[2][2] == 26, "rimshot falls back to snare -> 26")
  H.check(out[3][2] == 30, "open hat falls back to closed -> 30")
  H.check(out[4][2] == 99 and unknown == 1, "unknown note kept")
  H.check(notes[1][2] == 36, "input untouched")
  H.check(remap.detect({ "VST3: ReaEQ", "VSTi: Superior Drummer 2 (Toontrack)" }) == "sd2", "detect SD2")
  H.check(remap.detect({ "VST3i: GGD Invasion (GetGood Drums)" }) == "ggd", "detect GGD")
  H.check(remap.detect({ "VST: ReaSynth" }) == nil, "detect nothing")
  H.check(D.get("sd2").notes.kick[1] == 36, "sd2 inherits gm")
  H.check(D.get("pattern") == nil, "non-map module not loaded as a map")
  H.check(D.guess({ [36] = 10, [38] = 8 }) == "gm", "guess")
end

-- window notes: bar 1 of a 2-bar file, and a 1-bar file looped to 2 bars
do
  local p2 = assert(smf.parse(groove({ 0 }, { 4 }, 2, 120)))
  local w, len = index.window_notes(p2, 1, 1, 4, 4)
  H.check(len == 4, "window len")
  H.check(w[1][1] == 0 and w[1][2] == 36, "window starts at bar 2's kick")
  local p1 = assert(smf.parse(groove({ 0 }, { 4 }, 1, 120)))
  local w2 = index.window_notes(p1, 0, 2, 4, 4)
  local kicks = 0
  for _, n in ipairs(w2) do if n[2] == 36 then kicks = kicks + 1 end end
  H.check(kicks == 2, "looped kicks " .. kicks)
  H.near(w2[#w2][1], 7.5, 1e-9, "last hat (8ths) at qn 7.5")
end

-- overrides: typing SD2 notes in Settings changes the map
do
  D.overrides.sd2 = { kick = { 35 }, hh_tip = { 22 } }
  D.forget("sd2")
  local m = D.get("sd2")
  H.check(m.notes.kick[1] == 35 and m.notes.hh_tip[1] == 22 and m.notes.snare[1] == 38, "override merged")
  D.overrides.sd2 = nil
  D.forget()
end

-- the SD2 and GGD maps
do
  local sd2, ggd = D.get("sd2"), D.get("ggd")
  local gm_groove = { { 0, 36, 100 }, { 1, 38, 100 }, { 2, 42, 80 }, { 3, 46, 80 }, { 4, 40, 90 }, { 5, 48, 90 },
    { 6, 49, 90 }, { 7, 51, 90 }, { 8, 37, 90 } }
  local to_ggd = remap.notes(gm_groove, gm, ggd)
  local want_ggd = { 36, 38, 52, 54, 38, 42, 58, 68, 37 } -- rimshot falls back to snare; GM 48 tom1 -> 42
  for i, w in ipairs(want_ggd) do H.check(to_ggd[i][2] == w, "GM->GGD note " .. i .. " = " .. to_ggd[i][2]) end
  local to_sd2 = remap.notes(gm_groove, gm, sd2)
  for i, n in ipairs(gm_groove) do H.check(to_sd2[i][2] == n[2], "GM->SD2 keeps GM note " .. n[2]) end
  -- Toontrack articulation notes reach the right lanes
  local lk = D.source_lookup(sd2)
  H.check(D.LANE[lk[22]] == "hat" and D.LANE[lk[61]] == "hat" and D.LANE[lk[26]] == "hat", "SD2 hat notes")
  H.check(D.LANE[lk[34]] == "kick" and D.LANE[lk[71]] == "snare" and D.LANE[lk[33]] == "snare", "SD2 kick/snare")
  H.check(lk[44] == "hh_pedal" and D.LANE[lk[44]] == nil, "pedal hat is not a timekeeping hit")
  -- SD2 closed tip 61 -> GGD closed tip 51; GGD tom 42 is not a hat
  local back = remap.notes({ { 0, 61, 90 }, { 1, 42, 90 } }, sd2, ggd)
  H.check(back[1][2] == 51 and back[2][2] == 52, "SD2->GGD hats")
  H.check(D.source_lookup(ggd)[42] == "tom1", "GGD 42 = tom 1")
  -- guessing a folder's map from its notes
  H.check(D.guess({ [36] = 10, [38] = 8, [22] = 20, [61] = 5 }) == "sd2", "guess SD2")
  H.check(D.guess({ [36] = 10, [38] = 8, [52] = 20, [56] = 4, [58] = 2 }) == "ggd", "guess GGD")
  H.check(D.guess({ [36] = 10, [38] = 8, [42] = 20, [46] = 3 }) == "gm", "guess GM")
  H.check(D.LANE[D.source_lookup(gm)[34]] == "kick", "GM: 34 = second kick pedal")
  H.check(D.source_lookup(gm)[61] == "hh_closed" and D.source_lookup(gm)[60] == "hh_open", "GM: 60/61 hats")
  H.check(D.target_note(gm, "hh_closed") == 42 and D.target_note(gm, "hh_open") == 46, "GM target stays standard")
  -- a GM pack with a few non-GM extras (as in the Slam Tracks GM folders) stays GM
  H.check(D.guess({ [36] = 1996, [38] = 703, [49] = 313, [46] = 230, [42] = 110, [34] = 40, [61] = 11 }) == "gm",
    "GM pack with extras stays GM")
  H.check(remap.detect({ "VST3i: GGD Modern and Massive 2 (GGD)" }) == "ggd", "detect M&M2")
end

H.done()
