-- TapGroove: the groove library: folders, incremental scan, and the index cache on disk.
-- Cache: <resource>/Data/TapGroove/index.txt
--   line 1: "TAPGROOVE_INDEX <version>"
--   "D<TAB>folder<TAB>map"  starts a folder's records; "F<TAB>..." lines are records (index.lua).

local Pf = require("platform")
local C = require("config")
local D = require("drummaps")
local smf = require("smf")
local index = require("index")

local M = {}

M.folders = {}   -- { { path = ..., map = "gm" } }
M.records = {}   -- all records; rec.folder = folder path
M.scan = nil     -- running scan: { co, done, total_seen, status }
M.status = ""

local by_folder = {} -- folder path -> { map = id, recs = { path -> rec } }

local function cache_path() return Pf.join(Pf.data_dir(), "index.txt") end

local function rebuild_list()
  local all = {}
  for _, f in ipairs(M.folders) do
    local entry = by_folder[f.path]
    if entry then
      for _, rec in pairs(entry.recs) do all[#all + 1] = rec end
    end
  end
  table.sort(all, function(a, b) return a.path < b.path end)
  M.records = all
end

-- The drum map a library folder is read with.
function M.map_of(folder)
  local entry = by_folder[folder or ""]
  return entry and entry.map or "gm"
end

function M.count(folder)
  local entry = by_folder[folder]
  if not entry then return 0 end
  local n = 0
  for _ in pairs(entry.recs) do n = n + 1 end
  return n
end

function M.load()
  M.folders = C.get_json("folders", {})
  by_folder = {}
  local data = Pf.read_file(cache_path())
  if data and data:match("^TAPGROOVE_INDEX (%d+)") == tostring(index.VERSION) then
    local cur = nil
    for line in data:gmatch("[^\n]+") do
      local tag = line:sub(1, 2)
      if tag == "D\t" then
        local path, map = line:match("^D\t([^\t]*)\t([^\t]*)$")
        if path then
          cur = { map = map, recs = {} }
          by_folder[path] = cur
        end
      elseif tag == "F\t" and cur then
        local rec = index.decode(line)
        if rec then cur.recs[rec.path] = rec end
      end
    end
    for path, entry in pairs(by_folder) do
      for _, rec in pairs(entry.recs) do rec.folder = path end
    end
  end
  rebuild_list()
end

function M.save_cache()
  local out = { "TAPGROOVE_INDEX " .. index.VERSION }
  for _, f in ipairs(M.folders) do
    local entry = by_folder[f.path]
    if entry then
      out[#out + 1] = "D\t" .. f.path .. "\t" .. entry.map
      local paths = {}
      for p in pairs(entry.recs) do paths[#paths + 1] = p end
      table.sort(paths)
      for _, p in ipairs(paths) do out[#out + 1] = index.encode(entry.recs[p]) end
    end
  end
  Pf.write_file(cache_path(), table.concat(out, "\n") .. "\n")
end

local function save_folders() C.set_json("folders", M.folders) end

local function is_midi(name)
  if name:sub(1, 2) == "._" then return false end -- macOS AppleDouble metadata files, not MIDI
  local low = name:lower()
  return low:sub(-4) == ".mid" or low:sub(-5) == ".midi"
end

-- All MIDI files under `root` (recursive), relative path included. Yields every 50 folders when in a coroutine.
local function list_files(root, limit)
  local out = {}
  local stack = { { root, "" } }
  local dirs = 0
  while #stack > 0 do
    local dir, rel = table.unpack(table.remove(stack))
    reaper.EnumerateFiles(dir, -1) -- re-read the folder (REAPER caches listings)
    local i = 0
    while true do
      local name = reaper.EnumerateFiles(dir, i)
      if not name then break end
      if is_midi(name) and not name:find("[\t\n]") then
        out[#out + 1] = { Pf.join(dir, name), rel .. name }
        if limit and #out >= limit then return out end
      end
      i = i + 1
    end
    reaper.EnumerateSubdirectories(dir, -1)
    i = 0
    while true do
      local sub = reaper.EnumerateSubdirectories(dir, i)
      if not sub then break end
      if sub:sub(1, 1) ~= "." then stack[#stack + 1] = { Pf.join(dir, sub), rel .. sub .. "/" } end
      i = i + 1
    end
    dirs = dirs + 1
    if dirs % 50 == 0 and coroutine.isyieldable() then coroutine.yield() end
  end
  return out
end

-- Suggest a folder's map from the notes in up to 40 of its files (or in `files`, a list of full paths).
function M.guess_map(path, files)
  local hist = {}
  if not files then
    files = {}
    for i, f in ipairs(list_files(path, 40)) do files[i] = f[1] end
  end
  for _, f in ipairs(files) do
    local parsed = smf.parse(Pf.read_file(f) or "")
    if parsed then
      for _, n in ipairs(parsed.notes) do hist[n[2]] = (hist[n[2]] or 0) + 1 end
    end
  end
  return D.guess(hist)
end

-- Add a folder. Returns true, or false + message.
function M.add_folder(path, map)
  path = (path or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("[/\\]+$", "")
  if path == "" then return false, "Type the folder's path first." end
  if path:find("[\t\n]") then return false, "That path contains a tab or a new line." end
  reaper.EnumerateFiles(path, -1) -- re-read the folder listing
  reaper.EnumerateSubdirectories(path, -1)
  if not reaper.EnumerateFiles(path, 0) and not reaper.EnumerateSubdirectories(path, 0) then
    return false, "Can't read that folder (or it is empty): " .. path
  end
  for _, f in ipairs(M.folders) do
    if f.path == path then return false, "That folder is already in the library." end
  end
  M.folders[#M.folders + 1] = { path = path, map = map or M.guess_map(path) }
  save_folders()
  return true
end

function M.remove_folder(i)
  local f = table.remove(M.folders, i)
  if f then by_folder[f.path] = nil end
  save_folders()
  rebuild_list()
  M.save_cache()
end

function M.set_folder_map(i, map)
  local f = M.folders[i]
  if not f or f.map == map then return end
  f.map = map
  save_folders()
  -- its records were mapped with the old map: rescan the folder
  if by_folder[f.path] then by_folder[f.path].recs = {} end
  by_folder[f.path] = nil
  rebuild_list()
end

-- Start a scan of every folder (only new or changed files are read).
function M.start_scan()
  if M.scan and not M.scan.done then return end
  local job = { done = false, files = 0, total = 0, read = 0, status = "Listing files…" }
  job.co = coroutine.create(function()
    for _, f in ipairs(M.folders) do
      local entry = by_folder[f.path]
      if not entry or entry.map ~= f.map then
        entry = { map = f.map, recs = {} }
        by_folder[f.path] = entry
      end
      local map = D.get(f.map) or D.get("gm")
      job.status = "Listing " .. Pf.basename(f.path) .. "…"
      local files = list_files(f.path)
      job.total = job.total + #files
      local keep = {}
      for n, file in ipairs(files) do
        local path, rel = file[1], file[2]
        local size = Pf.file_size(path)
        local old = entry.recs[path]
        if old and old.size == size then
          keep[path] = old
        else
          local data = Pf.read_file(path)
          local parsed = data and smf.parse(data)
          if parsed then
            local rec = index.record(parsed, map, path, rel, size)
            rec.folder = f.path
            keep[path] = rec
          end
          job.read = job.read + 1
        end
        job.files = job.files + 1
        if n % 25 == 0 then
          job.status = string.format("%s: %d / %d files", Pf.basename(f.path), n, #files)
          coroutine.yield()
        end
      end
      entry.recs = keep -- files that are gone are dropped
    end
  end)
  M.scan = job
end

-- Advance a running scan for about `budget` seconds. Call once per frame.
function M.tick(budget)
  local job = M.scan
  if not job or job.done then return end
  local t_end = reaper.time_precise() + (budget or 0.02)
  repeat
    local ok, err = coroutine.resume(job.co)
    if not ok then
      job.done, job.status = true, "Scan failed: " .. tostring(err)
      return
    end
    if coroutine.status(job.co) == "dead" then
      job.done = true
      rebuild_list()
      M.save_cache()
      job.status = string.format("%d grooves indexed (%d files read, %d unchanged).", #M.records, job.read,
        job.files - job.read)
      return
    end
  until reaper.time_precise() > t_end
end

-- Read one groove's notes for a window (for preview and insertion), in the folder's map.
-- Returns notes { {qn, pitch, vel, chan, len_qn} }, length in QN, source map id; or nil + message.
function M.window_notes(rec, start_bar, bars)
  local data = Pf.read_file(rec.path)
  if not data then return nil, "Can't read " .. rec.path end
  local parsed, err = smf.parse(data)
  if not parsed then return nil, err end
  local notes, len = index.window_notes(parsed, start_bar, bars, rec.num, rec.den)
  local entry = by_folder[rec.folder or ""]
  return notes, len, entry and entry.map or "gm"
end

return M
