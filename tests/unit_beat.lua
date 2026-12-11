-- The step grid's beat (beat.lua) and the results filter (filter.lua).
local H = dofile("tests/helper.lua")
local B = require("beat")
local P = require("pattern")
local Q = require("quantize")
local Filter = require("filter")

local function steps(b, lane) return table.concat(b.p.lanes[lane], ",") end

-- cells and drawing
do
  local b = B.new(1, 4, 4, "1/16", 120)
  H.check(B.cells(b) == 16, "16 cells in a bar of 16ths")
  B.set(b, "kick", 0, true); B.set(b, "kick", 8, true); B.set(b, "snare", 4, true)
  H.check(B.has(b, "kick", 8) and not B.has(b, "kick", 4), "has")
  H.check(steps(b, "kick") == "0,48", "kick steps " .. steps(b, "kick"))
  B.set(b, "kick", 8, false)
  H.check(steps(b, "kick") == "0", "erase")
  local bar, beat, sub = B.where(b, 6)
  H.check(bar == 1 and beat == 2 and sub == 3, "cell 6 is bar 1, beat 2.3")
  H.check(B.len_qn(b) == 4, "length in QN")
end

-- every time signature on the list fits every resolution; odd ones are refused
do
  for _, s in ipairs(B.SIGS) do
    H.check(B.sig_ok(s[1], s[2]), "sig ok " .. s[1] .. "/" .. s[2])
    for _, r in ipairs(B.RES) do
      local b = B.new(1, s[1], s[2], r[1])
      H.check(B.length(b) % B.cell(b) == 0, string.format("%d/%d at %s: whole cells", s[1], s[2], r[1]))
    end
  end
  H.check(not B.sig_ok(7, 16), "7/16 refused (a bar of 42 steps)")
  H.check(B.sig_ok(6, 16), "6/16 fits")
  H.check(B.beat_steps(4, 4) == 24 and B.beat_steps(6, 8) == 36 and B.beat_steps(7, 8) == 12, "beat lengths")
end

-- length: longer repeats, shorter cuts
do
  local b = B.new(1, 4, 4, "1/16")
  B.set(b, "kick", 0, true); B.set(b, "snare", 4, true)
  B.set_bars(b, 2)
  H.check(steps(b, "kick") == "0,96" and steps(b, "snare") == "24,120", "2 bars repeat bar 1")
  B.set(b, "kick", 20, true) -- bar 2 only
  B.set_bars(b, 1)
  H.check(steps(b, "kick") == "0", "back to 1 bar cuts bar 2 " .. steps(b, "kick"))
end

-- resolution: hits move to the nearest cell
do
  local b = B.new(1, 4, 4, "1/32")
  B.set(b, "hat", 1, true)  -- step 3 (a 32nd)
  B.set(b, "hat", 31, true) -- step 93: rounds up to the bar's end, wraps to 0
  B.set_res(b, "1/16")
  H.check(b.res == "1/16" and steps(b, "hat") == "0,6", "32nds to 16ths " .. steps(b, "hat"))
  B.set_res(b, "1/16T")
  H.check(steps(b, "hat") == "0,8", "16ths to triplets " .. steps(b, "hat"))
end

-- time signature: each bar keeps what fits
do
  local b = B.new(2, 4, 4, "1/16")
  B.set(b, "snare", 4, true); B.set(b, "snare", 12, true)   -- beats 2 and 4 of bar 1
  B.set(b, "snare", 20, true); B.set(b, "snare", 28, true)  -- and of bar 2
  B.set_sig(b, 3, 4)
  H.check(steps(b, "snare") == "24,96", "4/4 to 3/4: beat 4 dropped, bar 2 follows " .. steps(b, "snare"))
end

-- a tapped beat replaces the lanes tapped, the others are fitted around it
do
  local b = B.new(1, 4, 4, "1/16")
  for c = 0, 15, 2 do B.set(b, "hat", c, true) end -- 8th hats
  B.set(b, "kick", 4, true)
  local base = B.snapshot(b)
  local tp = P.new(2, 4, 4)
  P.add(tp, "kick", 0); P.add(tp, "snare", 24); P.add(tp, "kick", 96)
  B.apply_take(b, base, tp, "1/16", { kick = true, snare = true })
  H.check(b.p.bars == 2 and steps(b, "kick") == "0,96" and steps(b, "snare") == "24", "tapped lanes replaced")
  H.check(#b.p.lanes.hat == 16, "hats kept and repeated over 2 bars: " .. #b.p.lanes.hat)
end

-- taps along with the loop
do
  local b = B.new(1, 4, 4, "1/16")
  H.check(B.add_at(b, "snare", 0.98) == 24, "a slightly early tap on beat 2")
  H.check(B.add_at(b, "kick", 3.95) == 0, "late in the bar wraps to beat 1")
  H.check(B.add_at(b, "kick", -0.02) == 0, "just before the loop start")
end

-- undo
do
  local b = B.new(1, 4, 4, "1/16")
  B.push_undo(b); B.set(b, "kick", 0, true)
  B.push_undo(b); B.set_bars(b, 2)
  H.check(B.undo(b) and b.p.bars == 1 and steps(b, "kick") == "0", "undo the length")
  H.check(B.undo(b) and P.count(b.p) == 0, "undo the hit")
  H.check(not B.undo(b), "nothing more to undo")
end

-- saving
do
  local b = B.new(2, 6, 8, "1/16T", 92.5)
  B.set(b, "kick", 0, true); B.set(b, "snare", 9, true)
  local c = B.decode(B.encode(b))
  H.check(c and c.p.bars == 2 and c.p.num == 6 and c.p.den == 8 and c.res == "1/16T" and c.bpm == 92.5, "round trip")
  H.check(c and steps(c, "snare") == steps(b, "snare"), "round trip hits")
  H.check(B.decode({ bars = 1, num = 7, den = 16, res = "1/16", bpm = 120 }) == nil, "bad time signature refused")
  H.check(B.decode({ bars = 1, num = 4, den = 4, res = "1/5", bpm = 120 }) == nil, "bad resolution refused")
  local d = B.decode({ bars = 1, num = 4, den = 4, res = "1/16", bpm = 120, kick = { 0, 7, 500, -6, 6 } })
  H.check(d and steps(d, "kick") == "0,6", "off-grid and out-of-range hits dropped")
  H.check(B.decode("nonsense") == nil and B.decode(nil) == nil, "not a table")
end

-- results filter
do
  local function res(name, folder, score, bpm, label)
    return { score = score, label = label or "", rec = { path = folder .. "/Rock/" .. name .. ".mid",
      folder = folder, bpm = bpm } }
  end
  local a = res("Verse 01", "/Libs/Toontrack", 0.91, 120)
  local b = res("Chorus 02", "/Libs/GGD", 0.62, 140, "half-time")
  local c = res("Fill 03", "/Libs/GGD", 0.75, nil)
  local function pass(text, r) return Filter.compile(text)(r) end
  H.check(Filter.compile("") == nil and Filter.compile("   ") == nil, "empty filter")
  H.check(pass("verse", a) and not pass("verse", b), "name")
  H.check(pass("ggd", b) and pass("rock", a), "folder and sub-folder")
  H.check(not pass("libs", a), "the path above the library folder doesn't count")
  H.check(pass(">80", a) and not pass(">80", b), "score >")
  H.check(pass("<=75", c) and not pass("<70", c), "score <=, <")
  H.check(pass("115-125", a) and not pass("115-125", b) and not pass("100-200", c), "tempo range (none: no)")
  H.check(pass("150-130", b), "range either way round")
  H.check(pass("half", b) and not pass("half", a), "label")
  H.check(pass("ggd >70", c) and not pass("ggd >80", c), "all terms must match")
end

-- quantize grid names are the beat's resolutions
for _, r in ipairs(B.RES) do H.check(Q.GRID_STEPS[r[1]] ~= nil, "resolution " .. r[1]) end

H.done()
