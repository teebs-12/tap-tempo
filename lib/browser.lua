-- TapGroove: the "Add groove folders" window, a path finder for the whole computer.
--   Search: type part of a folder's name; every matching folder on the computer is listed (macOS: Spotlight,
--           Windows: dir /s, Linux: find), each with the number of MIDI files under it.
--   Browse: places (home, Documents, drives...), a path bar and the current folder's subfolders.
--   MIDI folders: every folder on the computer that holds MIDI files.
-- Tick folders anywhere, check the drum map guessed for each, then add them all at once.
-- The searches run as background processes writing to a file in TapGroove's data folder, so the window never stalls.

local Pf = require("platform")
local Lib = require("library")
local D = require("drummaps")
local C = require("config")
local T = require("theme")

local M = {}
local ImGui, ctx, clipper

local POPUP = "Add groove folders"
local MAX_RESULTS = 3000
local ROW_H = 40

local b = {
  want_open = false,
  view = "search",        -- "search", "browse" or "midi"
  query = "", query_at = 0, query_sent = nil,
  dir = nil, path_input = "", subs = {}, places = nil,
  picked = {}, order = {}, -- path -> map id; the order they were ticked
  sel = nil,               -- highlighted row's path
  msg = "",
}

---------------------------------------------------------------- background processes
local jobs = {}  -- name -> { out = file, seq, started, done, lines }
local job_seq = 0

local function tmp(name) return Pf.join(Pf.data_dir(), "find_" .. name) end

local function sh_quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

-- Run `script` (sh on macOS/Linux, a cmd line on Windows) in the background; its stdout lands in jobs[name].lines.
-- Remove result files no job is waiting for (from searches that were replaced, or an earlier session).
local function cleanup()
  local dir = Pf.data_dir()
  local keep = {}
  for _, j in pairs(jobs) do if j.out and not j.done then keep[Pf.basename(j.out)] = true end end
  reaper.EnumerateFiles(dir, -1)
  local old, i = {}, 0
  while true do
    local f = reaper.EnumerateFiles(dir, i)
    if not f then break end
    if f:match("^find_.*%.txt") and not keep[f:gsub("%.part$", "")] then old[#old + 1] = Pf.join(dir, f) end
    i = i + 1
  end
  for _, f in ipairs(old) do os.remove(f) end
end

local function run(name, script)
  local old = jobs[name]
  if old then old.done = true end -- replaced: its file is cleaned up below or next time
  cleanup()
  job_seq = job_seq + 1
  local out = tmp(name .. "_" .. job_seq .. ".txt")
  local part = out .. ".part"
  os.remove(out)
  if Pf.is_windows then
    local bat = tmp(name .. ".bat")
    Pf.write_file(bat, "@echo off\r\nchcp 65001 >nul\r\n(" .. script .. ") > \"" .. part .. "\" 2>nul\r\nmove /y \"" ..
      part .. "\" \"" .. out .. "\" >nul\r\n")
    reaper.ExecProcess('cmd.exe /C "' .. bat .. '"', -2)
  else
    local shf = tmp(name .. ".sh")
    Pf.write_file(shf, "(" .. script .. ") > " .. sh_quote(part) .. " 2>/dev/null\nmv -f " .. sh_quote(part) .. " " ..
      sh_quote(out) .. "\n")
    reaper.ExecProcess('/bin/sh "' .. shf .. '"', -1)
  end
  jobs[name] = { out = out, started = reaper.time_precise(), done = false, lines = {} }
end

local function poll(name)
  local j = jobs[name]
  if not j or j.done then return end
  local f = io.open(j.out, "r")
  if not f then
    if reaper.time_precise() - j.started > 600 then j.done, j.failed = true, true end
    return
  end
  for line in f:lines() do
    line = line:gsub("\r$", "")
    if line ~= "" then j.lines[#j.lines + 1] = line end
  end
  f:close()
  os.remove(j.out)
  j.done = true
end

---------------------------------------------------------------- paths
local SKIP_ROOTS = { "/System/", "/usr/", "/bin/", "/sbin/", "/private/", "/dev/", "/cores/", "/opt/homebrew/",
  "/proc/", "/sys/", "/snap/" }

-- Folders not worth showing: hidden ones, insides of app/plug-in bundles, system folders.
local function skip(path)
  local p = path:gsub("\\", "/") .. "/"
  if p:find("/%.[^/]") then return true end
  if p:find("%.app/") or p:find("%.bundle/") or p:find("%.component/") or p:find("%.vst3?/") or p:find("%.clap/") or
      p:find("%.aaxplugin/") or p:find("%.framework/") or p:find("%.photoslibrary/") or p:find("%.logicx/") then
    return true
  end
  if p:find("/Library/Caches/") or p:find("/%$Recycle%.Bin/") or p:find("^%a:/Windows/") then return true end
  for _, r in ipairs(SKIP_ROOTS) do if p:sub(1, #r) == r then return true end end
  return false
end

local function norm(path)
  path = (path or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if path:sub(1, 1) == "~" then path = (os.getenv("HOME") or os.getenv("USERPROFILE") or "") .. path:sub(2) end
  if path:match("^%a:[/\\]?$") then return path:sub(1, 2) .. "\\" end
  if path == "/" then return path end
  return (path:gsub("[/\\]+$", ""))
end

local function parent(path)
  if path == "/" or path:match("^%a:\\$") then return nil end
  local p = Pf.dirname(path)
  if p == "" or p == "." then return "/" end
  if p:match("^%a:$") then return p .. "\\" end
  return p
end

local function child(dir, name)
  if dir == "/" then return "/" .. name end
  return Pf.join(dir, name)
end

local function exists(path)
  reaper.EnumerateSubdirectories(path, -1)
  reaper.EnumerateFiles(path, -1)
  if reaper.EnumerateSubdirectories(path, 0) or reaper.EnumerateFiles(path, 0) then return true end
  local f = io.open(path, "r") -- an empty folder: macOS / Linux can open it
  if f then f:close() return true end
  return false
end

local function home() return norm(os.getenv("HOME") or os.getenv("USERPROFILE") or "/") end

---------------------------------------------------------------- the MIDI index: every MIDI file on the computer
local idx = { state = nil, direct = {}, under = {}, dirs = {} } -- state: nil, "running", "ready", "failed"

local function start_index()
  idx.state = "running"
  if Pf.is_mac then
    run("midi", "mdfind 'kMDItemFSName == \"*.mid\"cd || kMDItemFSName == \"*.midi\"cd'")
  elseif Pf.is_windows then
    local parts = {}
    for c in ("CDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch(".") do
      if exists(c .. ":\\") then parts[#parts + 1] = 'dir /s /b /a-d "' .. c .. ':\\*.mid" "' .. c .. ':\\*.midi"' end
    end
    run("midi", table.concat(parts, " & "))
  else
    run("midi", "find / \\( -path /proc -o -path /sys -o -path /dev \\) -prune -o -type f \\( -iname '*.mid' " ..
      "-o -iname '*.midi' \\) -print")
  end
end

local function build_index()
  local direct, under, dirs = {}, {}, {}
  for _, f in ipairs(jobs.midi.lines) do
    local name = Pf.basename(f)
    if name:sub(1, 2) ~= "._" and not skip(f) then
      local d = Pf.dirname(f)
      if not direct[d] then dirs[#dirs + 1] = d end
      direct[d] = (direct[d] or 0) + 1
      local p = d
      while p do
        under[p] = (under[p] or 0) + 1
        p = parent(p)
      end
    end
  end
  table.sort(dirs, function(x, y) return x:lower() < y:lower() end)
  idx.direct, idx.under, idx.dirs = direct, under, dirs
  idx.state = "ready"
end

-- MIDI files under a folder (subfolders included), or nil while the index is not ready.
local function midi_under(path)
  if idx.state ~= "ready" then return nil end
  return idx.under[path] or 0
end

---------------------------------------------------------------- folder name search
local found = { query = nil, list = {}, more = false }

local function clean_words(q)
  local words = {}
  for w in q:gmatch("%S+") do
    w = w:gsub("[\"'*\\%%`$;&|<>%^]", "")
    if w ~= "" then words[#words + 1] = w end
  end
  return words
end

local function start_search(q)
  local words = clean_words(q)
  found.query, found.list, found.more = q, {}, false
  if #words == 0 then jobs.search = nil return end
  if Pf.is_mac then
    local terms = {}
    for i, w in ipairs(words) do terms[i] = 'kMDItemFSName == "*' .. w .. '*"cd' end
    run("search", "mdfind 'kMDItemContentTypeTree == \"public.folder\" && " .. table.concat(terms, " && ") ..
      "' | head -n " .. (MAX_RESULTS * 2))
  elseif Pf.is_windows then
    local parts = {}
    for c in ("CDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch(".") do
      if exists(c .. ":\\") then parts[#parts + 1] = 'dir /s /b /ad "' .. c .. ':\\*' .. words[1] .. '*"' end
    end
    run("search", table.concat(parts, " & "))
  else
    run("search", "find / \\( -path /proc -o -path /sys -o -path /dev \\) -prune -o -type d -iname " ..
      sh_quote("*" .. words[1] .. "*") .. " -print | head -n " .. (MAX_RESULTS * 2))
  end
end

local function finish_search()
  local words = clean_words(found.query or "")
  local list = {}
  for _, path in ipairs(jobs.search.lines) do
    path = norm(path)
    if not skip(path) then
      local name = Pf.basename(path):lower()
      local ok = true
      for _, w in ipairs(words) do if not name:find(w:lower(), 1, true) then ok = false break end end
      if ok then list[#list + 1] = path end
    end
  end
  found.more = #list > MAX_RESULTS
  while #list > MAX_RESULTS do list[#list] = nil end
  found.list = list
  found.sorted = false
end

-- Folders holding MIDI first, then shorter paths.
local function sort_found()
  if found.sorted or idx.state ~= "ready" then return end
  table.sort(found.list, function(x, y)
    local mx, my = (idx.under[x] or 0) > 0, (idx.under[y] or 0) > 0
    if mx ~= my then return mx end
    local dx, dy = select(2, x:gsub("[/\\]", "")), select(2, y:gsub("[/\\]", ""))
    if dx ~= dy then return dx < dy end
    return x:lower() < y:lower()
  end)
  found.sorted = true
end

---------------------------------------------------------------- browsing
local PACKAGE = { app = true, bundle = true, component = true, vst = true, vst3 = true, clap = true, aaxplugin = true,
  framework = true, photoslibrary = true, logicx = true, band = true, plugin = true }

local function read_dir(path)
  local subs = {}
  reaper.EnumerateSubdirectories(path, -1)
  local i = 0
  while true do
    local name = reaper.EnumerateSubdirectories(path, i)
    if not name then break end
    local ext = name:match("%.(%w+)$")
    if name:sub(1, 1) ~= "." and not (ext and PACKAGE[ext:lower()]) and name ~= "$RECYCLE.BIN" then
      subs[#subs + 1] = child(path, name)
    end
    i = i + 1
  end
  table.sort(subs, function(x, y) return Pf.basename(x):lower() < Pf.basename(y):lower() end)
  return subs
end

local function go(path)
  path = norm(path)
  if path == "" or not exists(path) then
    b.msg = "Can't open that folder: " .. path
    b.path_input = b.dir or ""
    return
  end
  b.dir, b.path_input, b.subs, b.msg = path, path, read_dir(path), ""
  b.view = "browse"
  C.set("browse_dir", path)
end

local function make_places()
  local h = home()
  local list = {}
  local function add(label, path)
    if path and exists(path) then list[#list + 1] = { label, path } end
  end
  add("Home", h)
  add("Documents", Pf.join(h, "Documents"))
  add("REAPER Media", Pf.join(h, "Documents", "REAPER Media"))
  add("Desktop", Pf.join(h, "Desktop"))
  add("Downloads", Pf.join(h, "Downloads"))
  add("Music", Pf.join(h, "Music"))
  if Pf.is_mac then
    add("Shared Library", "/Library/Application Support")
    -- drives; the startup disk is also in /Volumes (a link to /): skip the one that looks the same as /
    local function names(dir)
      local t = {}
      for i, p in ipairs(read_dir(dir)) do t[i] = Pf.basename(p) end
      return table.concat(t, "|")
    end
    local root_names = names("/")
    for _, v in ipairs(read_dir("/Volumes")) do
      if names(v) ~= root_names then add(Pf.basename(v), v) end
    end
    add("Computer", "/")
  elseif Pf.is_windows then
    for c in ("CDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch(".") do add(c .. ":", c .. ":\\") end
  else
    add("Computer", "/")
  end
  b.places = list
end

---------------------------------------------------------------- picking
local function in_library(path)
  for _, f in ipairs(Lib.folders) do if f.path == path then return true end end
  return false
end

local function pick(path, on)
  if on == nil then on = not b.picked[path] end
  if on and not b.picked[path] then
    if in_library(path) then return end
    local n = midi_under(path)
    if n == 0 then
      b.picked[path] = "gm"
    elseif n then -- read up to 40 of its files, found through the index (no folder walk)
      local files, pre = {}, path:gsub("[/\\]+$", "") .. Pf.sep
      for _, f in ipairs(jobs.midi.lines) do
        if f:sub(1, #pre) == pre and Pf.basename(f):sub(1, 2) ~= "._" then
          files[#files + 1] = f
          if #files >= 40 then break end
        end
      end
      b.picked[path] = Lib.guess_map(path, files)
    else
      b.picked[path] = Lib.guess_map(path)
    end
    b.order[#b.order + 1] = path
  elseif not on and b.picked[path] then
    b.picked[path] = nil
    for i, p in ipairs(b.order) do if p == path then table.remove(b.order, i) break end end
  end
end

local function add_picked()
  local added, errs = 0, {}
  for _, path in ipairs(b.order) do
    local ok, err = Lib.add_folder(path, b.picked[path])
    if ok then added = added + 1 else errs[#errs + 1] = err end
  end
  b.picked, b.order = {}, {}
  if added > 0 then Lib.start_scan() end
  return added, errs
end

---------------------------------------------------------------- drawing
local function count_label(path)
  local n = midi_under(path)
  if n == nil then return idx.state == "failed" and "" or "…", T.c.disabled end
  if n == 0 then return "no MIDI", T.c.disabled end
  return string.format("%d MIDI", n), T.c.accent
end

local function elide_left(text, max_w)
  if ImGui.CalcTextSize(ctx, text) <= max_w then return text end
  local lo, hi = 1, #text
  while lo < hi do
    local mid = (lo + hi) // 2
    if ImGui.CalcTextSize(ctx, "…" .. text:sub(mid)) <= max_w then hi = mid else lo = mid + 1 end
  end
  while lo <= #text and text:byte(lo) >= 0x80 and text:byte(lo) < 0xC0 do lo = lo + 1 end -- not mid-character
  return "…" .. text:sub(lo)
end

-- One folder row: tick box, name and path, MIDI count, Open. Click ticks it; double-click opens it.
local function row(path, i, show_path)
  ImGui.PushID(ctx, i)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  local w = ImGui.GetContentRegionAvail(ctx)
  local inlib = in_library(path)
  local picked = b.picked[path] ~= nil
  if ImGui.Selectable(ctx, "##row", picked or b.sel == path, ImGui.SelectableFlags_AllowDoubleClick |
      ImGui.SelectableFlags_AllowOverlap, w, ROW_H) then
    b.sel = path
    if ImGui.IsMouseDoubleClicked(ctx, 0) then
      ImGui.PopID(ctx)
      go(path)
      return true
    elseif not inlib then
      pick(path)
    end
  end
  local dl = ImGui.GetWindowDrawList(ctx)
  local fs = ImGui.GetFontSize(ctx)
  -- tick box
  local bx, by, bs = x + 8, y + (ROW_H - 16) / 2, 16
  if picked then
    ImGui.DrawList_AddRectFilled(dl, bx, by, bx + bs, by + bs, T.c.accent, 3)
    ImGui.DrawList_AddPolyline(dl, reaper.new_array({ bx + 4, by + 8, bx + 7, by + 11, bx + 12, by + 5 }),
      T.c.bg, ImGui.DrawFlags_None, 2)
  else
    ImGui.DrawList_AddRect(dl, bx, by, bx + bs, by + bs, inlib and T.c.disabled or T.c.border_light, 3, 0, 1)
  end
  -- count, open button
  local label, col = count_label(path)
  if inlib then label, col = "in library", T.c.disabled end
  local open_w = 58
  local lw = ImGui.CalcTextSize(ctx, label)
  local right = x + w - open_w - 12
  ImGui.DrawList_AddText(dl, right - lw, y + (ROW_H - fs) / 2, col, label)
  -- name and path
  local tx = bx + bs + 10
  local max_w = right - lw - 16 - tx
  local name = Pf.basename(path)
  if name == "" then name = path end
  if show_path then
    ImGui.DrawList_AddText(dl, tx, y + 4, inlib and T.c.muted or T.c.text, elide_left(name, max_w))
    ImGui.DrawList_AddText(dl, tx, y + 6 + fs, T.c.muted, elide_left(parent(path) or "", max_w))
  else
    ImGui.DrawList_AddText(dl, tx, y + (ROW_H - fs) / 2, inlib and T.c.muted or T.c.text, elide_left(name, max_w))
  end
  ImGui.SetCursorScreenPos(ctx, x + w - open_w - 4, y + (ROW_H - ImGui.GetFrameHeight(ctx)) / 2)
  local opened = false
  if ImGui.Button(ctx, "Open ›", open_w, 0) then opened = true end
  ImGui.SetItemTooltip(ctx, path)
  ImGui.SetCursorScreenPos(ctx, x, y + ROW_H)
  ImGui.Dummy(ctx, 0, 0)
  ImGui.PopID(ctx)
  if opened then go(path) return true end
  return false
end

local function list_child(id, h, items, show_path, empty_text)
  ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, T.c.surface)
  local visible = ImGui.BeginChild(ctx, id, 0, h, ImGui.ChildFlags_Borders)
  ImGui.PopStyleColor(ctx)
  if not visible then return end
  if #items == 0 then
    ImGui.Spacing(ctx)
    ImGui.TextDisabled(ctx, empty_text)
  else
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 0, 2)
    ImGui.ListClipper_Begin(clipper, #items, ROW_H + 2)
    local changed = false
    while not changed and ImGui.ListClipper_Step(clipper) do
      local a, z = ImGui.ListClipper_GetDisplayRange(clipper)
      for i = a + 1, z do
        if row(items[i], i, show_path) then changed = true break end
      end
    end
    if changed then ImGui.ListClipper_End(clipper) end
    ImGui.PopStyleVar(ctx)
  end
  ImGui.EndChild(ctx)
end

local function view_button(id, label)
  local on = b.view == id
  if on then ImGui.PushStyleColor(ctx, ImGui.Col_Button, T.c.accent_surface) end
  local pressed = ImGui.Button(ctx, label)
  if on then ImGui.PopStyleColor(ctx) end
  if pressed then
    b.view = id
    if id == "browse" and not b.dir then
      local d = C.get("browse_dir")
      go((d and d ~= "" and exists(d)) and d or home())
    end
  end
end

local function draw_search(h)
  ImGui.SetNextItemWidth(ctx, -1)
  if ImGui.IsWindowAppearing(ctx) or b.focus_search then
    ImGui.SetKeyboardFocusHere(ctx)
    b.focus_search = false
  end
  local ch, q = ImGui.InputTextWithHint(ctx, "##q", "Type part of a folder's name, e.g. groove, gm, slam…", b.query)
  if ch then b.query, b.query_at = q, reaper.time_precise() end
  local j = jobs.search
  local status
  if b.query:match("^%s*$") then
    status = "Searches every folder on this computer by name."
  elseif j and not j.done then
    status = "Searching…"
  elseif found.query == b.query then
    sort_found()
    status = string.format("%d folder%s%s.", #found.list, #found.list == 1 and "" or "s",
      found.more and " (first " .. MAX_RESULTS .. ")" or "")
  else
    status = "…"
  end
  ImGui.TextDisabled(ctx, status)
  local items = found.query == b.query and found.list or {}
  list_child("##found", h - ImGui.GetFrameHeightWithSpacing(ctx) - ImGui.GetTextLineHeightWithSpacing(ctx), items,
    true, b.query:match("^%s*$") and "" or (j and not j.done and "Searching…" or "No folder with that name."))
end

local function draw_browse(h)
  -- places
  local pw = 150
  ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, T.c.surface)
  if ImGui.BeginChild(ctx, "##places", pw, h, ImGui.ChildFlags_Borders) then
    for i, p in ipairs(b.places or {}) do
      ImGui.PushID(ctx, i)
      if ImGui.Selectable(ctx, p[1], b.dir == p[2]) then go(p[2]) end
      ImGui.SetItemTooltip(ctx, p[2])
      ImGui.PopID(ctx)
    end
    ImGui.EndChild(ctx)
  end
  ImGui.PopStyleColor(ctx)
  ImGui.SameLine(ctx)
  ImGui.BeginGroup(ctx)
  -- path bar
  local up = b.dir and parent(b.dir)
  ImGui.BeginDisabled(ctx, not up)
  if ImGui.ArrowButton(ctx, "##up", ImGui.Dir_Up) and up then go(up) end
  ImGui.EndDisabled(ctx)
  ImGui.SetItemTooltip(ctx, "Up one folder")
  ImGui.SameLine(ctx)
  local this_label = b.picked[b.dir or ""] and "Untick this folder" or "Tick this folder"
  local tw = ImGui.CalcTextSize(ctx, this_label) + 24
  ImGui.SetNextItemWidth(ctx, -tw)
  local _, txt = ImGui.InputText(ctx, "##path", b.path_input)
  b.path_input = txt
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then go(b.path_input) end
  ImGui.SetItemTooltip(ctx, "Type or paste a path and press Enter")
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, not b.dir or in_library(b.dir or ""))
  if ImGui.Button(ctx, this_label, -1, 0) and b.dir then pick(b.dir) end
  ImGui.EndDisabled(ctx)
  local label = b.dir and count_label(b.dir) or ""
  ImGui.TextDisabled(ctx, string.format("%d subfolder%s · %s here and below", #b.subs, #b.subs == 1 and "" or "s",
    label))
  list_child("##subs", h - ImGui.GetFrameHeightWithSpacing(ctx) - ImGui.GetTextLineHeightWithSpacing(ctx), b.subs,
    false, "No subfolders.")
  ImGui.EndGroup(ctx)
end

local function draw_midi(h)
  local status
  if idx.state == "ready" then
    status = string.format("%d folders on this computer hold MIDI files (the count includes their subfolders).",
      #idx.dirs)
  elseif idx.state == "failed" then
    status = "Couldn't list the MIDI files on this computer."
  else
    status = "Looking for MIDI files…"
  end
  ImGui.TextDisabled(ctx, status)
  list_child("##midi", h - ImGui.GetTextLineHeightWithSpacing(ctx), idx.state == "ready" and idx.dirs or {}, true,
    idx.state == "ready" and "No MIDI files found." or "")
end

local function draw_picked()
  ImGui.SeparatorText(ctx, #b.order == 0 and "Nothing ticked yet" or string.format("To add (%d)", #b.order))
  if #b.order == 0 then
    ImGui.TextDisabled(ctx, "Click a folder to tick it; double-click or Open › to look inside.")
    return
  end
  local ids = D.ids()
  local names = {}
  for i, id in ipairs(ids) do local m = D.get(id) names[i] = m and m.name or id end
  local items = table.concat(names, "\0") .. "\0"
  local remove = nil
  local h = math.min(#b.order, 3) * ImGui.GetFrameHeightWithSpacing(ctx) + 4
  if ImGui.BeginChild(ctx, "##picked", 0, h) then
    for i, path in ipairs(b.order) do
      ImGui.PushID(ctx, i)
      if ImGui.SmallButton(ctx, "×") then remove = path end
      ImGui.SameLine(ctx)
      ImGui.SetNextItemWidth(ctx, 190)
      local cur = 0
      for k, id in ipairs(ids) do if id == b.picked[path] then cur = k - 1 end end
      local ch, ni = ImGui.Combo(ctx, "##map", cur, items)
      if ch then b.picked[path] = ids[ni + 1] end
      ImGui.SetItemTooltip(ctx, "The drum map these grooves were written with (guessed from their notes)")
      ImGui.SameLine(ctx)
      ImGui.AlignTextToFramePadding(ctx)
      ImGui.Text(ctx, elide_left(path, ImGui.GetContentRegionAvail(ctx)))
      ImGui.PopID(ctx)
    end
    ImGui.EndChild(ctx)
  end
  if remove then pick(remove, false) end
end

---------------------------------------------------------------- public
function M.init(imgui, context)
  ImGui, ctx = imgui, context
  clipper = ImGui.CreateListClipper(ctx)
  ImGui.Attach(ctx, clipper)
end

function M.open()
  b.want_open = true
end

function M.is_open()
  return ImGui ~= nil and ImGui.IsPopupOpen(ctx, POPUP)
end

-- Call every frame inside the main window. Returns a message after folders were added, else nil.
function M.draw()
  if b.want_open then
    b.want_open = false
    ImGui.OpenPopup(ctx, POPUP)
    make_places()
    if idx.state ~= "running" then start_index() end -- fresh each time, so new downloads show up
    b.view, b.focus_search = "search", true
  end
  if not ImGui.IsPopupOpen(ctx, POPUP) then return nil end

  -- background work
  poll("midi")
  if idx.state == "running" and jobs.midi and jobs.midi.done then
    if jobs.midi.failed then idx.state = "failed" else build_index() end
  end
  poll("search")
  if jobs.search and jobs.search.done and not jobs.search.handled then
    jobs.search.handled = true
    finish_search()
  end
  if b.query ~= b.query_sent and reaper.time_precise() - b.query_at > 0.25 then
    b.query_sent = b.query
    start_search(b.query)
  end

  local vw, vh = ImGui.Viewport_GetSize(ImGui.GetWindowViewport(ctx))
  ImGui.SetNextWindowSize(ctx, math.min(900, vw - 40), math.min(640, vh - 40), ImGui.Cond_Appearing)
  local result = nil
  local visible, open = ImGui.BeginPopupModal(ctx, POPUP, true)
  if not visible then return nil end
  view_button("search", "Search computer")
  ImGui.SameLine(ctx)
  view_button("browse", "Browse")
  ImGui.SameLine(ctx)
  view_button("midi", "MIDI folders")
  ImGui.Spacing(ctx)
  local footer = ImGui.GetFrameHeightWithSpacing(ctx) * (2 + math.min(#b.order, 3)) +
    ImGui.GetTextLineHeightWithSpacing(ctx) * 2 + 16
  local h = math.max(160, select(2, ImGui.GetContentRegionAvail(ctx)) - footer)
  if b.view == "search" then draw_search(h)
  elseif b.view == "browse" then draw_browse(h)
  else draw_midi(h) end
  if b.msg ~= "" then ImGui.TextColored(ctx, T.c.warn, b.msg) end
  draw_picked()
  ImGui.Spacing(ctx)
  local add_label = #b.order > 0 and string.format("Add %d folder%s", #b.order, #b.order == 1 and "" or "s") or
    "Add folders"
  ImGui.BeginDisabled(ctx, #b.order == 0)
  ImGui.PushStyleColor(ctx, ImGui.Col_Button, T.c.accent_surface)
  if ImGui.Button(ctx, add_label, 160, 0) then
    local added, errs = add_picked()
    result = added > 0 and string.format("Added %d folder%s; scanning…", added, added == 1 and "" or "s") or
      (errs[1] or "")
    if #errs > 0 then result = result .. " " .. errs[1] end
    ImGui.CloseCurrentPopup(ctx)
  end
  ImGui.PopStyleColor(ctx)
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Cancel", 100, 0) or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then
    ImGui.CloseCurrentPopup(ctx)
  end
  if not Pf.is_mac then
    ImGui.SameLine(ctx)
    ImGui.TextDisabled(ctx, "Searching every drive can take a minute.")
  else
    ImGui.SameLine(ctx)
    ImGui.TextDisabled(ctx, "Search uses Spotlight; folders Spotlight skips can be found with Browse.")
  end
  if not open then ImGui.CloseCurrentPopup(ctx) end
  ImGui.EndPopup(ctx)
  return result
end

-- For tests.
M._test = { b = b, found = found, idx = idx, jobs = jobs, go = go, pick = pick, skip = skip, parent = parent }

-- Remove leftover result files (at exit).
function M.shutdown()
  for name, j in pairs(jobs) do
    if j.out then os.remove(j.out) os.remove(j.out .. ".part") end
    os.remove(tmp(name .. ".sh"))
    os.remove(tmp(name .. ".bat"))
  end
end

return M
