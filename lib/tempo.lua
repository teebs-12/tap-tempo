-- TapGroove: tempo detection from tapped kick/snare onsets.
-- Pure Lua (no reaper.*), unit-tested offline.
--
-- taps: array of { t = seconds, lane = "kick" | "snare" | "hat" }, any order.
-- The first kick (or the first tap, if there is no kick) is taken as beat 1 of bar 1.
--
-- Each candidate tempo is scored by a likelihood: every tap should sit near a quarter, 8th or 16th of the
-- candidate's grid (Gaussian timing noise `sigma`), plus musical priors that tell the right tempo from twice or
-- half of it: snare on the backbeat (beats 2 and 4, or 3 for half-time), kick on beat 1, and a broad
-- preference for tempos near 110 BPM. The best candidate is then refined with a least-squares fit.

local M = {}

M.MIN_BPM = 50
M.MAX_BPM = 240

local LEVEL_W = { 0.5, 0.3, 0.2 } -- prior weight of a tap on a quarter / 8th offbeat / 16th offbeat

local function sorted(taps)
  local out = {}
  for i, tp in ipairs(taps) do out[i] = tp end
  table.sort(out, function(a, b) return a.t < b.t end)
  return out
end

-- Downbeat: the first kick, else the first tap.
function M.anchor(taps)
  local first = nil
  for _, tp in ipairs(taps) do
    if tp.lane == "kick" and (not first or tp.t < first) then first = tp.t end
  end
  if first then return first end
  for _, tp in ipairs(taps) do
    if not first or tp.t < first then first = tp.t end
  end
  return first
end

-- Log-score of one candidate tempo. Returns score.
local function score(taps, t0, bpm, sigma, beats_per_bar)
  local beat = 60 / bpm
  local s2 = 2 * sigma * sigma
  local total = 0
  for _, tp in ipairs(taps) do
    local x = (tp.t - t0) / beat               -- position in beats
    local q = math.floor(x * 4 + 0.5)           -- nearest 16th index
    local d16 = (x * 4 - q) * beat / 4          -- seconds to the nearest 16th
    local lvl                                   -- 1 = quarter, 2 = 8th offbeat, 3 = 16th offbeat
    if q % 4 == 0 then lvl = 1 elseif q % 2 == 0 then lvl = 2 else lvl = 3 end
    -- Generative model: pick a level, then one of its grid points uniformly. Points per second double with the
    -- tempo (and 16th offbeats are twice as many as quarters), so a faster tempo pays for its denser grid. This
    -- is what keeps a 70 BPM beat from being read as 140.
    local per_point = (60 / bpm) / (lvl == 3 and 2 or 1)
    local like = LEVEL_W[lvl] * per_point * math.exp(-(d16 * d16) / s2)
    total = total + math.log(0.005 + like)

    -- Backbeat / downbeat priors, only for taps that sit on a quarter.
    if lvl == 1 and math.abs(d16) < 2 * sigma then
      local b = (q // 4) % beats_per_bar        -- 0-based beat in the bar
      if tp.lane == "snare" then
        if beats_per_bar == 4 then
          if b == 1 or b == 3 then total = total + 0.7
          elseif b == 2 then total = total + 0.3
          else total = total - 0.5 end
        elseif b ~= 0 then
          total = total + 0.4
        end
      elseif tp.lane == "kick" and b == 0 then
        total = total + 0.3
      end
    elseif tp.lane == "snare" and lvl ~= 1 then
      total = total - 0.2                       -- snares off the quarter grid are less likely
    end
  end
  -- Broad tempo prior (log-normal around 110 BPM).
  local r = math.log(bpm / 110) / 0.45
  return total - 1.0 * r * r
end

-- Least-squares refinement: keep each tap's 16th index fixed, fit t = a + k * step.
local function refine(taps, t0, bpm)
  local step = 60 / bpm / 4
  local n, sk, st, skk, skt = 0, 0, 0, 0, 0
  for _, tp in ipairs(taps) do
    local k = math.floor((tp.t - t0) / step + 0.5)
    n = n + 1
    sk = sk + k
    st = st + tp.t
    skk = skk + k * k
    skt = skt + k * tp.t
  end
  local den = n * skk - sk * sk
  if n < 2 or den == 0 then return bpm, t0 end
  local slope = (n * skt - sk * st) / den
  local a = (st - slope * sk) / n
  if slope <= 0 then return bpm, t0 end
  return 60 / (slope * 4), a
end

--[[ Detect the tempo.
  opts.sigma: timing noise in seconds (0.025 for computer-keyboard taps, 0.010 for MIDI pads)
  opts.beats_per_bar: default 4
  Returns { bpm, t0, score, bars } or nil if there are fewer than 3 taps. t0 = time of beat 1 (seconds). ]]
function M.detect(taps, opts)
  opts = opts or {}
  if #taps < 3 then return nil end
  local sigma = opts.sigma or 0.025
  local bpb = opts.beats_per_bar or 4
  local list = sorted(taps)
  local t0 = M.anchor(list)

  local best, best_s = nil, -math.huge
  local bpm = M.MIN_BPM
  while bpm <= M.MAX_BPM do
    local s = score(list, t0, bpm, sigma, bpb)
    if s > best_s then best, best_s = bpm, s end
    bpm = bpm + 0.25
  end
  -- fine search around the best coarse candidate
  local lo, hi = best - 0.5, best + 0.5
  bpm = lo
  while bpm <= hi do
    local s = score(list, t0, bpm, sigma, bpb)
    if s > best_s then best, best_s = bpm, s end
    bpm = bpm + 0.02
  end
  local fit_bpm, fit_t0 = refine(list, t0, best)
  -- keep the fit only if it agrees (guards against a degenerate fit)
  if math.abs(fit_bpm - best) / best < 0.03 then best, t0 = fit_bpm, fit_t0 end

  return { bpm = best, t0 = t0, score = best_s, bars = M.bars_for(list, t0, best, bpb) }
end

-- Number of bars that quarter-note positions cover (max QN given), rounded up to 1, 2 or 4.
function M.bars_qn(max_qn, bar_qn)
  local bars = math.floor((max_qn + 0.125) / bar_qn) + 1 -- half a 16th: a late tap on the last 16th still counts
  if bars <= 1 then return 1 elseif bars <= 2 then return 2 end
  return 4
end

-- Number of bars the taps cover, rounded up to 1, 2 or 4.
function M.bars_for(taps, t0, bpm, beats_per_bar)
  local last = t0
  for _, tp in ipairs(taps) do if tp.t > last then last = tp.t end end
  return M.bars_qn((last - t0) / (60 / bpm), beats_per_bar or 4)
end

-- Convert taps to quarter-note positions relative to beat 1, for quantize.lua.
function M.to_qn(taps, t0, bpm)
  local out = {}
  for i, tp in ipairs(taps) do
    out[i] = { qn = (tp.t - t0) * bpm / 60, lane = tp.lane, vel = tp.vel }
  end
  return out
end

return M
