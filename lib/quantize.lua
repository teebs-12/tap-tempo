-- TapGroove: snap taps (in quarter notes from beat 1) to a grid and build a pattern.
-- Pure Lua, unit-tested offline.

local P = require("pattern")

local M = {}

-- Grid name -> length in steps (24 steps per quarter note).
M.GRIDS = { { "1/8", 12 }, { "1/16", 6 }, { "1/16T", 4 }, { "1/32", 3 } }
local GRID_STEPS = {}
for _, g in ipairs(M.GRIDS) do GRID_STEPS[g[1]] = g[2] end
M.GRID_STEPS = GRID_STEPS

local function err_for(qtaps, g)
  local e = 0
  for _, tp in ipairs(qtaps) do
    local s = tp.qn * P.STEPS_PER_QN
    local d = (s - math.floor(s / g + 0.5) * g) / g -- in grid units, -0.5..0.5
    e = e + d * d
  end
  return e / math.max(1, #qtaps)
end

-- True if two kick taps are closer than 3/4 of a 16th: double-kick (32nds).
local function has_double_kick(qtaps)
  local ks = {}
  for _, tp in ipairs(qtaps) do if tp.lane == "kick" then ks[#ks + 1] = tp.qn end end
  table.sort(ks)
  for i = 2, #ks do
    if ks[i] - ks[i - 1] < 0.75 * 0.25 then return true end
  end
  return false
end

-- Pick the grid that explains the taps: 1/16 unless triplets clearly fit better, or there is double-kick.
function M.auto_grid(qtaps)
  if has_double_kick(qtaps) then return "1/32" end
  local e16, e16t = err_for(qtaps, 6), err_for(qtaps, 4)
  if e16t < 0.5 * e16 and e16 > 0.02 then return "1/16T" end
  return "1/16"
end

--[[ Build a pattern.
  qtaps: { {qn=, lane=} } (qn relative to beat 1 of bar 1)
  opts: grid ("auto" or a name in GRIDS), strength (0..1, default 1), bars, num, den
  Returns pattern, grid name. Taps before beat 1 or past the last bar are dropped. ]]
function M.build(qtaps, opts)
  opts = opts or {}
  local grid = opts.grid or "auto"
  if grid == "auto" then grid = M.auto_grid(qtaps) end
  local g = GRID_STEPS[grid] or 6
  local strength = opts.strength or 1
  local p = P.new(opts.bars or 1, opts.num or 4, opts.den or 4)
  local len = P.length(p)
  for _, tp in ipairs(qtaps) do
    local s = tp.qn * P.STEPS_PER_QN
    local snapped = math.floor(s / g + 0.5) * g
    local step = math.floor(s + (snapped - s) * strength + 0.5)
    if step >= len and step - len < g / 2 + 1 then step = step - len end -- a late tap on the very last step wraps to 1
    if step >= 0 and step < len and p.lanes[tp.lane] then P.add(p, tp.lane, step) end
  end
  return p, grid
end

return M
