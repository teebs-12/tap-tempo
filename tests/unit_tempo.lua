-- Tempo detection and quantize on synthetic taps.
local H = dofile("tests/helper.lua")
local tempo = require("tempo")
local quantize = require("quantize")
local P = require("pattern")

-- Pattern as {lane, position in 16ths}, repeated `bars` times, at `bpm`, with uniform jitter +/- `jit` seconds.
local function taps_for(pat, bpm, bars, jit, seed)
  local rnd = H.rng(seed)
  local six = 60 / bpm / 4
  local out = {}
  local start = 3.7
  for b = 0, bars - 1 do
    for _, e in ipairs(pat) do
      local j = (rnd() * 2 - 1) * jit
      if b == 0 and e[2] == 0 then j = 0 end -- (the first kick is the anchor; jitter on it shifts everything)
      out[#out + 1] = { t = start + (b * 16 + e[2]) * six + j, lane = e[1] }
    end
  end
  return out
end

local ROCK = { { "kick", 0 }, { "snare", 4 }, { "kick", 8 }, { "kick", 10 }, { "snare", 12 } }
local BASIC = { { "kick", 0 }, { "snare", 4 }, { "kick", 8 }, { "snare", 12 } }
local SYNC = { { "kick", 0 }, { "kick", 3 }, { "snare", 4 }, { "kick", 7 }, { "kick", 10 }, { "snare", 12 } }
local HALF = { { "kick", 0 }, { "kick", 3 }, { "snare", 8 }, { "kick", 14 } }
local DOUBLE = {}
for i = 0, 15 do DOUBLE[#DOUBLE + 1] = { "kick", i } end
DOUBLE[#DOUBLE + 1] = { "snare", 4 }
DOUBLE[#DOUBLE + 1] = { "snare", 12 }

local cases = {
  { "rock 70", ROCK, 70, 2 }, { "rock 120", ROCK, 120, 2 }, { "rock 180", ROCK, 180, 2 },
  { "basic 95", BASIC, 95, 2 }, { "basic 140", BASIC, 140, 2 },
  { "sync 100", SYNC, 100, 2 }, { "sync 160", SYNC, 160, 2 },
  { "16th kicks 120", DOUBLE, 120, 1 },
}
for _, c in ipairs(cases) do
  for seed = 1, 5 do
    local taps = taps_for(c[2], c[3], c[4], 0.020, seed * 7919)
    local r = tempo.detect(taps, { sigma = 0.025 })
    H.check(r ~= nil, c[1] .. ": no result")
    if r then
      H.near(r.bpm, c[3], c[3] * 0.015, c[1] .. " seed " .. seed .. " bpm")
      H.check(r.bars == c[4], c[1] .. " bars " .. tostring(r.bars))
    end
  end
end

-- Half-time feel (snare on 3) at 75: must not become 150 or 37.5.
for seed = 1, 5 do
  local r = tempo.detect(taps_for(HALF, 75, 2, 0.015, seed), { sigma = 0.025 })
  H.near(r.bpm, 75, 2, "half-time 75 seed " .. seed)
end

-- Quantize the rock beat at 120 with jitter: exact steps back.
do
  local taps = taps_for(ROCK, 120, 2, 0.020, 42)
  local r = tempo.detect(taps)
  local p, grid = quantize.build(tempo.to_qn(taps, r.t0, r.bpm), { bars = r.bars })
  H.check(grid == "1/16", "rock grid " .. grid)
  local want_k = { 0, 48, 60, 96, 144, 156 }
  local want_s = { 24, 72, 120, 168 }
  H.check(#p.lanes.kick == #want_k, "rock kick count " .. #p.lanes.kick)
  for i, s in ipairs(want_k) do H.check(p.lanes.kick[i] == s, "kick " .. i .. " = " .. tostring(p.lanes.kick[i])) end
  for i, s in ipairs(want_s) do H.check(p.lanes.snare[i] == s, "snare " .. i .. " = " .. tostring(p.lanes.snare[i])) end
end

-- Double-kick 32nds: auto grid 1/32.
do
  local qt = {}
  for i = 0, 15 do qt[#qt + 1] = { qn = i * 0.125 + 0.01, lane = "kick" } end
  qt[#qt + 1] = { qn = 1, lane = "snare" }
  local p, grid = quantize.build(qt, { bars = 1 })
  H.check(grid == "1/32", "double kick grid " .. grid)
  H.check(#p.lanes.kick == 16, "double kick count " .. #p.lanes.kick)
  H.check(p.lanes.kick[2] == 3, "second 32nd at step 3")
end

-- Triplets (shuffle): auto grid 1/16T.
do
  local qt = {}
  for b = 0, 3 do
    qt[#qt + 1] = { qn = b, lane = (b % 2 == 0) and "kick" or "snare" }
    qt[#qt + 1] = { qn = b + 2 / 3 + 0.02, lane = "kick" }
  end
  local _, grid = quantize.build(qt, { bars = 1 })
  H.check(grid == "1/16T", "shuffle grid " .. grid)
end

-- pattern helpers
do
  local p = P.new(1, 4, 4)
  P.toggle(p, "kick", 24); P.toggle(p, "kick", 0); P.toggle(p, "kick", 24)
  H.check(#p.lanes.kick == 1 and p.lanes.kick[1] == 0, "toggle")
  local m = P.mask({ 0, 24, 90 }, 1, 96)
  H.check(m == (1 | (1 << 4) | (1 << 15)), "mask " .. m)
  H.check(P.popcount(m) == 3, "popcount")
  H.check(P.popcount(-1) == 64, "popcount of -1")
end

H.done()
