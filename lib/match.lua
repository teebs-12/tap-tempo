-- TapGroove: find the library grooves most like a tapped pattern.
-- Pure Lua, unit-tested offline.
--
-- Every record is cut into windows of the query's length (one starting on each bar; a groove shorter than the
-- query is looped to fill it). Each window is scored per lane with a timing-tolerant F-measure, the lanes are
-- weighted (kick and snare count most), and the result is weighted by tempo closeness.
-- The best window of each file is kept; the top results are returned.

local P = require("pattern")

local M = {}

M.WEIGHTS = { kick = 0.45, snare = 0.45, hat = 0.10 }

-- Credit for a query onset matched to a library onset `d` steps away (24 steps per quarter note).
local function credit(d)
  if d == 0 then return 1 end
  if d <= 1 then return 0.9 end
  if d <= 3 then return 0.75 end -- within a 1/32
  if d <= 6 then return 0.4 end  -- within a 1/16
  return 0
end
M.credit = credit

-- F-measure of two sorted onset lists, matching each onset at most once (closest pairs first).
function M.lane_score(q, w)
  local nq, nw = #q, #w
  if nq == 0 and nw == 0 then return nil end
  if nq == 0 or nw == 0 then return 0 end
  local pairs_ = {}
  local j0 = 1
  for i = 1, nq do
    local a = q[i]
    while j0 <= nw and w[j0] < a - 6 do j0 = j0 + 1 end
    local j = j0
    while j <= nw and w[j] <= a + 6 do
      pairs_[#pairs_ + 1] = { math.abs(w[j] - a), i, j }
      j = j + 1
    end
  end
  table.sort(pairs_, function(x, y) return x[1] < y[1] end)
  local used_q, used_w, c = {}, {}, 0
  for _, pr in ipairs(pairs_) do
    if not used_q[pr[2]] and not used_w[pr[3]] then
      used_q[pr[2]], used_w[pr[3]] = true, true
      c = c + credit(pr[1])
    end
  end
  return 2 * c / (nq + nw)
end

-- Onsets of `list` in [from, from+len), shifted to start at 0. If the groove (length `total`) is shorter than
-- the window, it is looped.
local function slice(list, from, len, total)
  local out = {}
  if total >= from + len or total <= 0 then
    for _, s in ipairs(list) do
      if s >= from and s < from + len then out[#out + 1] = s - from end
    end
    return out
  end
  -- loop the groove from `from` to fill the window
  local pos = 0
  while pos < len do
    for _, s in ipairs(list) do
      local r = s - from + pos
      if s >= from and s < total and r < len then out[#out + 1] = r end
    end
    pos = pos + (total - from)
    from = 0
  end
  table.sort(out)
  return out
end
M.slice = slice

-- Tempo closeness 0..1 and a label ("", "half-time", "double-time").
function M.tempo_factor(lib_bpm, q_bpm)
  if not lib_bpm or not q_bpm then return 0.5, "" end
  local r = math.abs(math.log(lib_bpm / q_bpm))
  local rh = math.abs(math.log(lib_bpm / (q_bpm / 2)))
  local rd = math.abs(math.log(lib_bpm / (q_bpm * 2)))
  local f, label = math.exp(-r / 0.2), ""
  if rh < r and 0.8 * math.exp(-rh / 0.2) > f then f, label = 0.8 * math.exp(-rh / 0.2), "half-time" end
  if rd < r and 0.8 * math.exp(-rd / 0.2) > f then f, label = 0.8 * math.exp(-rd / 0.2), "double-time" end
  return f, label
end

--[[ Score one record against a query pattern. Returns best { score, sim, start_bar, tempo, label } or nil.
  query: pattern (pattern.lua); q_bpm: the tapped tempo (or nil). ]]
function M.score_record(query, rec, q_bpm, use_hat)
  if rec.num ~= query.num or rec.den ~= query.den then return nil end
  local bar_len = P.bar_steps(query.num, query.den)
  local win = query.bars * bar_len
  local total = rec.len
  -- round the groove up to whole bars (a file often ends on the last note, not the bar line)
  local nbars = math.max(1, math.ceil(total / bar_len - 0.01))
  total = nbars * bar_len
  local last_start = math.max(0, nbars - query.bars)
  local tf, label = M.tempo_factor(rec.bpm, q_bpm)
  local best = nil
  for b = 0, last_start do
    local from = b * bar_len
    local num, den = 0, 0
    for lane, w in pairs(M.WEIGHTS) do
      if lane ~= "hat" or use_hat then
        local s = M.lane_score(query.lanes[lane], slice(rec.lanes[lane], from, win, total))
        if s then
          num = num + w * s
          den = den + w
        end
      end
    end
    if den > 0 then
      local sim = num / den
      if not best or sim > best.sim then best = { sim = sim, start_bar = b } end
    end
  end
  if not best then return nil end
  best.tempo, best.label = tf, label
  best.score = best.sim * (0.75 + 0.25 * tf)
  return best
end

--[[ Search. records: array of records; opts: { bpm, top (default 50), use_hat, exclude_fills (default true),
  tempo_range (fraction, e.g. 0.1 = +/-10%; nil = any), filter(rec) -> bool, yield (function called every 200
  records, e.g. coroutine.yield) }.
  Returns array of { rec, score, sim, start_bar, tempo, label } sorted best first. ]]
function M.search(query, records, opts)
  opts = opts or {}
  local top = opts.top or 50
  local use_hat = opts.use_hat and P.count(query, "hat") > 0
  local exclude_fills = opts.exclude_fills ~= false
  local results = {}
  for i, rec in ipairs(records) do
    local ok = not (exclude_fills and rec.tags.fill)
    if ok and opts.tempo_range and opts.bpm and rec.bpm then
      ok = math.abs(rec.bpm - opts.bpm) <= opts.bpm * opts.tempo_range
    end
    if ok and opts.filter then ok = opts.filter(rec) end
    if ok then
      local r = M.score_record(query, rec, opts.bpm, use_hat)
      if r and r.sim > 0 then
        r.rec = rec
        results[#results + 1] = r
      end
    end
    if opts.yield and i % 200 == 0 then opts.yield(i, #records) end
  end
  table.sort(results, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.rec.path < b.rec.path
  end)
  for i = #results, top + 1, -1 do results[i] = nil end
  return results
end

return M
