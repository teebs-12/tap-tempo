-- Copying grooves to another drum map (convert.lua).
local H = dofile("tests/helper.lua")
local Cv = require("convert")
local smf = require("smf")
local D = require("drummaps")

local function file(track)
  local hdr = "MThd" .. string.pack(">I4 I2 I2 I2", 6, 1, 1, 480)
  return hdr .. "MTrk" .. string.pack(">I4", #track) .. track
end

-- running status, an unmapped note in the middle, meta events kept
do
  local track = "\x00\xFF\x03\x04Beat" ..   -- track name
    "\x00\x99\x24\x64" ..                   -- tick 0: note on 36
    "\x0A\x27\x5A" ..                       -- tick 10: note on 39 (running status; not in the table)
    "\x05\x2A\x50" ..                       -- tick 15: note on 42 (running status)
    "\x14\x89\x24\x00" ..                   -- tick 35: note off 36
    "\x00\x2A\x00" ..                       -- tick 35: note off 42 (running status)
    "\x00\xFF\x2F\x00"                      -- end of track
  local tbl = { [36] = 36, [42] = 52 }
  local out, st = Cv.convert_bytes(file(track), tbl)
  H.check(out ~= nil, "converted")
  local p = smf.parse(out)
  H.check(p and #p.notes == 2, "39 left out: 2 notes")
  H.check(p.notes[1][1] == 0 and p.notes[1][2] == 36 and p.notes[1][3] == 100, "kick kept at tick 0")
  H.check(p.notes[2][1] == 15 and p.notes[2][2] == 52 and p.notes[2][3] == 80, "hat moved to 52, still at tick 15")
  H.check(p.notes[2][5] == 20, "hat's note off still at tick 35 (length 20), got " .. tostring(p.notes[2][5]))
  H.check(st.notes == 2 and st.dropped[39] == 1, "stats")
  H.check(out:find("Beat", 1, true) ~= nil, "track name kept")
  local kept = Cv.convert_bytes(file(track), tbl, true)
  H.check(#smf.parse(kept).notes == 3, "keep_unknown keeps 39")
end

-- the GM -> GGD table
do
  local t = Cv.note_table(D.get("gm"), D.get("ggd"))
  H.check(t[36] == 36 and t[35] == 36 and t[38] == 38, "kick and snare")
  H.check(t[42] == 52 and t[46] == 54 and t[44] == 56, "hi-hats")
  H.check(t[49] == 58 and t[51] == 68 and t[39] == nil, "crash, ride; clap unknown")
end

-- GM + Toontrack extras -> GGD: the extra notes of GM groove packs find a home, plain GM is unchanged
do
  local t = Cv.note_table(D.get("gmx"), D.get("ggd"))
  H.check(t[39] == 38 and t[54] == 58 and t[58] == 60, "39 snare, 54 crash 1, 58 crash 2")
  H.check(t[29] == 76 and t[85] == 69 and t[26] == 54 and t[62] == 52, "splash, ride bell, open and closed hat")
  H.check(t[50] == 42 and t[36] == 36 and t[56] == nil, "50 stays a tom, kick, 56 unknown")
  H.check(Cv.note_table(D.get("gm"), D.get("ggd"))[54] == nil, "plain GM still leaves 54 out")
end

H.check(Cv.convert_bytes("not midi", {}) == nil, "rejects non-MIDI")

H.done()
