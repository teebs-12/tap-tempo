-- TapGroove: copy MIDI grooves from one drum map to another (e.g. General MIDI -> GGD Modern & Massive 2).
-- The copy is the original file with only the drum note numbers changed: timing, velocities, tempo, time signature,
-- track names and every other event stay as they are. Notes the source map doesn't know are left out (they would
-- trigger an unrelated sound in the target plugin), unless keep_unknown is set. The originals are never written to.
-- Pure Lua 5.3+ except convert_folder (REAPER's file enumeration); convert_bytes is unit-tested offline.

local D = require("drummaps")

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

local function vlq(v)
  local bytes = { v & 0x7F }
  v = v >> 7
  while v > 0 do
    table.insert(bytes, 1, (v & 0x7F) | 0x80)
    v = v >> 7
  end
  return string.char(table.unpack(bytes))
end

local DATA_LEN = { [0x80] = 2, [0x90] = 2, [0xA0] = 2, [0xB0] = 2, [0xC0] = 1, [0xD0] = 1, [0xE0] = 2 }

-- Note table from src map to dst map: { [src note] = dst note }. Notes the source map doesn't know are absent.
function M.note_table(src_map, dst_map)
  local t = {}
  for note, art in pairs(D.source_lookup(src_map)) do
    local n = D.target_note(dst_map, art)
    if n then t[note] = n end
  end
  return t
end

--[[ Rewrite one MIDI file. tbl: { [old note] = new note }. Returns new bytes and stats
  { notes = n changed, dropped = { [note] = count } }, or nil + error. Note on/off and poly aftertouch are mapped;
  an unmapped note's events are dropped (their delta time carried to the next event) unless keep_unknown. Channel
  events are written with their status byte (no running status), so dropping one never breaks the next. ]]
function M.convert_bytes(data, tbl, keep_unknown)
  if type(data) ~= "string" or data:sub(1, 4) ~= "MThd" then return nil, "not a MIDI file" end
  local hlen = string.unpack(">I4", data, 5)
  local out = { data:sub(1, 8 + hlen) }
  local stats = { notes = 0, dropped = {} }
  local pos = 9 + hlen
  while pos <= #data do
    local id, len = data:sub(pos, pos + 3), select(1, string.unpack(">I4", data, pos + 4))
    local body_start, body_end = pos + 8, pos + 7 + len
    if body_end > #data then return nil, "truncated chunk" end
    if id ~= "MTrk" then
      out[#out + 1] = data:sub(pos, body_end) -- unknown chunk: copied
    else
      local ev = {}
      local p, status, carry = body_start, nil, 0
      while p <= body_end do
        local delta
        delta, p = read_vlq(data, p)
        if not delta then return nil, "bad delta time" end
        local b = data:byte(p)
        if not b then return nil, "truncated event" end
        local bytes
        if b == 0xFF then
          local mlen, q = read_vlq(data, p + 2)
          bytes = data:sub(p, q - 1 + mlen)
          p = q + mlen
          status = nil
        elseif b == 0xF0 or b == 0xF7 then
          local slen, q = read_vlq(data, p + 1)
          bytes = data:sub(p, q - 1 + slen)
          p = q + slen
          status = nil
        else
          if b >= 0x80 then
            status = b
            p = p + 1
          elseif not status then
            return nil, "running status without a status byte"
          end
          local n = DATA_LEN[status & 0xF0]
          if not n then return nil, "unknown event" end
          local d1, d2 = data:byte(p), n == 2 and data:byte(p + 1) or nil
          p = p + n
          local kind = status & 0xF0
          if kind == 0x80 or kind == 0x90 or kind == 0xA0 then
            local new = tbl[d1]
            if new then
              if kind == 0x90 and d2 > 0 then stats.notes = stats.notes + 1 end
              d1 = new
            elseif not keep_unknown then
              if kind == 0x90 and d2 > 0 then stats.dropped[d1] = (stats.dropped[d1] or 0) + 1 end
              d1 = nil
            end
          end
          if d1 then
            bytes = n == 2 and string.char(status, d1, d2) or string.char(status, d1)
          end
        end
        if bytes then
          ev[#ev + 1] = vlq(delta + carry) .. bytes
          carry = 0
        else
          carry = carry + delta
        end
      end
      local body = table.concat(ev)
      out[#out + 1] = "MTrk" .. string.pack(">I4", #body) .. body
    end
    pos = body_end + 1
  end
  return table.concat(out), stats
end

-- A converted folder's name: the original with the target's name added.
function M.output_name(name, dst_map)
  return name .. " (" .. dst_map.name .. ")"
end

local function walk(dir, rel, list)
  reaper.EnumerateFiles(dir, -1)
  reaper.EnumerateSubdirectories(dir, -1)
  local i = 0
  while true do
    local f = reaper.EnumerateFiles(dir, i)
    if not f then break end
    if f:lower():match("%.midi?$") and f:sub(1, 2) ~= "._" then list[#list + 1] = rel .. f end
    i = i + 1
  end
  i = 0
  while true do
    local s = reaper.EnumerateSubdirectories(dir, i)
    if not s then break end
    if s:sub(1, 1) ~= "." then walk(dir .. "/" .. s, rel .. s .. "/", list) end
    i = i + 1
  end
end

--[[ Convert every MIDI file under src into dst (same subfolders and file names). Existing files in dst are
  replaced; src is only read. Returns { files, written, failed = { {rel, err} }, notes, dropped = {note -> n} }. ]]
function M.convert_folder(src, dst, tbl, keep_unknown)
  local Pf = require("platform")
  local files = {}
  walk(src, "", files)
  local r = { files = #files, written = 0, failed = {}, notes = 0, dropped = {} }
  for _, rel in ipairs(files) do
    local data = Pf.read_file(src .. "/" .. rel)
    local new, stats = M.convert_bytes(data or "", tbl, keep_unknown)
    if not new then
      r.failed[#r.failed + 1] = { rel, stats }
    else
      local target = dst .. "/" .. rel
      reaper.RecursiveCreateDirectory(Pf.dirname(target), 0)
      local ok, err = Pf.write_file(target, new)
      if ok then
        r.written = r.written + 1
        r.notes = r.notes + stats.notes
        for n, c in pairs(stats.dropped) do r.dropped[n] = (r.dropped[n] or 0) + c end
      else
        r.failed[#r.failed + 1] = { rel, err }
      end
    end
  end
  return r
end

return M
