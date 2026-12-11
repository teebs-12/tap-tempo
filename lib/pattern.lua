-- TapGroove: a drum pattern = onsets per lane on a fine grid.
-- Pure Lua (no reaper.*), so it is unit-tested offline.
--
-- Resolution: 24 steps per quarter note (holds 1/32 = 3 steps and 1/16T = 4 steps exactly).
-- A 4/4 bar is 96 steps. Steps are integers counted from the pattern's first downbeat.

local M = {}

M.STEPS_PER_QN = 24
M.LANES = { "kick", "snare", "hat" }
M.LANE_LABEL = { kick = "Kick", snare = "Snare", hat = "Hi-hat / Ride" }

-- Steps in one bar of num/den (den = 4 -> num quarter notes).
function M.bar_steps(num, den)
  return math.floor(M.STEPS_PER_QN * num * 4 / den + 0.5)
end

function M.new(bars, num, den)
  local p = { bars = bars or 1, num = num or 4, den = den or 4, lanes = {} }
  for _, l in ipairs(M.LANES) do p.lanes[l] = {} end
  return p
end

function M.length(p)
  return p.bars * M.bar_steps(p.num, p.den)
end

local function find(list, step)
  for i, s in ipairs(list) do
    if s == step then return i end
    if s > step then return nil end
  end
  return nil
end

function M.has(p, lane, step)
  return find(p.lanes[lane], step) ~= nil
end

-- Add an onset (keeps the list sorted and unique).
function M.add(p, lane, step)
  local list = p.lanes[lane]
  local i = 1
  while list[i] and list[i] < step do i = i + 1 end
  if list[i] ~= step then table.insert(list, i, step) end
end

function M.remove(p, lane, step)
  local i = find(p.lanes[lane], step)
  if i then table.remove(p.lanes[lane], i) end
end

function M.toggle(p, lane, step)
  if M.has(p, lane, step) then M.remove(p, lane, step) else M.add(p, lane, step) end
end

function M.count(p, lane)
  if lane then return #p.lanes[lane] end
  local n = 0
  for _, l in ipairs(M.LANES) do n = n + #p.lanes[l] end
  return n
end

function M.copy(p)
  local c = M.new(p.bars, p.num, p.den)
  for _, l in ipairs(M.LANES) do
    for i, s in ipairs(p.lanes[l]) do c.lanes[l][i] = s end
  end
  return c
end

-- Coarse fingerprint: one 16-slot bitmask per bar (slot = nearest 16th of the bar), as one integer per lane.
-- Up to 4 bars fit in 64 bits. Used to pre-filter library windows quickly.
-- `list` holds steps relative to the window start; `bars` and `bar_len` (steps) describe the window.
function M.mask(list, bars, bar_len)
  local m = 0
  local slot_len = bar_len / 16
  for _, s in ipairs(list) do
    local bar = s // bar_len
    if bar >= 0 and bar < bars then
      local slot = math.floor((s - bar * bar_len) / slot_len + 0.5)
      if slot >= 16 then slot = 15 end
      m = m | (1 << (bar * 16 + slot))
    end
  end
  return m
end

function M.popcount(x)
  local n = 0
  while x ~= 0 do
    x = x & (x - 1)
    n = n + 1
  end
  return n
end

return M
