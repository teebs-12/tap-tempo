-- TapGroove: Standard MIDI File reader (formats 0 and 1) and a small format-0 writer (for test fixtures).
-- Pure Lua 5.3+ (string.unpack), unit-tested offline.

local M = {}

local function read_vlq(data, pos)
  local v = 0
  for _ = 1, 4 do
    local b = data:byte(pos)
    if not b then return nil, pos end
    pos = pos + 1
    v = (v << 7) | (b & 0x7F)
    if b < 0x80 then return v, pos end
  end
  return v, pos
end

local DATA_LEN = { [0x80] = 2, [0x90] = 2, [0xA0] = 2, [0xB0] = 2, [0xC0] = 1, [0xD0] = 1, [0xE0] = 2 }

--[[ Parse a MIDI file.
  Returns {
    format, ppq,
    bpm (first tempo, or nil), num, den (first time signature, or nil),
    notes = { {tick, pitch, vel, chan, len} ... } sorted by tick (all tracks, note-on with velocity > 0),
    length = last tick (end of the last note or event),
  } or nil + error. ]]
function M.parse(data)
  if type(data) ~= "string" or data:sub(1, 4) ~= "MThd" then return nil, "not a MIDI file" end
  local hlen, format, ntrks, division = string.unpack(">I4 I2 I2 I2", data, 5)
  if division >= 0x8000 then return nil, "SMPTE time division not supported" end
  local out = { format = format, ppq = division, notes = {}, length = 0 }
  local pos = 9 + hlen
  local open = {} -- [chan*128+pitch] = list of notes waiting for a note-off

  for _ = 1, ntrks do
    if pos + 7 > #data then break end
    local id = data:sub(pos, pos + 3)
    local len = string.unpack(">I4", data, pos + 4)
    local p, stop = pos + 8, math.min(pos + 8 + len, #data + 1)
    pos = pos + 8 + len
    if id == "MTrk" then
      local tick, status = 0, nil
      while p < stop do
        local delta
        delta, p = read_vlq(data, p)
        if not delta then break end
        tick = tick + delta
        local b = data:byte(p)
        if not b then break end
        if b == 0xFF then -- meta
          local mtype = data:byte(p + 1)
          local mlen
          mlen, p = read_vlq(data, p + 2)
          if not mlen then break end
          if mtype == 0x51 and mlen == 3 and not out.bpm then
            local us = string.unpack(">I3", data, p)
            if us > 0 then out.bpm = 60000000 / us end
          elseif mtype == 0x58 and mlen >= 2 and not out.num then
            out.num = data:byte(p)
            out.den = 1 << data:byte(p + 1)
          end
          p = p + mlen
          status = nil
        elseif b == 0xF0 or b == 0xF7 then -- sysex
          local slen
          slen, p = read_vlq(data, p + 1)
          if not slen then break end
          p = p + slen
          status = nil
        else
          if b >= 0x80 then
            status = b
            p = p + 1
          end
          if not status then break end -- running status without a status byte: corrupt
          local kind, chan = status & 0xF0, status & 0x0F
          local n = DATA_LEN[kind] or 0
          local d1, d2 = data:byte(p), data:byte(p + 1)
          p = p + n
          if kind == 0x90 and d2 and d2 > 0 then
            local note = { tick, d1, d2, chan, 0 }
            out.notes[#out.notes + 1] = note
            local key = chan * 128 + d1
            open[key] = open[key] or {}
            table.insert(open[key], note)
          elseif kind == 0x80 or (kind == 0x90 and d2 == 0) then
            local q = open[chan * 128 + (d1 or 0)]
            if q and #q > 0 then
              local note = table.remove(q, 1)
              note[5] = tick - note[1]
            end
          end
        end
        if tick > out.length then out.length = tick end
      end
    end
  end
  table.sort(out.notes, function(a, b) return a[1] < b[1] end)
  return out
end

local function vlq(v)
  local bytes = { v & 0x7F }
  v = v >> 7
  while v > 0 do
    table.insert(bytes, 1, (v & 0x7F) | 0x80)
    v = v >> 7
  end
  return string.char(table.unpack(bytes))
end

--[[ Write a format-0 MIDI file.
  t = { ppq, bpm, num, den, notes = { {tick, pitch, vel, chan, len} }, length (optional end tick) } ]]
function M.write(t)
  local ev = {}
  for _, n in ipairs(t.notes) do
    local chan = n[4] or 9
    local len = (n[5] and n[5] > 0) and n[5] or math.max(1, t.ppq // 8)
    ev[#ev + 1] = { n[1], 1, string.char(0x90 | chan, n[2], n[3]) }
    ev[#ev + 1] = { n[1] + len, 0, string.char(0x80 | chan, n[2], 0) } -- offs sort before ons at the same tick
  end
  table.sort(ev, function(a, b)
    if a[1] ~= b[1] then return a[1] < b[1] end
    return a[2] < b[2]
  end)
  local parts = {}
  if t.bpm then
    local us = math.floor(60000000 / t.bpm + 0.5)
    parts[#parts + 1] = vlq(0) .. "\xFF\x51\x03" .. string.pack(">I3", us)
  end
  if t.num then
    local dpow = 0
    while (1 << dpow) < (t.den or 4) do dpow = dpow + 1 end
    parts[#parts + 1] = vlq(0) .. "\xFF\x58\x04" .. string.char(t.num, dpow, 24, 8)
  end
  local tick = 0
  for _, e in ipairs(ev) do
    parts[#parts + 1] = vlq(e[1] - tick) .. e[3]
    tick = e[1]
  end
  local end_tick = math.max(tick, t.length or 0)
  parts[#parts + 1] = vlq(end_tick - tick) .. "\xFF\x2F\x00"
  local trk = table.concat(parts)
  return "MThd" .. string.pack(">I4 I2 I2 I2", 6, 0, 1, t.ppq) .. "MTrk" .. string.pack(">I4", #trk) .. trk
end

return M
