-- TapGroove: the window. Tabs: "Tap & Find" (kit, step grid, results), "Library", "Settings".

local C = require("config")
local D = require("drummaps")
local P = require("pattern")
local Tap = require("tap")
local Tempo = require("tempo")
local Q = require("quantize")
local Match = require("match")
local Lib = require("library")
local Ins = require("insert")
local Pv = require("preview")
local Kit = require("kit")
local remap = require("remap")
local timing = require("timing")
local Pf = require("platform")

local M = {}
local ImGui, ctx

local st = {
  analysis = nil,     -- { bpm, num, den, bars, pattern, grid, mode, edited }
  bpm_mult = 1,
  results = {},
  sel = 0,
  search = nil,       -- coroutine
  searched = false,
  msg = "",
  track = nil,        -- the drum track (follows REAPER's selected track)
  map = "gm",         -- its map id
  map_how = nil,      -- "track" (set by hand), "fx" (detected) or nil
  folder_input = "",
  drag = nil,         -- result index being dragged out of the window
  prev_head = nil,    -- preview playhead last frame (pad flashes)
  lookup = {},        -- note -> articulation of what is previewing
  map_edit = "sd2",   -- map shown in Settings
}

local GRID_ITEMS = { "auto", "1/8", "1/16", "1/16T", "1/32" }
local BARS_ITEMS = { 0, 1, 2, 4 }
local LANES = P.LANES

local function combo_items(list, fmt)
  local t = {}
  for i, v in ipairs(list) do t[i] = fmt and fmt(v) or tostring(v) end
  return table.concat(t, "\0") .. "\0"
end

local function index_of(list, v)
  for i, x in ipairs(list) do if x == v then return i end end
  return 1
end

local function map_name(id)
  local m = D.get(id or "")
  return m and m.name or tostring(id)
end

local function track_name(tr)
  if not tr or not reaper.ValidatePtr(tr, "MediaTrack*") then return "(none)" end
  local _, name = reaper.GetTrackName(tr)
  return name
end

local function load_overrides()
  local ov = C.get_json("map_overrides", {})
  D.overrides = type(ov) == "table" and ov or {}
  D.forget()
end

---------------------------------------------------------------- analysis
local function bar_qn(a) return a.num * 4 / a.den end

local function analyse()
  local taps = Tap.taps
  if #taps == 0 then
    st.analysis = nil
    return
  end
  local mode = C.get("tempo_mode")
  local cur = reaper.GetCursorPosition()
  local bpm, num, den = timing.tempo_at(cur)
  local qtaps
  local all_qn = true
  for _, tp in ipairs(taps) do if not tp.qn then all_qn = false end end
  local midi = false
  for _, tp in ipairs(taps) do if tp.src == "midi" then midi = true end end

  if mode == "project" and all_qn then
    -- tapped along with the playing project: straight onto its grid, from the bar of the first kick
    local first = math.huge
    for _, tp in ipairs(taps) do if tp.lane == "kick" and tp.qn < first then first = tp.qn end end
    if first == math.huge then for _, tp in ipairs(taps) do first = math.min(first, tp.qn) end end
    local _, bar_start = reaper.TimeMap_QNToMeasures(0, first)
    bpm, num, den = timing.tempo_at(reaper.TimeMap2_QNToTime(0, bar_start))
    qtaps = {}
    for i, tp in ipairs(taps) do qtaps[i] = { qn = tp.qn - bar_start, lane = tp.lane } end
  elseif mode == "project" then
    local t0 = Tempo.anchor(taps)
    qtaps = Tempo.to_qn(taps, t0, bpm)
  else
    if #taps < 3 then
      st.analysis = nil
      return
    end
    local r = Tempo.detect(taps, { sigma = midi and 0.012 or 0.025, beats_per_bar = num * 4 / den })
    if not r then st.analysis = nil return end
    bpm = r.bpm * st.bpm_mult
    qtaps = Tempo.to_qn(taps, r.t0, bpm)
  end
  local max_qn = 0
  for _, tp in ipairs(qtaps) do if tp.qn > max_qn then max_qn = tp.qn end end
  local bars = C.get("bars")
  if bars == 0 then bars = Tempo.bars_qn(max_qn, num * 4 / den) end
  local p, grid = Q.build(qtaps, { grid = C.get("grid"), strength = C.get("strength"), bars = bars, num = num,
    den = den })
  st.analysis = { bpm = bpm, num = num, den = den, bars = bars, pattern = p, grid = grid, mode = mode,
    midi = midi, edited = false }
end

---------------------------------------------------------------- drum track + preview
local function update_track()
  local tr = reaper.GetSelectedTrack(0, 0)
  if tr ~= st.track then
    st.track = tr
    if tr and Pv.find(tr) >= 0 then Pv.set_track(tr) end
  end
  if st.track and reaper.ValidatePtr(st.track, "MediaTrack*") then
    local id, how = remap.for_track(st.track)
    st.map, st.map_how = id or "gm", how
  else
    st.track, st.map, st.map_how = nil, "gm", nil
  end
end

local function preview_ok()
  if Pv.ready() then return true end
  if st.track and Pv.find(st.track) >= 0 then
    Pv.set_track(st.track)
    return true
  end
  st.msg = "To hear grooves, select your drum track and click “Add preview player”."
  return false
end

local function preview_map()
  if Pv.track and Pv.track ~= st.track then
    local id = remap.for_track(Pv.track)
    return id or "gm"
  end
  return st.map
end

local function play_notes(notes, len, key)
  local a = st.analysis
  local bpm = a and a.bpm or reaper.Master_GetTempo()
  Pv.play(notes, len, bpm, C.get("channel"), C.get("sync_transport"), key)
  st.lookup = D.source_lookup(D.get(preview_map()) or D.get("gm"))
  st.prev_head = nil
end

local function preview_tapped()
  local a = st.analysis
  if not a or P.count(a.pattern) == 0 then st.msg = "Tap a beat first." return end
  if not preview_ok() then return end
  if Pv.playing and Pv.key == "__tap" then Pv.stop() return end
  play_notes(Ins.pattern_notes(a.pattern, preview_map()), a.bars * bar_qn(a), "__tap")
end

local function result_notes(r, map_id)
  local a = st.analysis
  local notes, len, src = Lib.window_notes(r.rec, r.start_bar, a and a.bars or 1)
  if not notes then return nil, len end
  local out, unknown = Ins.remap(notes, src, map_id)
  return out, len, unknown
end

local function preview_result(i, toggle)
  local r = st.results[i]
  if not r then return end
  st.sel = i
  if toggle and Pv.playing and Pv.key == r.rec.path then Pv.stop() return end
  if not preview_ok() then return end
  local notes, len = result_notes(r, preview_map())
  if not notes then st.msg = len return end
  play_notes(notes, len, r.rec.path)
end

-- flash the kit's pads as the preview playhead passes notes
local function flash_preview()
  local head = Pv.playhead()
  if not head then st.prev_head = nil return end
  local prev = st.prev_head
  st.prev_head = head
  if not prev or head == prev then return end
  for _, n in ipairs(Pv.notes) do
    local q = n[1]
    local passed
    if head >= prev then passed = q > prev and q <= head
    else passed = q > prev or q <= head end -- wrapped around the loop
    if passed then Kit.hit(Kit.pad_for_note(st.lookup, n[2])) end
  end
end

---------------------------------------------------------------- insert
local function insert_result(i, track, t, repeats)
  local r = st.results[i]
  if not r then return end
  if not track then st.msg = "Select the drum track first." return end
  local map_id = remap.for_track(track) or "gm"
  local notes, len, unknown = result_notes(r, map_id)
  if not notes then st.msg = len return end
  Ins.insert(track, t, notes, len, r.rec.name, C.get("channel") - 1, repeats)
  st.msg = string.format("Inserted “%s” on %s (%s map)%s.", r.rec.name, track_name(track), map_name(map_id),
    unknown > 0 and string.format(", %d notes not in the library's map kept as they were", unknown) or "")
end

local function fill_time_selection(i)
  local ts, te = reaper.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  if te <= ts then st.msg = "Make a time selection first." return end
  local a = st.analysis
  local len = (a and a.bars or 1) * (a and bar_qn(a) or 4)
  local qn_len = reaper.TimeMap2_timeToQN(0, te) - reaper.TimeMap2_timeToQN(0, ts)
  insert_result(i, st.track, ts, math.max(1, math.floor(qn_len / len + 0.5)))
end

---------------------------------------------------------------- search
local function start_search(query, bpm)
  if #Lib.records == 0 then
    st.msg = "The library is empty: add a groove folder in the Library tab."
    return
  end
  local tr = C.get("tempo_range")
  local opts = {
    bpm = bpm, use_hat = C.get("use_hat"), exclude_fills = C.get("exclude_fills"),
    tempo_range = (tr and tr > 0) and tr / 100 or nil,
    yield = function() coroutine.yield() end,
  }
  st.search = coroutine.create(function() return Match.search(query, Lib.records, opts) end)
  st.msg = "Searching…"
end

local function find()
  local a = st.analysis
  if not a or P.count(a.pattern, "kick") + P.count(a.pattern, "snare") == 0 then
    st.msg = "Tap a kick and snare beat first."
    return
  end
  start_search(a.pattern, a.bpm)
end

local function tick_search()
  if not st.search then return end
  local t_end = reaper.time_precise() + 0.03
  repeat
    local ok, res = coroutine.resume(st.search)
    if not ok then
      st.search, st.msg = nil, "Search failed: " .. tostring(res)
      return
    end
    if coroutine.status(st.search) == "dead" then
      st.search, st.results, st.sel, st.searched = nil, res or {}, 0, true
      st.msg = (#st.results > 0) and string.format("%d matches. Click to hear, double-click or drag to insert.",
        #st.results) or "No matches (try other filters)."
      return
    end
  until reaper.time_precise() > t_end
end

local function find_similar_item()
  local q, bpm, num, den, bars = Ins.item_query(st.map)
  if not q then st.msg = bpm return end
  local p = Q.build(q, { grid = "1/32", strength = 1, bars = bars, num = num, den = den })
  st.analysis = { bpm = bpm, num = num, den = den, bars = bars, pattern = p, grid = "1/32", mode = "item",
    edited = true }
  start_search(p, bpm)
end

---------------------------------------------------------------- keys
local function key(k) return ImGui.IsKeyPressed(ctx, k, false) end

local function handle_keys()
  if ImGui.IsAnyItemActive(ctx) or Tap.learn then return end
  if key(ImGui.Key_Backspace) or key(ImGui.Key_Delete) then
    Tap.clear()
    st.bpm_mult = 1
  end
  if key(ImGui.Key_Enter) or key(ImGui.Key_KeypadEnter) then find() end
  if key(ImGui.Key_Space) then
    if reaper.GetPlayState() & 1 == 1 then reaper.OnStopButton() else reaper.OnPlayButton() end
  end
  if key(ImGui.Key_Escape) then Pv.stop() end
  if #st.results > 0 then
    if key(ImGui.Key_DownArrow) then
      preview_result(math.min(#st.results, st.sel + 1))
      st.scroll = true
    elseif key(ImGui.Key_UpArrow) then
      preview_result(math.max(1, st.sel - 1))
      st.scroll = true
    end
  end
end

---------------------------------------------------------------- drawing: tap & find
local function draw_controls()
  local a = st.analysis
  local mode = C.get("tempo_mode")
  ImGui.SetNextItemWidth(ctx, 150)
  local ch, mi = ImGui.Combo(ctx, "##mode", mode == "project" and 1 or 0, "Detect tempo\0Project tempo\0")
  if ch then
    C.set("tempo_mode", mi == 1 and "project" or "detect")
    st.bpm_mult = 1
    analyse()
  end
  ImGui.SameLine(ctx)
  if a then
    ImGui.Text(ctx, string.format("%.1f BPM", a.bpm))
  else
    ImGui.TextDisabled(ctx, "--- BPM")
  end
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, not a or mode == "project")
  if ImGui.Button(ctx, "x2") then st.bpm_mult = st.bpm_mult * 2 analyse() end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "/2") then st.bpm_mult = st.bpm_mult / 2 analyse() end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Set project tempo") and a then
    local bpm = math.floor(a.bpm * 100 + 0.5) / 100
    if reaper.CountTempoTimeSigMarkers(0) == 0 then
      reaper.SetCurrentBPM(0, bpm, true)
    else
      reaper.Undo_BeginBlock()
      reaper.SetTempoTimeSigMarker(0, -1, reaper.GetCursorPosition(), -1, -1, bpm, 0, 0, false)
      reaper.UpdateTimeline()
      reaper.Undo_EndBlock("TapGroove: set tempo", -1)
    end
    st.msg = string.format("Project tempo set to %.2f BPM.", bpm)
  end
  ImGui.EndDisabled(ctx)

  ImGui.SameLine(ctx, 0, 20)
  ImGui.SetNextItemWidth(ctx, 80)
  local gi = index_of(GRID_ITEMS, C.get("grid")) - 1
  local cg, ng = ImGui.Combo(ctx, "Grid", gi, combo_items(GRID_ITEMS))
  if cg then C.set("grid", GRID_ITEMS[ng + 1]) analyse() end
  if a and C.get("grid") == "auto" then
    ImGui.SameLine(ctx)
    ImGui.TextDisabled(ctx, a.grid)
  end
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 70)
  local bi = index_of(BARS_ITEMS, C.get("bars")) - 1
  local cb, nb = ImGui.Combo(ctx, "Bars", bi, combo_items(BARS_ITEMS, function(v)
    return v == 0 and "auto" or tostring(v)
  end))
  if cb then C.set("bars", BARS_ITEMS[nb + 1]) analyse() end
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 90)
  local cs, ns = ImGui.SliderDouble(ctx, "Strength", C.get("strength") * 100, 0, 100, "%.0f%%")
  if cs then C.set("strength", ns / 100) analyse() end

  if ImGui.Button(ctx, "Clear taps") then Tap.clear() st.bpm_mult = 1 end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, (Pv.playing and Pv.key == "__tap") and "Stop my beat" or "Play my beat") then
    preview_tapped()
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Find grooves") then find() end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Find similar to selected item") then find_similar_item() end
end

local CELL_COL = { kick = 0xE8833AFF, snare = 0x4AA8FFFF, hat = 0x9BD17AFF }

local function draw_step_grid(w, h)
  local a = st.analysis
  local dl = ImGui.GetWindowDrawList(ctx)
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  local label_w = 52
  local p = a and a.pattern or P.new(1, 4, 4)
  local g = Q.GRID_STEPS[a and a.grid or "1/16"] or 6
  local len = P.length(p)
  local cells = len // g
  local cw = (w - label_w) / math.max(1, cells)
  local rh = math.min(28, (h - 4) / 3)
  ImGui.InvisibleButton(ctx, "##steps", w, rh * 3)
  local clicked = ImGui.IsItemClicked(ctx, 0)
  local mx, my = ImGui.GetMousePos(ctx)
  local bar = P.bar_steps(p.num, p.den)
  for li, lane in ipairs(LANES) do
    local y = y0 + (li - 1) * rh
    ImGui.DrawList_AddText(dl, x0, y + rh / 2 - 7, 0xCDD2D7FF, lane == "hat" and "Hat" or P.LANE_LABEL[lane])
    for c = 0, cells - 1 do
      local x = x0 + label_w + c * cw
      local step = c * g
      local beat = step % P.STEPS_PER_QN == 0
      local bg = (step % bar == 0) and 0x3A3F46FF or (beat and 0x2A2E35FF or 0x1E2127FF)
      ImGui.DrawList_AddRectFilled(dl, x + 1, y + 1, x + cw - 1, y + rh - 1, bg, 2)
      if clicked and mx >= x and mx < x + cw and my >= y and my < y + rh and a then
        P.toggle(a.pattern, lane, step)
        a.edited = true
      end
    end
    for _, s in ipairs(p.lanes[lane]) do
      local x = x0 + label_w + s / g * cw
      ImGui.DrawList_AddRectFilled(dl, x + 2, y + 3, x + math.max(cw, 6) - 2, y + rh - 3, CELL_COL[lane], 3)
    end
  end
  -- playhead of "Play my beat"
  local head = Pv.playing and Pv.key == "__tap" and Pv.playhead()
  if head and a then
    local x = x0 + label_w + head * P.STEPS_PER_QN / g * cw
    ImGui.DrawList_AddLine(dl, x, y0, x, y0 + rh * 3, 0xFFD24AFF, 2)
  end
end

local function draw_track_line()
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.Text(ctx, "Drum track: " .. track_name(st.track))
  if not st.track then
    ImGui.SameLine(ctx)
    ImGui.TextDisabled(ctx, "(select it in REAPER)")
    return
  end
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 170)
  local ids = D.ids()
  local cur = index_of(ids, st.map) - 1
  local changed, ni = ImGui.Combo(ctx, "Map", cur, combo_items(ids, map_name))
  if changed then
    remap.set_track_map(st.track, ids[ni + 1])
    update_track()
  end
  ImGui.SameLine(ctx)
  local m = D.get(st.map)
  if st.map_how == "fx" then ImGui.TextDisabled(ctx, "(detected)")
  elseif st.map_how == "track" then ImGui.TextDisabled(ctx, "(set for this track)")
  else ImGui.TextDisabled(ctx, "(no drum plugin recognised: General MIDI)") end
  if m and m.verified == false then
    ImGui.SameLine(ctx)
    ImGui.TextColored(ctx, 0xFFB04AFF, "map not verified")
    ImGui.SetItemTooltip(ctx, "This map's note numbers come from a third-party list. Check them (click the kit's pads to hear each one) and correct them in Settings > Drum maps.")
  end
  ImGui.SameLine(ctx, 0, 20)
  if Pv.find(st.track) < 0 then
    if ImGui.Button(ctx, "Add preview player") then
      local fx = Pv.attach(st.track)
      if fx >= 0 then
        Pv.set_track(st.track)
        st.msg = "Preview player added first in the track's FX chain."
      else
        st.msg = "Couldn't add the TapGroove Player JSFX: is it in Effects/TapGroove/?"
      end
    end
  elseif Pv.track ~= st.track then
    if ImGui.Button(ctx, "Preview on this track") then Pv.set_track(st.track) end
  else
    ImGui.TextColored(ctx, Pv.alive() and 0x9BD17AFF or 0xFFB04AFF,
      Pv.alive() and "preview ready" or "preview player not running")
  end
end

local function draw_results(h)
  local flags = ImGui.TableFlags_RowBg | ImGui.TableFlags_BordersInnerV | ImGui.TableFlags_ScrollY |
      ImGui.TableFlags_Resizable
  if not ImGui.BeginTable(ctx, "results", 5, flags, 0, h) then return end
  ImGui.TableSetupScrollFreeze(ctx, 0, 1)
  ImGui.TableSetupColumn(ctx, "Match", ImGui.TableColumnFlags_WidthFixed, 55)
  ImGui.TableSetupColumn(ctx, "Groove", ImGui.TableColumnFlags_WidthStretch, 3)
  ImGui.TableSetupColumn(ctx, "Library", ImGui.TableColumnFlags_WidthStretch, 2)
  ImGui.TableSetupColumn(ctx, "BPM", ImGui.TableColumnFlags_WidthFixed, 50)
  ImGui.TableSetupColumn(ctx, "Notes", ImGui.TableColumnFlags_WidthFixed, 110)
  ImGui.TableHeadersRow(ctx)
  for i, r in ipairs(st.results) do
    ImGui.TableNextRow(ctx)
    ImGui.TableNextColumn(ctx)
    local playing = Pv.playing and Pv.key == r.rec.path
    local label = string.format("%s%3.0f%%##r%d", playing and "> " or "", r.score * 100, i)
    if ImGui.Selectable(ctx, label, st.sel == i,
        ImGui.SelectableFlags_SpanAllColumns | ImGui.SelectableFlags_AllowDoubleClick) then
      if ImGui.IsMouseDoubleClicked(ctx, 0) then
        insert_result(i, st.track, reaper.GetCursorPosition())
      else
        preview_result(i, true)
      end
    end
    if st.scroll and st.sel == i then
      ImGui.SetScrollHereY(ctx, 0.5)
      st.scroll = false
    end
    if ImGui.BeginDragDropSource(ctx) then
      ImGui.SetDragDropPayload(ctx, "TAPGROOVE", tostring(i))
      ImGui.Text(ctx, "Drop on a track: " .. r.rec.name)
      ImGui.EndDragDropSource(ctx)
      st.drag = i
    end
    ImGui.TableNextColumn(ctx)
    ImGui.Text(ctx, r.rec.name)
    ImGui.TableNextColumn(ctx)
    local rel = r.rec.folder and r.rec.path:sub(#r.rec.folder + 2) or r.rec.path
    ImGui.TextDisabled(ctx, Pf.basename(r.rec.folder or "") .. "/" .. (Pf.dirname(rel) ~= "." and Pf.dirname(rel) or ""))
    ImGui.TableNextColumn(ctx)
    ImGui.Text(ctx, r.rec.bpm and string.format("%.0f", r.rec.bpm) or "?")
    ImGui.TableNextColumn(ctx)
    local note = r.label
    if r.start_bar > 0 then note = (note ~= "" and note .. ", " or "") .. "bar " .. (r.start_bar + 1) end
    ImGui.TextDisabled(ctx, note)
  end
  ImGui.EndTable(ctx)
end

-- A drag from the results list ends: insert where it was dropped (if over a track in the arrange view).
local function finish_drag()
  if not st.drag or ImGui.IsMouseDown(ctx, 0) then return end
  local i = st.drag
  st.drag = nil
  local track, t = Ins.drop_target()
  if not track then
    if not ImGui.IsWindowHovered(ctx, ImGui.HoveredFlags_RootAndChildWindows) then st.msg = t end
    return
  end
  insert_result(i, track, t)
end

local function draw_tap_tab()
  draw_controls()
  local avail_w, avail_h = ImGui.GetContentRegionAvail(ctx)
  local top_h = math.max(180, avail_h * 0.42)
  local kit_w = math.min(avail_w * 0.45, top_h * Kit.CANVAS_W / Kit.CANVAS_H)
  local pad = Kit.draw(ctx, kit_w, top_h)
  if pad then
    local lane = Kit.PADS[pad].lane
    if lane then Tap.tap(lane) end
    Kit.hit(pad)
    if preview_ok() then
      local note = D.target_note(D.get(preview_map()) or D.get("gm"), Kit.pad_art(pad))
      if note then Pv.audition(note, 100, C.get("channel")) end
    end
  end
  ImGui.SameLine(ctx)
  ImGui.BeginGroup(ctx)
  local gw = avail_w - kit_w - 10
  draw_step_grid(gw, 90)
  local a = st.analysis
  local kk, sk, hk = Tap.key_names("kick"), Tap.key_names("snare"), Tap.key_names("hat")
  ImGui.TextWrapped(ctx, string.format(
    "Tap with the keys: kick %s, snare %s, hi-hat %s — or with MIDI pads / e-drums, or click the kit. " ..
    "Backspace clears, Enter finds grooves, Space plays/stops, Up/Down arrows step through results, Esc stops preview.",
    table.concat(kk, "/"), table.concat(sk, "/"), table.concat(hk, "/")))
  if a then
    ImGui.TextDisabled(ctx, string.format("%d taps · %d/%d · %d bar%s · grid %s%s", #Tap.taps, a.num, a.den,
      a.bars, a.bars > 1 and "s" or "", a.grid, a.edited and " · edited" or ""))
  elseif #Tap.taps > 0 then
    ImGui.TextDisabled(ctx, "Keep tapping (at least 3 taps)…")
  end
  if not a or not a.midi then
    ImGui.TextDisabled(ctx, "Keyboard taps are accurate to about one screen frame; pads are exact.")
  end
  ImGui.EndGroup(ctx)

  ImGui.Separator(ctx)
  draw_track_line()
  local ch1, v1 = ImGui.Checkbox(ctx, "Match hi-hat", C.get("use_hat"))
  if ch1 then C.set("use_hat", v1) end
  ImGui.SameLine(ctx)
  local ch2, v2 = ImGui.Checkbox(ctx, "Skip fills", C.get("exclude_fills"))
  if ch2 then C.set("exclude_fills", v2) end
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 140)
  local tr = C.get("tempo_range")
  local ch3, v3 = ImGui.SliderInt(ctx, "Tempo range", tr, 0, 50, tr == 0 and "any" or "+/-%d%%")
  if ch3 then C.set("tempo_range", v3) end
  ImGui.SameLine(ctx, 0, 20)
  ImGui.BeginDisabled(ctx, st.sel == 0)
  if ImGui.Button(ctx, "Insert at edit cursor") then insert_result(st.sel, st.track, reaper.GetCursorPosition()) end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Fill time selection") then fill_time_selection(st.sel) end
  ImGui.EndDisabled(ctx)

  local _, rest = ImGui.GetContentRegionAvail(ctx)
  draw_results(rest - ImGui.GetTextLineHeightWithSpacing(ctx) - 4)
  ImGui.TextDisabled(ctx, st.msg)
end

---------------------------------------------------------------- drawing: library
local function draw_library_tab()
  ImGui.TextWrapped(ctx, "Folders of .mid groove files (subfolders included). Pick the drum map each folder " ..
    "was written with, so its kick and snare are recognised and remapped to your drum plugin.")
  ImGui.SetNextItemWidth(ctx, -160)
  local _, txt = ImGui.InputText(ctx, "##folder", st.folder_input)
  st.folder_input = txt
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Add folder") then
    local ok, err = Lib.add_folder(st.folder_input)
    if ok then
      st.folder_input = ""
      Lib.start_scan()
    else
      st.msg = err
    end
  end
  ImGui.TextDisabled(ctx, "Paste the folder's full path (in Finder: right-click the folder, hold Option, " ..
    "“Copy … as Pathname”).")
  local ids = D.ids()
  local remove = nil
  if #Lib.folders > 0 and ImGui.BeginTable(ctx, "folders", 4, ImGui.TableFlags_RowBg | ImGui.TableFlags_BordersInnerV) then
    ImGui.TableSetupColumn(ctx, "Folder", ImGui.TableColumnFlags_WidthStretch)
    ImGui.TableSetupColumn(ctx, "Map", ImGui.TableColumnFlags_WidthFixed, 180)
    ImGui.TableSetupColumn(ctx, "Grooves", ImGui.TableColumnFlags_WidthFixed, 70)
    ImGui.TableSetupColumn(ctx, "", ImGui.TableColumnFlags_WidthFixed, 70)
    ImGui.TableHeadersRow(ctx)
    for i, f in ipairs(Lib.folders) do
      ImGui.PushID(ctx, "f" .. i)
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      ImGui.Text(ctx, f.path)
      ImGui.TableNextColumn(ctx)
      ImGui.SetNextItemWidth(ctx, -1)
      local ch, ni = ImGui.Combo(ctx, "##map", index_of(ids, f.map) - 1, combo_items(ids, map_name))
      if ch then
        Lib.set_folder_map(i, ids[ni + 1])
        st.msg = "Map changed: click Rescan."
      end
      ImGui.TableNextColumn(ctx)
      ImGui.Text(ctx, tostring(Lib.count(f.path)))
      ImGui.TableNextColumn(ctx)
      if ImGui.SmallButton(ctx, "Remove") then remove = i end
      ImGui.PopID(ctx)
    end
    ImGui.EndTable(ctx)
  end
  if remove then Lib.remove_folder(remove) end
  local scanning = Lib.scan and not Lib.scan.done
  ImGui.BeginDisabled(ctx, scanning or #Lib.folders == 0)
  if ImGui.Button(ctx, "Rescan") then Lib.start_scan() end
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx)
  if Lib.scan then
    if scanning and Lib.scan.total > 0 then
      ImGui.ProgressBar(ctx, Lib.scan.files / Lib.scan.total, 300, 0, Lib.scan.status)
    else
      ImGui.TextDisabled(ctx, Lib.scan.status)
    end
  else
    ImGui.TextDisabled(ctx, string.format("%d grooves indexed.", #Lib.records))
  end
  ImGui.TextDisabled(ctx, st.msg)
end

---------------------------------------------------------------- drawing: settings
local function lane_row(kind, lane)
  local key = (kind == "key" and "keys_" or "midi_") .. lane
  ImGui.PushID(ctx, key)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.Text(ctx, P.LANE_LABEL[lane])
  ImGui.SameLine(ctx, 120)
  ImGui.SetNextItemWidth(ctx, 180)
  local ch, v = ImGui.InputText(ctx, "##v", C.get(key))
  if ch then
    C.set(key, v)
    Tap.reload()
  end
  ImGui.SameLine(ctx)
  local learning = Tap.learn and Tap.learn.kind == kind and Tap.learn.lane == lane
  if ImGui.Button(ctx, learning and (kind == "key" and "Press a key…" or "Hit a pad…") or "Learn") then
    Tap.learn = (not learning) and { kind = kind, lane = lane } or nil
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Default") then
    C.set(key, C.defaults[key])
    Tap.reload()
  end
  ImGui.PopID(ctx)
end

local function draw_maps()
  local ids = D.ids()
  ImGui.SetNextItemWidth(ctx, 200)
  local ch, ni = ImGui.Combo(ctx, "Map to edit", index_of(ids, st.map_edit) - 1, combo_items(ids, map_name))
  if ch then st.map_edit = ids[ni + 1] end
  local m = D.get(st.map_edit)
  if not m then return end
  if m.verified == false then
    ImGui.TextColored(ctx, 0xFFB04AFF, "Not verified: compare with the plugin's own mapping page, and check by ear " ..
      "with the kit's pads (click a pad in Tap & Find).")
  end
  ImGui.TextDisabled(ctx, "MIDI notes per articulation, comma-separated; the first is the one written. Empty = use " ..
    "the fallback (e.g. rimshot → snare).")
  local ov = D.overrides[st.map_edit] or {}
  local changed = false
  if ImGui.BeginTable(ctx, "maptable", 2, ImGui.TableFlags_RowBg) then
    ImGui.TableSetupColumn(ctx, "Articulation", ImGui.TableColumnFlags_WidthFixed, 160)
    ImGui.TableSetupColumn(ctx, "Notes", ImGui.TableColumnFlags_WidthStretch)
    for _, art in ipairs(D.ARTICULATIONS) do
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      ImGui.Text(ctx, art[2])
      ImGui.TableNextColumn(ctx)
      local list = m.notes[art[1]] or {}
      local t = {}
      for i, n in ipairs(list) do t[i] = tostring(n) end
      ImGui.SetNextItemWidth(ctx, 160)
      local c, v = ImGui.InputText(ctx, "##" .. art[1], table.concat(t, ","))
      if c then
        local nl = {}
        for n in v:gmatch("%d+") do
          local x = tonumber(n)
          if x and x >= 0 and x <= 127 then nl[#nl + 1] = x end
        end
        ov[art[1]] = nl
        changed = true
      end
    end
    ImGui.EndTable(ctx)
  end
  if changed then
    D.overrides[st.map_edit] = ov
    C.set_json("map_overrides", D.overrides)
    D.forget()
    update_track()
  end
  if D.overrides[st.map_edit] and ImGui.Button(ctx, "Reset this map to its built-in notes") then
    D.overrides[st.map_edit] = nil
    C.set_json("map_overrides", D.overrides)
    D.forget()
    update_track()
  end
end

local function draw_settings_tab()
  ImGui.SeparatorText(ctx, "Computer keyboard (key names, e.g. F, D, Semicolon)")
  for _, lane in ipairs(LANES) do lane_row("key", lane) end
  ImGui.SeparatorText(ctx, "MIDI pads / e-drums (note numbers)")
  if not Tap.midi_available() then
    ImGui.TextColored(ctx, 0xFFB04AFF, "This REAPER version has no MIDI input history (MIDI_GetRecentInputEvent).")
  end
  ImGui.TextDisabled(ctx, "The pad's MIDI input must be enabled in REAPER > Settings > MIDI > MIDI Inputs. No track arming needed.")
  for _, lane in ipairs(LANES) do lane_row("midi", lane) end
  ImGui.SeparatorText(ctx, "Preview and insert")
  ImGui.SetNextItemWidth(ctx, 150)
  local c1, v1 = ImGui.SliderInt(ctx, "MIDI channel", C.get("channel"), 1, 16)
  if c1 then C.set("channel", v1) end
  local c2, v2 = ImGui.Checkbox(ctx, "Preview follows the transport while it plays", C.get("sync_transport"))
  if c2 then C.set("sync_transport", v2) end
  ImGui.SeparatorText(ctx, "Drum maps")
  draw_maps()
end

---------------------------------------------------------------- main
function M.init(imgui, script_dir)
  ImGui = imgui
  ctx = ImGui.CreateContext("TapGroove")
  load_overrides()
  Tap.init(ImGui)
  Pv.init()
  Kit.init(ImGui, script_dir, ctx)
  Lib.load()
  update_track()
end

function M.shutdown()
  Pv.shutdown()
end

-- One frame. Returns false when the window was closed.
function M.frame()
  update_track()
  Tap.poll_midi()
  if Tap.changed then
    Tap.changed = false
    analyse()
  end
  -- flash pads for taps (from keys, pads or the mouse)
  for lane, t in pairs(Tap.last_hit) do
    if t then
      Kit.hit(Kit.LANE_PAD[lane])
      Tap.last_hit[lane] = nil
    end
  end
  flash_preview()
  Lib.tick(0.02)
  tick_search()

  ImGui.SetNextWindowSize(ctx, 1100, 760, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, "TapGroove", true)
  if visible then
    Tap.poll_keys(ctx)
    handle_keys()
    if ImGui.BeginTabBar(ctx, "tabs") then
      if ImGui.BeginTabItem(ctx, "Tap & Find") then
        draw_tap_tab()
        ImGui.EndTabItem(ctx)
      end
      if ImGui.BeginTabItem(ctx, "Library") then
        draw_library_tab()
        ImGui.EndTabItem(ctx)
      end
      if ImGui.BeginTabItem(ctx, "Settings") then
        draw_settings_tab()
        ImGui.EndTabItem(ctx)
      end
      ImGui.EndTabBar(ctx)
    end
    finish_drag()
    ImGui.End(ctx)
  end
  return open
end

return M
