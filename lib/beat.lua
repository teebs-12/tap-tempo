-- TapGroove: the beat on the step grid: a pattern (pattern.lua) with its tempo and grid resolution, the edits the
-- grid makes, undo, and saving. Pure Lua (no reaper.*), unit-tested offline.
--
-- The grid shows one cell per `res` step (a quantize.GRIDS name: "1/8", "1/16", "1/16T", "1/32"); every hit sits on
-- a cell. A bar holds a whole number of cells at every resolution (bars are multiples of 12 steps).

local P = require("pattern")
local Q = require("quantize")

local M = {}

M.LANES = { "hat", "snare", "kick" } -- top to bottom on the grid
M.BAR_OPTIONS = { 1, 2, 4 }
M.RES = { { "1/8", "8th" }, { "1/16", "16th" }, { "1/16T", "16th triplet" }, { "1/32", "32nd" } }
M.SIGS = { { 4, 4 }, { 3, 4 }, { 2, 4 }, { 5, 4 }, { 6, 8 }, { 7, 8 }, { 12, 8 } }
local UNDO_MAX = 100

function M.new(bars, num, den, res, bpm)
  return { p = P.new(bars or 1, num or 4, den or 4), res = res or "1/16", bpm = bpm or 120, undo = {} }
end

-- True when the grid can show a time signature: a bar must hold a whole number of cells at every resolution.
function M.sig_ok(num, den)
  num, den = tonumber(num), tonumber(den)
  if not num or not den or num < 1 or num > 16 or (den ~= 2 and den ~= 4 and den ~= 8 and den ~= 16) then
    return false
  end
  return P.bar_steps(num, den) % 12 == 0
end

function M.cell(b) return Q.GRID_STEPS[b.res] or 6 end           -- steps per cell
function M.length(b) return P.length(b.p) end                    -- steps
function M.cells(b) return M.length(b) // M.cell(b) end
function M.len_qn(b) return M.length(b) / P.STEPS_PER_QN end

-- Steps in one counted beat: a quarter note in x/4, a dotted quarter in 6/8, 9/8, 12/8, else an eighth in x/8.
function M.beat_steps(num, den)
  if den == 8 and num % 3 == 0 then return 36 end
  return P.STEPS_PER_QN * 4 // den
end

function M.has(b, lane, cell) return P.has(b.p, lane, cell * M.cell(b)) end

function M.set(b, lane, cell, on)
  local s = cell * M.cell(b)
  if on then P.add(b.p, lane, s) else P.remove(b.p, lane, s) end
end

function M.clear(b)
  b.p = P.new(b.p.bars, b.p.num, b.p.den)
end

-- Bar, beat and subdivision (all from 1) of a cell, for tooltips.
function M.where(b, cell)
  local s = cell * M.cell(b)
  local bar_len = P.bar_steps(b.p.num, b.p.den)
  local beat_len = M.beat_steps(b.p.num, b.p.den)
  local in_bar = s % bar_len
  return s // bar_len + 1, in_bar // beat_len + 1, (in_bar % beat_len) // M.cell(b) + 1
end

---------------------------------------------------------------- shape changes
-- Number of bars: fewer cuts the end off, more repeats what is there.
function M.set_bars(b, bars)
  local old = b.p
  if bars == old.bars then return end
  local np = P.new(bars, old.num, old.den)
  local old_len, new_len = P.length(old), P.length(np)
  for _, lane in ipairs(P.LANES) do
    for _, s in ipairs(old.lanes[lane]) do
      local k = s
      while k < new_len do
        P.add(np, lane, k)
        k = k + old_len
      end
    end
  end
  b.p = np
end

-- Resolution: hits move to the nearest cell of the new grid.
function M.set_res(b, res)
  local g = Q.GRID_STEPS[res]
  if not g or res == b.res then return end
  local len = P.length(b.p)
  local np = P.new(b.p.bars, b.p.num, b.p.den)
  for _, lane in ipairs(P.LANES) do
    for _, s in ipairs(b.p.lanes[lane]) do
      P.add(np, lane, (math.floor(s / g + 0.5) * g) % len)
    end
  end
  b.p, b.res = np, res
end

-- Time signature: each bar keeps the hits that still fit in it.
function M.set_sig(b, num, den)
  local old = b.p
  if old.num == num and old.den == den then return end
  local np = P.new(old.bars, num, den)
  local ob, nb = P.bar_steps(old.num, old.den), P.bar_steps(num, den)
  for _, lane in ipairs(P.LANES) do
    for _, s in ipairs(old.lanes[lane]) do
      local bar, off = s // ob, s % ob
      if off < nb then P.add(np, lane, bar * nb + off) end
    end
  end
  b.p = np
end

---------------------------------------------------------------- tapping
--[[ A tapped beat replaces the lanes that were tapped (`tapped`: { lane = true }); the other lanes are kept from
  `base` (a snapshot), fitted to the tapped beat's time signature, length and grid.
  tp: the tapped pattern (quantize.build), res: its grid. ]]
function M.apply_take(b, base, tp, res, tapped)
  local t = { p = P.copy(base.p), res = base.res }
  M.set_sig(t, tp.num, tp.den)
  M.set_bars(t, tp.bars)
  M.set_res(t, res)
  for _, lane in ipairs(P.LANES) do
    if tapped[lane] then
      t.p.lanes[lane] = {}
      for _, s in ipairs(tp.lanes[lane]) do P.add(t.p, lane, s) end
    end
  end
  b.p, b.res = t.p, res
end

-- A hit tapped along with the looping beat, at `qn` quarter notes into the loop (wrapped, snapped to the grid).
-- Returns the step it landed on.
function M.add_at(b, lane, qn)
  local g = M.cell(b)
  local s = (math.floor(qn * P.STEPS_PER_QN / g + 0.5) * g) % M.length(b)
  P.add(b.p, lane, s)
  return s
end

---------------------------------------------------------------- undo
function M.snapshot(b) return { p = P.copy(b.p), res = b.res } end

function M.restore(b, s) b.p, b.res = P.copy(s.p), s.res end

function M.push_undo(b)
  local u = b.undo
  u[#u + 1] = M.snapshot(b)
  if #u > UNDO_MAX then table.remove(u, 1) end
end

function M.undo(b)
  local s = table.remove(b.undo)
  if not s then return false end
  M.restore(b, s)
  return true
end

---------------------------------------------------------------- saving
function M.encode(b)
  local t = { bars = b.p.bars, num = b.p.num, den = b.p.den, res = b.res, bpm = b.bpm }
  for _, lane in ipairs(P.LANES) do t[lane] = b.p.lanes[lane] end
  return t
end

-- A beat from M.encode's table; nil if it doesn't describe a valid beat.
function M.decode(t)
  if type(t) ~= "table" then return nil end
  local bars, num, den, bpm = tonumber(t.bars), tonumber(t.num), tonumber(t.den), tonumber(t.bpm)
  if not (bars and num and den and bpm and Q.GRID_STEPS[t.res]) then return nil end
  if bars < 1 or bars > 8 or not M.sig_ok(num, den) then return nil end
  local b = M.new(math.floor(bars), math.floor(num), math.floor(den), t.res, math.max(30, math.min(300, bpm)))
  local g, len = M.cell(b), M.length(b)
  for _, lane in ipairs(P.LANES) do
    if type(t[lane]) == "table" then
      for _, s in ipairs(t[lane]) do
        s = tonumber(s)
        if s and s >= 0 and s < len and s % g == 0 then P.add(b.p, lane, math.floor(s)) end
      end
    end
  end
  return b
end

return M
