-- TapGroove: groove records for the library index, and their on-disk text format.
-- Pure Lua, unit-tested offline. (Scanning folders on disk is in library.lua.)
--
-- A record: { path, name, size, bpm (or nil), num, den, len (steps), tags = {fill=true,...},
--             lanes = { kick = {steps}, snare = {...}, hat = {...} } }
-- Steps are 24 per quarter note from the start of the file, after mapping notes to lanes with the folder's map.

local P = require("pattern")
local D = require("drummaps")

local M = {}

M.VERSION = 1 -- bump when the record format or the analysis changes (forces a rescan)

local TAG_WORDS = {
  fill = "fill", fills = "fill", intro = "intro", verse = "verse", chorus = "chorus", bridge = "bridge",
  outro = "outro", ending = "ending", ["break"] = "break", breakdown = "break", pre = "pre",
  half = "half-time", halftime = "half-time", double = "double-time", shuffle = "shuffle", swing = "shuffle",
  blast = "blast", groove = "groove", crash = "crash",
}

-- Tags from the file name and its folder names (relative to the library root).
function M.tags_for(rel_path)
  local tags = {}
  for word in rel_path:lower():gmatch("[%a]+") do
    local t = TAG_WORDS[word]
    if t then tags[t] = true end
  end
  return tags
end

-- Tempo written in a file name, e.g. "Verse 02 120bpm.mid" or "120 BPM - Groove.mid".
function M.bpm_from_name(name)
  local n = name:lower():match("(%d%d%d?)%s*bpm")
  n = tonumber(n)
  if n and n >= 40 and n <= 300 then return n end
  return nil
end

--[[ Build a record from a parsed MIDI file (smf.parse) and the folder's map.
  Also returns a note histogram {pitch -> count} (for guessing a folder's map). ]]
function M.record(parsed, map, path, rel_path, size)
  local lookup = D.source_lookup(map)
  local lanes = { kick = {}, snare = {}, hat = {} }
  local seen = { kick = {}, snare = {}, hat = {} }
  local hist = {}
  local scale = P.STEPS_PER_QN / parsed.ppq
  for _, n in ipairs(parsed.notes) do
    hist[n[2]] = (hist[n[2]] or 0) + 1
    local art = lookup[n[2]]
    local lane = art and D.LANE[art]
    if lane then
      local s = math.floor(n[1] * scale + 0.5)
      if not seen[lane][s] then
        seen[lane][s] = true
        local l = lanes[lane]
        l[#l + 1] = s
      end
    end
  end
  for _, l in pairs(lanes) do table.sort(l) end
  local name = (path:match("([^/\\]+)$") or path):gsub("%.[Mm][Ii][Dd][Ii]?$", "")
  local rec = {
    path = path, name = name, size = size or 0,
    bpm = parsed.bpm or M.bpm_from_name(rel_path or name),
    num = parsed.num or 4, den = parsed.den or 4,
    len = math.floor(parsed.length * scale + 0.5),
    tags = M.tags_for(rel_path or name),
    lanes = lanes,
  }
  return rec, hist
end

local function csv(list)
  local t = {}
  for i, v in ipairs(list) do t[i] = tostring(v) end
  return table.concat(t, ",")
end

local function uncsv(s)
  local out = {}
  for v in s:gmatch("[^,]+") do out[#out + 1] = tonumber(v) end
  return out
end

local function tag_list(tags)
  local t = {}
  for k in pairs(tags) do t[#t + 1] = k end
  table.sort(t)
  return table.concat(t, ",")
end

-- One line per record (tab-separated; paths with tabs or newlines are skipped by the scanner).
function M.encode(rec)
  return table.concat({ "F", rec.path, rec.size, rec.bpm and string.format("%.3f", rec.bpm) or "",
    rec.num, rec.den, rec.len, tag_list(rec.tags), csv(rec.lanes.kick), csv(rec.lanes.snare),
    csv(rec.lanes.hat) }, "\t")
end

function M.decode(line)
  local f = {}
  for v in (line .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = v end
  if f[1] ~= "F" or #f < 11 then return nil end
  local tags = {}
  for t in f[8]:gmatch("[^,]+") do tags[t] = true end
  local path = f[2]
  return {
    path = path,
    name = (path:match("([^/\\]+)$") or path):gsub("%.[Mm][Ii][Dd][Ii]?$", ""),
    size = tonumber(f[3]) or 0, bpm = tonumber(f[4]), num = tonumber(f[5]) or 4, den = tonumber(f[6]) or 4,
    len = tonumber(f[7]) or 0, tags = tags,
    lanes = { kick = uncsv(f[9]), snare = uncsv(f[10]), hat = uncsv(f[11]) },
  }
end

--[[ Notes of a window of a parsed MIDI file, for preview and insertion.
  start_bar, bars: the window (bars of num/den); a file shorter than the window is looped to fill it.
  Returns { {qn, pitch, vel, chan, len_qn} } relative to the window start, sorted, and the window length in QN. ]]
function M.window_notes(parsed, start_bar, bars, num, den)
  local bar_qn = num * 4 / den
  local bar_len = parsed.ppq * bar_qn
  local nbars = math.max(1, math.ceil(parsed.length / bar_len - 0.01))
  local total = nbars * bar_len
  local from = start_bar * bar_len
  local win = bars * bar_len
  local out = {}
  local pos, src_from = 0, from
  while pos < win do
    for _, n in ipairs(parsed.notes) do
      local t = n[1] - src_from + pos
      if n[1] >= src_from and n[1] < total and t < win then
        out[#out + 1] = { t / parsed.ppq, n[2], n[3], n[4], math.max(n[5], 1) / parsed.ppq }
      end
    end
    pos = pos + (total - src_from)
    src_from = 0
  end
  table.sort(out, function(a, b) return a[1] < b[1] end)
  return out, bars * bar_qn
end

return M
