-- TapGroove: the window. Tabs: "Finder" (draw or tap a beat on the step grid, find the grooves most like it, hear
-- them through the drum track's plugin, put them on a track), "Library" (groove folders) and "Settings".

local C = require("config")
local D = require("drummaps")
local P = require("pattern")
local B = require("beat")
local Tap = require("tap")
local Tempo = require("tempo")
local Q = require("quantize")
local Match = require("match")
local Filter = require("filter")
local Lib = require("library")
local Ins = require("insert")
local Pv = require("preview")
local remap = require("remap")
local timing = require("timing")
local Pf = require("platform")
local T = require("theme")
local Browser = require("browser")

local M = {}
local ImGui, ctx, font_bold, clipper

local BEAT_KEY = "__beat"   -- Pv.key while the beat loops
local LANE_ART = { kick = "kick", snare = "snare", hat = "hh_closed" }
local LANE_NAME = { kick = "Kick", snare = "Snare", hat = "Hi-Hat" }
local TAKE_GAP = 3.0        -- seconds without a tap: the next free tap starts a new beat
local ROW_H, CELL_GAP, CELL_MAX, CELL_MIN = 40, 4, 40, 14
local LABEL_W, MS_W = 96, 60
local THUMB_W, THUMB_H, ITEM_H = 230, 34, 52
local TEMPO_RANGES = { 0, 5, 10, 15, 20, 30 }
local GRID_ITEMS = { "auto", "1/8", "1/16", "1/16T", "1/32" }

local st = {
  beat = nil,          -- beat.lua: what the grid shows
  mute = {}, solo = {}, -- lane -> true
  take = nil,          -- a burst of free taps becoming the beat: { base, taps, lanes, last, mult, info, how }
  paint = nil,         -- drawing with the mouse: { on = adding or erasing, last = cell id }
  overdub_undo = false, -- undo point made for taps added while the beat plays
  dirty = false, saved_at = 0,
  results = {}, shown = {}, sel = nil, scroll = false, filter = "",
  search = nil, search_progress = 0, searched = false, query_bars = 1,
  msg = "",
  track = nil, map = "gm", map_how = nil, -- the drum track (REAPER's selected track) and its map
  drag = nil,          -- dragged out of the window: "beat" or a result
  flash = {},          -- lane -> 0..1, the lane name lights up on hits
  prev_head = nil, lookup = {}, playing_from = 0,
  elide = {}, elide_n = 0,
  map_edit = "sd2",
  tab_select = nil,
  fs = 13,             -- font size
}

---------------------------------------------------------------- small helpers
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

local function plural(n, word) return string.format("%d %s%s", n, word, n == 1 and "" or "s") end

local function text_w(s) return (ImGui.CalcTextSize(ctx, s)) end
local function frame_pad_x() return (ImGui.GetStyleVar(ctx, ImGui.StyleVar_FramePadding)) end
local function spacing_x() return (ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)) end
local function button_w(label) return text_w((label:gsub("##.*$", ""))) + 2 * frame_pad_x() end
local function checkbox_w(label)
  return ImGui.GetFrameHeight(ctx) + (ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemInnerSpacing)) + text_w(label)
end

-- On the current line, move right so that items `w` pixels wide end at the window's right edge.
local function align_right(w)
  local avail = ImGui.GetContentRegionAvail(ctx)
  if avail > w then ImGui.SetCursorPosX(ctx, ImGui.GetCursorPosX(ctx) + avail - w) end
end

local function label_text(s)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.Text(ctx, s)
end

-- A button that shows `on` in the accent colours (or bg / fg).
local function toggle_button(label, on, w, h, bg, fg)
  if on then
    bg, fg = bg or T.c.accent_surface, fg or T.c.accent
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, bg)
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, T.scale(bg, 1.25))
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, fg)
    ImGui.PushStyleColor(ctx, ImGui.Col_Border, fg)
  end
  local pressed = ImGui.Button(ctx, label, w or 0, h or 0)
  if on then ImGui.PopStyleColor(ctx, 4) end
  return pressed
end

-- Small drawn icons (no font needed), in a 10 x 10 box with its top-left corner at x, y.
local function draw_icon(dl, icon, x, y, col)
  if icon == "play" then
    ImGui.DrawList_AddTriangleFilled(dl, x + 1, y, x + 1, y + 10, x + 9.5, y + 5, col)
  elseif icon == "stop" then
    ImGui.DrawList_AddRectFilled(dl, x + 1, y + 1, x + 9, y + 9, col, 1)
  elseif icon == "search" then
    ImGui.DrawList_AddCircle(dl, x + 4, y + 4, 3.5, col, 0, 1.6)
    ImGui.DrawList_AddLine(dl, x + 6.5, y + 6.5, x + 10, y + 10, col, 1.8)
  elseif icon == "folder" then
    ImGui.DrawList_AddRectFilled(dl, x, y + 0.5, x + 4.5, y + 3, col, 1)
    ImGui.DrawList_AddRect(dl, x, y + 2.5, x + 10, y + 9.5, col, 1, 0, 1.4)
  elseif icon == "drag" then
    ImGui.DrawList_AddLine(dl, x + 1, y + 9, x + 9, y + 1, col, 1.6)
    ImGui.DrawList_AddLine(dl, x + 3.5, y + 1, x + 9, y + 1, col, 1.6)
    ImGui.DrawList_AddLine(dl, x + 9, y + 1, x + 9, y + 6.5, col, 1.6)
  end
end

-- A button with an icon before its label. opts: { on = accent colours, disabled = true }.
local function icon_button(id, icon, label, w, opts)
  opts = opts or {}
  local lw = text_w(label)
  w = w or (lw + 16 + 2 * frame_pad_x())
  if opts.disabled then ImGui.BeginDisabled(ctx) end
  if opts.on then
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, T.c.accent_surface)
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, T.scale(T.c.accent_surface, 1.25))
    ImGui.PushStyleColor(ctx, ImGui.Col_Border, T.c.accent)
  end
  local pressed = ImGui.Button(ctx, "##" .. id, w, 0)
  if opts.on then ImGui.PopStyleColor(ctx, 3) end
  if opts.disabled then ImGui.EndDisabled(ctx) end
  local x0, y0 = ImGui.GetItemRectMin(ctx)
  local _, y1 = ImGui.GetItemRectMax(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  local col = opts.disabled and T.c.disabled or (opts.on and T.c.accent or T.c.text)
  local cx = x0 + math.floor((w - (lw + 16)) / 2)
  local cy = math.floor((y0 + y1) / 2)
  draw_icon(dl, icon, cx, cy - 5, col)
  ImGui.DrawList_AddText(dl, cx + 16, cy - ImGui.GetTextLineHeight(ctx) / 2, col, label)
  return pressed and not opts.disabled
end

local function status_dot(col)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  local h = ImGui.GetFrameHeight(ctx)
  ImGui.Dummy(ctx, 10, h)
  ImGui.DrawList_AddCircleFilled(ImGui.GetWindowDrawList(ctx), x + 5, y + h / 2, 4, col)
end

-- Text cut in the middle with "…" to fit max_w pixels (cached: called for every visible result every frame).
local function elide_middle(text, max_w)
  max_w = math.floor(max_w)
  local key = text .. "\0" .. max_w
  local hit = st.elide[key]
  if hit then return hit end
  local out = text
  if max_w <= 0 then
    out = ""
  elseif text_w(text) > max_w then
    local n = utf8.len(text) or #text
    local function cut(k)
      local a, z = (k + 1) // 2, k // 2
      local head = text:sub(1, (utf8.offset(text, a + 1) or (#text + 1)) - 1)
      local tail = z > 0 and text:sub(utf8.offset(text, n - z + 1) or (#text + 1)) or ""
      return head .. "…" .. tail
    end
    local lo, hi = 0, n - 1
    while lo < hi do
      local mid = (lo + hi + 1) // 2
      if text_w(cut(mid)) <= max_w then lo = mid else hi = mid - 1 end
    end
    out = cut(lo)
  end
  if st.elide_n > 2000 then st.elide, st.elide_n = {}, 0 end
  st.elide[key] = out
  st.elide_n = st.elide_n + 1
  return out
end

---------------------------------------------------------------- drum track + preview player
local function preview_map()
  if Pv.track and Pv.track ~= st.track then
    local id = remap.for_track(Pv.track)
    return id or "gm"
  end
  return st.map
end

local function preview_ok()
  if Pv.ready() then return true end
  if st.track and Pv.find(st.track) >= 0 then
    Pv.set_track(st.track)
    return true
  end
  st.msg = "To hear the beat and the grooves, select your drum track and click “Add preview player”."
  return false
end

-- True when the track hears MIDI input itself (armed with monitoring on): pads already sound there.
local function track_monitors_input(tr)
  return tr ~= nil and reaper.ValidatePtr(tr, "MediaTrack*") and reaper.GetMediaTrackInfo_Value(tr, "I_RECARM") > 0
      and reaper.GetMediaTrackInfo_Value(tr, "I_RECMON") > 0
end

local function audition(lane, vel)
  st.flash[lane] = 1
  if not preview_ok() then return end
  local note = D.target_note(D.get(preview_map()) or D.get("gm"), LANE_ART[lane])
  if note then Pv.audition(note, vel or 100, C.get("channel")) end
end

---------------------------------------------------------------- the beat: playing it, changing it, saving it
local function beat_playing() return Pv.playing and Pv.key == BEAT_KEY end

local function silent_lanes()
  local solo = st.solo.kick or st.solo.snare or st.solo.hat
  local s = {}
  for _, lane in ipairs(P.LANES) do s[lane] = st.mute[lane] or (solo and not st.solo[lane]) or false end
  return s
end

-- The click: a hi-hat pedal on every beat, louder on the first of the bar.
local function add_click(map, notes)
  local note = D.target_note(map, "hh_pedal")
  if not note then return end
  local b = st.beat
  local bar_len = P.bar_steps(b.p.num, b.p.den)
  for s = 0, B.length(b) - 1, B.beat_steps(b.p.num, b.p.den) do
    notes[#notes + 1] = { s / P.STEPS_PER_QN, note, s % bar_len == 0 and 110 or 70, 9, 0.1 }
  end
end

local function beat_notes()
  local map_id = preview_map()
  local notes = Ins.pattern_notes(st.beat.p, map_id, silent_lanes())
  if C.get("click") then add_click(D.get(map_id) or D.get("gm"), notes) end
  return notes, B.len_qn(st.beat)
end

local function play_beat()
  if not preview_ok() then return end
  local notes, len = beat_notes()
  Pv.play(notes, len, st.beat.bpm, C.get("channel"), C.get("sync_transport"), BEAT_KEY)
  st.lookup = D.source_lookup(D.get(preview_map()) or D.get("gm"))
  st.prev_head, st.overdub_undo = nil, false
end

-- After every change to the beat: it is saved soon, and a running loop plays the new version.
local function beat_changed()
  st.dirty = true
  if beat_playing() then
    local notes, len = beat_notes()
    Pv.update(notes, len)
  end
end

local function set_bpm(bpm)
  bpm = math.max(30, math.min(300, bpm))
  st.beat.bpm = bpm
  st.dirty = true
  if beat_playing() or (Pv.playing and not C.get("own_tempo")) then Pv.set_bpm(bpm) end
end

-- Before an edit by hand: an undo point, and a tapped beat in progress is finished.
local function begin_edit()
  B.push_undo(st.beat)
  st.take = nil
end

local function clear_beat()
  if P.count(st.beat.p) == 0 then return end
  begin_edit()
  B.clear(st.beat)
  beat_changed()
end

local function undo()
  if B.undo(st.beat) then
    st.take = nil
    beat_changed()
  end
end

local function save_beat()
  local t = B.encode(st.beat)
  t.mute, t.solo = st.mute, st.solo
  C.set_json("beat", t)
  st.dirty = false
end

local function load_beat()
  local t = C.get_json("beat", nil)
  local b = B.decode(t)
  if not b then
    local bpm, num, den = timing.tempo_at(reaper.GetCursorPosition())
    if not B.sig_ok(num, den) then num, den = 4, 4 end
    b = B.new(1, num, den, "1/16", math.max(30, math.min(300, math.floor(bpm * 10 + 0.5) / 10)))
  end
  st.beat = b
  if type(t) == "table" then
    for _, lane in ipairs(P.LANES) do
      st.mute[lane] = type(t.mute) == "table" and t.mute[lane] == true or nil
      st.solo[lane] = type(t.solo) == "table" and t.solo[lane] == true or nil
    end
  end
end

local function set_project_tempo(bpm)
  bpm = math.floor(bpm * 100 + 0.5) / 100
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

local function tempo_from_project()
  local bpm, num, den = timing.tempo_at(reaper.GetCursorPosition())
  if (num ~= st.beat.p.num or den ~= st.beat.p.den) and B.sig_ok(num, den) then
    begin_edit()
    B.set_sig(st.beat, num, den)
    beat_changed()
  end
  set_bpm(bpm)
end

local function load_item()
  local q, bpm, num, den, bars = Ins.item_query(st.map)
  if not q then st.msg = bpm return end
  if not B.sig_ok(num, den) then
    st.msg = string.format("The item is in %d/%d: the grid can't show that time signature.", num, den)
    return
  end
  begin_edit()
  local p, grid = Q.build(q, { grid = "auto", strength = 1, bars = bars, num = num, den = den })
  st.beat.p, st.beat.res = p, grid
  set_bpm(bpm)
  beat_changed()
  st.msg = string.format("Loaded the selected item: %s at %.1f BPM.", plural(bars, "bar"), bpm)
end

-- Where in the loop the player is as you hear it (the JSFX runs ahead of the speakers by the output latency), or
-- where it was `ago` seconds earlier. nil when nothing is playing.
local function heard_qn(ago)
  local head = Pv.playhead()
  if not head or Pv.len <= 0 then return nil end
  local lat = reaper.GetOutputLatency and reaper.GetOutputLatency() or 0
  return (head - ((ago or 0) + lat) * Pv.bpm / 60) % Pv.len
end

-- Light up the lane names as the playhead passes their notes.
local function flash_playback()
  local head = heard_qn()
  if not head then st.prev_head = nil return end
  local prev = st.prev_head
  st.prev_head = head
  if not prev or head == prev then return end
  for _, n in ipairs(Pv.notes) do
    local q = n[1]
    local passed
    if head >= prev then passed = q > prev and q <= head
    else passed = q > prev or q <= head end -- wrapped around the loop
    if passed then
      local art = st.lookup[n[2]]
      local lane = art and D.LANE[art]
      if lane then st.flash[lane] = 1 end
    end
  end
end

local function update_track()
  local tr = reaper.GetSelectedTrack(0, 0)
  if tr ~= st.track then
    st.track = tr
    if tr and Pv.find(tr) >= 0 then
      Pv.set_track(tr)
      if beat_playing() then beat_changed() end -- its notes, in the new track's map
    end
  end
  if st.track and reaper.ValidatePtr(st.track, "MediaTrack*") then
    local id, how = remap.for_track(st.track)
    st.map, st.map_how = id or "gm", how
  else
    st.track, st.map, st.map_how = nil, "gm", nil
  end
end

---------------------------------------------------------------- tapping
-- A burst of free taps becomes the beat: the lanes tapped are replaced; tempo and length come from the taps.
local function analyse_take()
  local tk = st.take
  local taps = tk.taps
  local num, den = tk.base.p.num, tk.base.p.den
  local all_qn, midi = true, false
  for _, tp in ipairs(taps) do
    if not tp.qn then all_qn = false end
    if tp.src == "midi" then midi = true end
  end
  local bpm, qtaps
  if all_qn then
    -- tapped along with the playing project: onto its grid, from the bar of the first kick
    local first = math.huge
    for _, tp in ipairs(taps) do if tp.lane == "kick" and tp.qn < first then first = tp.qn end end
    if first == math.huge then for _, tp in ipairs(taps) do first = math.min(first, tp.qn) end end
    local _, bar_start = reaper.TimeMap_QNToMeasures(0, first)
    local pnum, pden
    bpm, pnum, pden = timing.tempo_at(reaper.TimeMap2_QNToTime(0, bar_start))
    if B.sig_ok(pnum, pden) then num, den = pnum, pden end
    qtaps = {}
    for i, tp in ipairs(taps) do qtaps[i] = { qn = tp.qn - bar_start, lane = tp.lane } end
    tk.how = "project"
  elseif not C.get("tap_detect") then
    bpm = st.beat.bpm
    qtaps = Tempo.to_qn(taps, Tempo.anchor(taps), bpm)
    tk.how = "bpm"
  else
    if #taps < 3 then return end
    local r = Tempo.detect(taps, { sigma = midi and 0.012 or 0.025, beats_per_bar = num * 4 / den })
    if not r then return end
    bpm = r.bpm * tk.mult
    qtaps = Tempo.to_qn(taps, r.t0, bpm)
    tk.how = "detected"
  end
  local max_qn = 0
  for _, tp in ipairs(qtaps) do if tp.qn > max_qn then max_qn = tp.qn end end
  local bars = Tempo.bars_qn(max_qn, num * 4 / den)
  local p, grid = Q.build(qtaps, { grid = C.get("grid"), strength = 1, bars = bars, num = num, den = den })
  B.apply_take(st.beat, tk.base, p, grid, tk.lanes)
  set_bpm(bpm)
  tk.info = { bpm = st.beat.bpm, bars = bars, grid = grid }
  beat_changed()
end

local function take_tap(tp)
  local tk = st.take
  if not tk or tp.t - tk.last > TAKE_GAP then
    B.push_undo(st.beat)
    tk = { base = B.snapshot(st.beat), taps = {}, lanes = {}, mult = 1 }
    st.take = tk
  end
  tk.taps[#tk.taps + 1] = tp
  tk.lanes[tp.lane] = true
  tk.last = math.max(tk.last or tp.t, tp.t)
  tk.dirty = true
end

-- A tap while the beat loops goes onto the grid where it was heard. Returns true when the player is about to play
-- that step anyway (so the tap isn't sounded twice).
local function overdub(tp)
  local raw = Pv.playhead()
  local q = heard_qn(math.max(0, reaper.time_precise() - tp.t))
  if not q or not raw then return false end
  if not st.overdub_undo then
    B.push_undo(st.beat)
    st.overdub_undo = true
  end
  st.take = nil
  local s = B.add_at(st.beat, tp.lane, q)
  beat_changed()
  local ahead = (s / P.STEPS_PER_QN - raw) % B.len_qn(st.beat)
  return ahead < B.cell(st.beat) / P.STEPS_PER_QN
end

local function route_taps()
  local fresh = Tap.take()
  if #fresh == 0 then return end
  for _, tp in ipairs(fresh) do
    st.flash[tp.lane] = 1
    local quiet = false
    if beat_playing() then quiet = overdub(tp) else take_tap(tp) end
    if not quiet and not (tp.src == "midi" and track_monitors_input(Pv.track)) then audition(tp.lane, tp.vel) end
  end
  if st.take and st.take.dirty then
    st.take.dirty = false
    analyse_take()
  end
end

---------------------------------------------------------------- search and results
local function apply_filter()
  local fn = Filter.compile(st.filter)
  local shown = {}
  for _, r in ipairs(st.results) do
    if not fn or fn(r) then shown[#shown + 1] = r end
  end
  st.shown = shown
end

local function start_search()
  if #Lib.records == 0 then
    st.msg = "The library is empty: add a groove folder in the Library tab."
    return
  end
  local b = st.beat
  if P.count(b.p, "kick") + P.count(b.p, "snare") == 0 then
    st.msg = "Draw (or tap) a kick and snare beat first."
    return
  end
  local query = P.copy(b.p)
  local tr = C.get("tempo_range")
  local opts = {
    bpm = b.bpm, top = 200, use_hat = C.get("use_hat"), exclude_fills = C.get("exclude_fills"),
    tempo_range = (tr and tr > 0) and tr / 100 or nil,
    yield = function(i, n)
      st.search_progress = i / math.max(1, n)
      coroutine.yield()
    end,
  }
  st.query_bars, st.search_progress = query.bars, 0
  st.search = coroutine.create(function() return Match.search(query, Lib.records, opts) end)
  st.msg = "Searching…"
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
      st.search, st.results, st.sel, st.searched = nil, res or {}, nil, true
      apply_filter()
      local n = #st.results
      st.msg = n > 0 and string.format("%d match%s. Click one to hear it; double-click or drag it onto a track " ..
        "to use it.", n, n == 1 and "" or "es") or "No matches (try other filters)."
      return
    end
  until reaper.time_precise() > t_end
end

-- The part of a groove to preview and insert: the bars that matched, or all of it. Returns start bar, bars.
local function result_window(r)
  if C.get("whole_groove") then
    local bar_len = P.bar_steps(r.rec.num, r.rec.den)
    return 0, math.max(1, math.ceil(r.rec.len / bar_len - 0.01))
  end
  return r.start_bar, st.query_bars
end

local function result_notes(r, map_id)
  local start_bar, bars = result_window(r)
  local notes, len, src = Lib.window_notes(r.rec, start_bar, bars)
  if not notes then return nil, len end
  local out, unknown = Ins.remap(notes, src, map_id)
  return out, len, unknown, start_bar
end

local function preview_result(r, toggle)
  if not r then return end
  st.sel = r
  if toggle and Pv.playing and Pv.key == r.rec.path then Pv.stop() return end
  if not preview_ok() then return end
  local notes, len, _, start_bar = result_notes(r, preview_map())
  if not notes then st.msg = len return end
  local bpm = (C.get("own_tempo") and r.rec.bpm) or st.beat.bpm
  Pv.play(notes, len, bpm, C.get("channel"), C.get("sync_transport"), r.rec.path)
  st.lookup = D.source_lookup(D.get(preview_map()) or D.get("gm"))
  st.prev_head = nil
  st.playing_from = start_bar * P.bar_steps(r.rec.num, r.rec.den)
end

local function shown_index(r)
  for k, x in ipairs(st.shown) do if x == r then return k end end
  return nil
end

local function step_result(d)
  local k = shown_index(st.sel)
  k = k and math.max(1, math.min(#st.shown, k + d)) or 1
  preview_result(st.shown[k])
  st.scroll = true
end

---------------------------------------------------------------- insert
local function insert_beat(track, t)
  if not track then st.msg = "Select the drum track first." return end
  if P.count(st.beat.p) == 0 then st.msg = "Draw a beat first." return end
  local map_id = remap.for_track(track) or "gm"
  local notes = Ins.pattern_notes(st.beat.p, map_id, silent_lanes())
  Ins.insert(track, t, notes, B.len_qn(st.beat), "TapGroove beat", C.get("channel") - 1)
  st.msg = string.format("Inserted the beat on %s (%s map).", track_name(track), map_name(map_id))
end

local function insert_result(r, track, t, repeats)
  if not r then return end
  if not track then st.msg = "Select the drum track first." return end
  local map_id = remap.for_track(track) or "gm"
  local notes, len, unknown = result_notes(r, map_id)
  if not notes then st.msg = len return end
  Ins.insert(track, t, notes, len, r.rec.name, C.get("channel") - 1, repeats)
  st.msg = string.format("Inserted “%s” on %s (%s map)%s.", r.rec.name, track_name(track), map_name(map_id),
    unknown > 0 and string.format(", %d notes not in the library's map kept as they were", unknown) or "")
end

local function fill_time_selection(r)
  local ts, te = reaper.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  if te <= ts then st.msg = "Make a time selection first." return end
  local _, bars = result_window(r)
  local len = bars * r.rec.num * 4 / r.rec.den
  local qn_len = reaper.TimeMap2_timeToQN(0, te) - reaper.TimeMap2_timeToQN(0, ts)
  insert_result(r, st.track, ts, math.max(1, math.floor(qn_len / len + 0.5)))
end

-- A drag out of the window ended: insert where it was dropped (if over a track in the arrange view).
local function finish_drag()
  if not st.drag or ImGui.IsMouseDown(ctx, 0) then return end
  local what = st.drag
  st.drag = nil
  local track, t = Ins.drop_target()
  if not track then
    if not ImGui.IsWindowHovered(ctx, ImGui.HoveredFlags_RootAndChildWindows) then st.msg = t end
    return
  end
  if what == "beat" then insert_beat(track, t) else insert_result(what, track, t) end
end

---------------------------------------------------------------- keys
local function key(k) return ImGui.IsKeyPressed(ctx, k, false) end

local function handle_keys()
  if Tap.learn or ImGui.IsAnyItemActive(ctx) then return end
  if ImGui.IsKeyChordPressed(ctx, ImGui.Mod_Ctrl | ImGui.Key_Z) then undo() return end
  if key(ImGui.Key_Backspace) or key(ImGui.Key_Delete) then clear_beat() end
  if key(ImGui.Key_Enter) or key(ImGui.Key_KeypadEnter) then start_search() end
  if key(ImGui.Key_Space) then
    if Pv.playing then Pv.stop() else play_beat() end
  end
  if key(ImGui.Key_Escape) then Pv.stop() end
  if #st.shown > 0 then
    if key(ImGui.Key_DownArrow) then step_result(1) elseif key(ImGui.Key_UpArrow) then step_result(-1) end
  end
end

---------------------------------------------------------------- drawing: finder
local function help_text()
  local kk, sk, hk = Tap.key_names("kick"), Tap.key_names("snare"), Tap.key_names("hat")
  return table.concat({
    "Draw: click a cell, or drag across cells (starting on a hit erases instead).",
    string.format("Tap: kick %s, snare %s, hi-hat %s on the keyboard (see Settings), or MIDI pads / e-drums.",
      table.concat(kk, "/"), table.concat(sk, "/"), table.concat(hk, "/")),
    "  A burst of taps becomes a new beat (the lanes you tap are replaced), with its tempo.",
    "  Tap while the beat plays to add hits to it. Taps while the project plays land on its grid.",
    "",
    string.format("Space: play / stop   Enter: find matches   Esc: stop   Backspace: clear   %s+Z: undo",
      Pf.is_mac and "Cmd" or "Ctrl"),
    "Up / Down: step through the matches. Click a match to hear it; double-click it, or drag it onto a",
    "track, to put it in the project (remapped to that track's drum plugin).",
  }, "\n")
end

local function draw_header()
  ImGui.PushFont(ctx, font_bold, 18)
  ImGui.Text(ctx, "Draw a beat")
  ImGui.PopFont(ctx)
  ImGui.SameLine(ctx)
  -- the drum track and its preview player, on the right
  local sp = spacing_x()
  local help_w = ImGui.GetFrameHeight(ctx)
  local m = D.get(st.map)
  local unverified = m and m.verified == false
  if not st.track then
    local s = "Select your drum track in REAPER"
    align_right(text_w(s) + sp + help_w)
    ImGui.AlignTextToFramePadding(ctx)
    ImGui.TextColored(ctx, T.c.warn, s)
  else
    local name = track_name(st.track)
    local combo_w = 170
    local status, status_w
    if Pv.find(st.track) < 0 then
      status = "add"
      status_w = button_w("Add preview player")
    elseif Pv.track ~= st.track then
      status = "move"
      status_w = button_w("Preview on this track")
    else
      status = Pv.alive() and "ready" or "stopped"
      status_w = 14 + text_w(status == "ready" and "ready" or "player not running")
    end
    local w = text_w("Drum track") + sp + text_w(name) + sp + combo_w + sp + status_w + sp + help_w
    if unverified then w = w + sp + text_w("map unverified") end
    align_right(w)
    ImGui.AlignTextToFramePadding(ctx)
    ImGui.TextDisabled(ctx, "Drum track")
    ImGui.SameLine(ctx)
    ImGui.Text(ctx, name)
    ImGui.SameLine(ctx)
    ImGui.SetNextItemWidth(ctx, combo_w)
    local ids = D.ids()
    local changed, ni = ImGui.Combo(ctx, "##trackmap", index_of(ids, st.map) - 1, combo_items(ids, map_name))
    if changed then
      remap.set_track_map(st.track, ids[ni + 1])
      update_track()
      if beat_playing() then beat_changed() end
    end
    ImGui.SetItemTooltip(ctx, st.map_how == "fx" and "Drum map: recognised from the track's drum plugin" or
      (st.map_how == "track" and "Drum map: set for this track" or
        "No drum plugin recognised on this track: General MIDI. Pick its map here."))
    if unverified then
      ImGui.SameLine(ctx)
      ImGui.TextColored(ctx, T.c.warn, "map unverified")
      ImGui.SetItemTooltip(ctx, "This map's note numbers come from a third-party list. Check them by ear (click " ..
        "the lane names) and correct them in Settings > Drum maps.")
    end
    ImGui.SameLine(ctx)
    if status == "add" then
      if ImGui.Button(ctx, "Add preview player") then
        local fx = Pv.attach(st.track)
        if fx >= 0 then
          Pv.set_track(st.track)
          st.msg = "Preview player added first in the track's FX chain."
        else
          st.msg = "Couldn't add the TapGroove Player JSFX: is it in Effects/TapGroove/?"
        end
      end
      ImGui.SetItemTooltip(ctx, "Puts the TapGroove Player JSFX first in this track's FX chain, so the beat and the " ..
        "grooves play through its drum plugin.")
    elseif status == "move" then
      if ImGui.Button(ctx, "Preview on this track") then
        Pv.set_track(st.track)
        if beat_playing() then beat_changed() end
      end
    else
      local ok = status == "ready"
      ImGui.BeginGroup(ctx)
      status_dot(ok and T.c.accent or T.c.warn)
      ImGui.SameLine(ctx, 0, 4)
      ImGui.TextColored(ctx, ok and T.c.accent or T.c.warn, ok and "ready" or "player not running")
      ImGui.EndGroup(ctx)
      ImGui.SetItemTooltip(ctx, ok and "The beat and the grooves play through this track's drum plugin." or
        "The TapGroove Player on this track isn't running: is the track's FX chain bypassed or offline?")
    end
  end
  ImGui.SameLine(ctx)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_FrameRounding, help_w / 2)
  ImGui.Button(ctx, "?", help_w, help_w)
  ImGui.PopStyleVar(ctx)
  ImGui.SetItemTooltip(ctx, help_text())
end

local function draw_transport()
  local playing = beat_playing()
  if icon_button("play", "play", "Play", 84, { on = playing }) then
    if playing then Pv.stop() else play_beat() end
  end
  ImGui.SetItemTooltip(ctx, "Loop the beat through the drum track's plugin (Space)")
  ImGui.SameLine(ctx)
  if icon_button("stop", "stop", "Stop", 84) then Pv.stop() end
  ImGui.SameLine(ctx)
  if toggle_button("Click", C.get("click"), 64) then
    C.set("click", not C.get("click"))
    beat_changed()
  end
  ImGui.SetItemTooltip(ctx, "A hi-hat pedal on every beat while the beat plays, to tap along to")
  ImGui.SameLine(ctx, 0, 18)
  label_text("BPM")
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 116)
  local changed, v = ImGui.InputDouble(ctx, "##bpm", st.beat.bpm, 1, 10, "%.1f")
  if changed and v >= 30 and v <= 300 then set_bpm(v) end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "From project") then tempo_from_project() end
  ImGui.SetItemTooltip(ctx, "Use the project's tempo and time signature at the edit cursor")
  ImGui.SameLine(ctx, 0, 18)
  if ImGui.Button(ctx, "Clear") then clear_beat() end
  ImGui.SetItemTooltip(ctx, "Erase the beat (Backspace)")
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, #st.beat.undo == 0)
  if ImGui.Button(ctx, "Undo") then undo() end
  ImGui.EndDisabled(ctx)
  ImGui.SetItemTooltip(ctx, (Pf.is_mac and "Cmd" or "Ctrl") .. "+Z")
  ImGui.SameLine(ctx, 0, 18)
  if ImGui.Button(ctx, "Insert") then insert_beat(st.track, reaper.GetCursorPosition()) end
  ImGui.SetItemTooltip(ctx, "Put the beat on the selected track at the edit cursor (muted lanes are left out)")
  ImGui.SameLine(ctx)
  icon_button("dragbeat", "drag", "Drag", 76)
  if ImGui.BeginDragDropSource(ctx) then
    ImGui.SetDragDropPayload(ctx, "TAPGROOVE", "beat")
    ImGui.Text(ctx, "Drop the beat on a track")
    ImGui.EndDragDropSource(ctx)
    st.drag = "beat"
  end
  ImGui.SetItemTooltip(ctx, "Drag the beat onto a track")
end

local function draw_pattern_row()
  local b = st.beat
  label_text("Length")
  for _, n in ipairs(B.BAR_OPTIONS) do
    ImGui.SameLine(ctx)
    if toggle_button(n == 1 and "1 Bar" or (n .. " Bars"), b.p.bars == n, 70) and b.p.bars ~= n then
      begin_edit()
      B.set_bars(b, n)
      beat_changed()
    end
  end
  ImGui.SameLine(ctx, 0, 18)
  label_text("Resolution")
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 140)
  local res_i, res_labels = 0, {}
  for i, r in ipairs(B.RES) do
    res_labels[i] = r[2]
    if r[1] == b.res then res_i = i - 1 end
  end
  local ch, ni = ImGui.Combo(ctx, "##res", res_i, combo_items(res_labels))
  if ch and B.RES[ni + 1][1] ~= b.res then
    begin_edit()
    B.set_res(b, B.RES[ni + 1][1])
    beat_changed()
  end
  ImGui.SetItemTooltip(ctx, "Cells per beat. Hits move to the nearest cell of the new grid.")
  ImGui.SameLine(ctx, 0, 18)
  label_text("Time sig")
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 80)
  local sigs = {}
  local sig_i = -1
  for i, s in ipairs(B.SIGS) do
    sigs[i] = s
    if s[1] == b.p.num and s[2] == b.p.den then sig_i = i - 1 end
  end
  if sig_i < 0 then -- from the project or an item: list it too
    sigs[#sigs + 1] = { b.p.num, b.p.den }
    sig_i = #sigs - 1
  end
  local cs, si = ImGui.Combo(ctx, "##sig", sig_i, combo_items(sigs, function(s) return s[1] .. "/" .. s[2] end))
  if cs and si ~= sig_i then
    begin_edit()
    B.set_sig(b, sigs[si + 1][1], sigs[si + 1][2])
    beat_changed()
  end
  ImGui.SetItemTooltip(ctx, "Grooves are matched in the same time signature only.")
  ImGui.SameLine(ctx)
  local label = "Load selected item"
  align_right(button_w(label))
  if ImGui.Button(ctx, label) then load_item() end
  ImGui.SetItemTooltip(ctx, "Put the selected MIDI item's kick, snare and hi-hat on the grid (read with the drum " ..
    "track's map)")
end

-- The cells: one InvisibleButton for all of them; drawn with the draw list.
local function draw_cells(b, cells, pitch, grid_w, h, silent)
  local g = B.cell(b)
  local dl = ImGui.GetWindowDrawList(ctx)
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  ImGui.InvisibleButton(ctx, "##grid", grid_w, h)
  local active, hovered = ImGui.IsItemActive(ctx), ImGui.IsItemHovered(ctx)
  local hr, hc -- row and cell under the mouse
  if hovered or active then
    local mx, my = ImGui.GetMousePos(ctx)
    local c, r = math.floor((mx - x0) / pitch), math.floor((my - y0) / ROW_H)
    if c >= 0 and c < cells and r >= 0 and r < #B.LANES then hr, hc = r + 1, c end
  end
  if ImGui.IsItemActivated(ctx) and hr then
    begin_edit()
    st.paint = { on = not B.has(b, B.LANES[hr], hc) }
  end
  if not active then st.paint = nil end
  if st.paint and hr then
    local id = hr * 100000 + hc
    if id ~= st.paint.last then
      st.paint.last = id
      local lane = B.LANES[hr]
      if B.has(b, lane, hc) ~= st.paint.on then
        B.set(b, lane, hc, st.paint.on)
        beat_changed()
        if st.paint.on then audition(lane, 100) end
      end
    end
  end
  if hr and not active and ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_DelayNormal) then
    local bar, beat, sub = B.where(b, hc)
    ImGui.SetTooltip(ctx, string.format("%s · bar %d, beat %d.%d", LANE_NAME[B.LANES[hr]], bar, beat, sub))
  end

  local head_cell
  if beat_playing() then
    local q = heard_qn()
    if q then head_cell = math.floor(q * P.STEPS_PER_QN / g) end
  end
  local beat_len = B.beat_steps(b.p.num, b.p.den)
  local half = CELL_GAP / 2
  for r, lane in ipairs(B.LANES) do
    local y = y0 + (r - 1) * ROW_H + half
    local on = {}
    for _, s in ipairs(b.p.lanes[lane]) do on[s] = true end
    for c = 0, cells - 1 do
      local s = c * g
      local x = x0 + c * pitch + half
      local x2, y2 = x + pitch - CELL_GAP, y + ROW_H - CELL_GAP
      local col, border
      if on[s] then
        col = T.lane[lane]
        if c == head_cell then col, border = T.scale(col, 1.25), T.c.white end
      else
        col = (s % beat_len == 0) and T.c.cell_beat or T.c.cell
        if c == head_cell then col, border = T.scale(col, 1.3), T.c.muted end
      end
      if silent[lane] then col = T.scale(col, 0.45) end
      ImGui.DrawList_AddRectFilled(dl, x, y, x2, y2, col, 4)
      if border then
        ImGui.DrawList_AddRect(dl, x, y, x2, y2, border, 4, 0, 1)
      elseif r == hr and c == hc and not st.paint then
        ImGui.DrawList_AddRect(dl, x, y, x2, y2, T.c.muted, 4, 0, 1)
      end
    end
  end
  -- bar lines
  local bar_cells = P.bar_steps(b.p.num, b.p.den) // g
  for bar = 1, b.p.bars - 1 do
    local x = x0 + bar * bar_cells * pitch
    ImGui.DrawList_AddLine(dl, x, y0 + 1, x, y0 + h - 1, T.c.bar_line, 2)
  end
end

local function draw_grid()
  local b = st.beat
  local cells = B.cells(b)
  local avail = ImGui.GetContentRegionAvail(ctx)
  local area_w = avail - LABEL_W - MS_W - 14
  local pitch = math.max(CELL_MIN, math.min(CELL_MAX, math.floor(area_w / cells)))
  local grid_w = pitch * cells
  local scroll = grid_w > area_w
  local sb = scroll and (ImGui.GetStyleVar(ctx, ImGui.StyleVar_ScrollbarSize)) or 0
  local h = #B.LANES * ROW_H
  local dl = ImGui.GetWindowDrawList(ctx)
  local silent = silent_lanes()

  ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 0, 0)
  -- lane names (click to hear the drum)
  ImGui.BeginGroup(ctx)
  for _, lane in ipairs(B.LANES) do
    local x, y = ImGui.GetCursorScreenPos(ctx)
    if ImGui.InvisibleButton(ctx, "##name_" .. lane, LABEL_W, ROW_H) then audition(lane, 100) end
    ImGui.SetItemTooltip(ctx, "Click to hear the " .. LANE_NAME[lane]:lower())
    local col = T.lane[lane]
    local f = st.flash[lane] or 0
    if f > 0.02 then
      ImGui.DrawList_AddRectFilled(dl, x, y + CELL_GAP / 2, x + LABEL_W - 10, y + ROW_H - CELL_GAP / 2,
        T.alpha(col, 0.35 * f), 4)
    end
    if silent[lane] then col = T.scale(col, 0.45) end
    ImGui.DrawList_AddTextEx(dl, font_bold, st.fs, x + 8, y + (ROW_H - st.fs) / 2, col, LANE_NAME[lane])
  end
  if sb > 0 then ImGui.Dummy(ctx, LABEL_W, sb) end
  ImGui.EndGroup(ctx)
  ImGui.SameLine(ctx)
  -- the cells (they scroll sideways when they don't fit)
  local flags = scroll and ImGui.WindowFlags_HorizontalScrollbar or ImGui.WindowFlags_NoScrollbar
  if ImGui.BeginChild(ctx, "##cells", math.min(grid_w, area_w), h + sb, ImGui.ChildFlags_None, flags) then
    draw_cells(b, cells, pitch, grid_w, h, silent)
    ImGui.EndChild(ctx)
  end
  ImGui.SameLine(ctx, 0, 14)
  -- mute / solo
  ImGui.BeginGroup(ctx)
  local pad = (ROW_H - 24) / 2
  for _, lane in ipairs(B.LANES) do
    ImGui.Dummy(ctx, 1, pad)
    if toggle_button("M##m_" .. lane, st.mute[lane], 24, 24, T.c.mute_bg, T.c.mute_fg) then
      st.mute[lane] = not st.mute[lane] or nil
      beat_changed()
    end
    ImGui.SetItemTooltip(ctx, "Mute the " .. LANE_NAME[lane]:lower())
    ImGui.SameLine(ctx, 0, 6)
    if toggle_button("S##s_" .. lane, st.solo[lane], 24, 24, T.c.solo_bg, T.c.solo_fg) then
      st.solo[lane] = not st.solo[lane] or nil
      beat_changed()
    end
    ImGui.SetItemTooltip(ctx, "Solo the " .. LANE_NAME[lane]:lower() .. " (only soloed lanes play)")
    ImGui.Dummy(ctx, 1, pad)
  end
  ImGui.EndGroup(ctx)
  ImGui.PopStyleVar(ctx)
end

local function draw_hint()
  local tk = st.take
  if not tk then
    local kk, sk, hk = Tap.key_names("kick"), Tap.key_names("snare"), Tap.key_names("hat")
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, T.c.muted)
    ImGui.TextWrapped(ctx, string.format("Click or drag on the grid to draw. Or tap: kick %s, snare %s, hi-hat %s, " ..
      "or MIDI pads. Tap freely for a new beat, or press Play and tap along to add hits.",
      table.concat(kk, "/"), table.concat(sk, "/"), table.concat(hk, "/")))
    ImGui.PopStyleColor(ctx)
    return
  end
  ImGui.AlignTextToFramePadding(ctx)
  if not tk.info then
    ImGui.TextColored(ctx, T.c.accent, string.format("Tapping… %s, keep going (3 or more to find the tempo).",
      plural(#tk.taps, "tap")))
    return
  end
  local how = ({ detected = "detected", bpm = "at the BPM set", project = "the project's" })[tk.how] or ""
  ImGui.TextColored(ctx, T.c.accent, string.format("Tapped beat: %s · %.1f BPM (%s) · %s · %s grid",
    plural(#tk.taps, "tap"), tk.info.bpm, how, plural(tk.info.bars, "bar"), tk.info.grid))
  if tk.how == "detected" then
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, "×2") then
      tk.mult = tk.mult * 2
      analyse_take()
    end
    ImGui.SetItemTooltip(ctx, "Twice the tempo")
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, "÷2") then
      tk.mult = tk.mult / 2
      analyse_take()
    end
    ImGui.SetItemTooltip(ctx, "Half the tempo")
  end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, "Set project tempo") then set_project_tempo(st.beat.bpm) end
end

local function draw_search_row()
  if icon_button("library", "folder", "Library", 104) then
    st.tab_select = "Library"
    if #Lib.folders == 0 then Browser.open() end
  end
  ImGui.SetItemTooltip(ctx, "Your groove folders")
  ImGui.SameLine(ctx)
  ImGui.AlignTextToFramePadding(ctx)
  local scanning = Lib.scan and not Lib.scan.done
  if #Lib.folders == 0 then
    ImGui.TextColored(ctx, T.c.warn, "No groove folders yet: click Library to find them.")
  elseif scanning then
    ImGui.TextDisabled(ctx, Lib.scan.status)
  else
    ImGui.TextDisabled(ctx, string.format("%s · %s", plural(#Lib.folders, "folder"), plural(#Lib.records, "groove")))
  end
  -- options and Find Matches, on the right
  local sp = spacing_x()
  local find_label = "Find Matches"
  local find_w = text_w(find_label) + 16 + 2 * frame_pad_x()
  local w = checkbox_w("Hi-hat") + sp + checkbox_w("Skip fills") + sp + text_w("Tempo") + sp + 96 + sp + find_w
  if st.search then w = w + 120 + sp end
  ImGui.SameLine(ctx)
  align_right(w)
  local c1, v1 = ImGui.Checkbox(ctx, "Hi-hat", C.get("use_hat"))
  if c1 then C.set("use_hat", v1) end
  ImGui.SetItemTooltip(ctx, "Match the hi-hat too (kick and snare always count most)")
  ImGui.SameLine(ctx)
  local c2, v2 = ImGui.Checkbox(ctx, "Skip fills", C.get("exclude_fills"))
  if c2 then C.set("exclude_fills", v2) end
  ImGui.SetItemTooltip(ctx, "Leave out grooves with “fill” in their name or folder")
  ImGui.SameLine(ctx)
  label_text("Tempo")
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 96)
  local ti = index_of(TEMPO_RANGES, C.get("tempo_range")) - 1
  local c3, v3 = ImGui.Combo(ctx, "##tempo", ti, combo_items(TEMPO_RANGES, function(v)
    return v == 0 and "any" or ("±" .. v .. "%")
  end))
  if c3 then C.set("tempo_range", TEMPO_RANGES[v3 + 1]) end
  ImGui.SetItemTooltip(ctx, "Only grooves this close to the beat's tempo (any: closer ones still rank higher)")
  if st.search then
    ImGui.SameLine(ctx)
    ImGui.ProgressBar(ctx, st.search_progress, 120, 0, "")
  end
  ImGui.SameLine(ctx)
  if icon_button("find", "search", find_label, find_w, { disabled = st.search ~= nil }) then start_search() end
  ImGui.SetItemTooltip(ctx, "Rank the library's grooves by how close they are to the beat (Enter)")
end

local function draw_result_row(k)
  local r = st.shown[k]
  local rec = r.rec
  local dl = ImGui.GetWindowDrawList(ctx)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  local w = ImGui.GetContentRegionAvail(ctx)
  ImGui.PushID(ctx, k)
  if ImGui.Selectable(ctx, "##row", st.sel == r, ImGui.SelectableFlags_AllowDoubleClick, 0, ITEM_H) then
    if ImGui.IsMouseDoubleClicked(ctx, 0) then
      insert_result(r, st.track, reaper.GetCursorPosition())
    else
      preview_result(r, true)
    end
  end
  if st.scroll and st.sel == r then
    ImGui.SetScrollHereY(ctx, 0.5)
    st.scroll = false
  end
  if ImGui.BeginDragDropSource(ctx) then
    ImGui.SetDragDropPayload(ctx, "TAPGROOVE", "groove")
    ImGui.Text(ctx, "Drop on a track: " .. rec.name)
    ImGui.EndDragDropSource(ctx)
    st.drag = r
  end
  local folder = rec.folder or ""
  local rel = (folder ~= "" and rec.path:sub(1, #folder) == folder) and rec.path:sub(#folder + 2) or rec.path
  ImGui.SetItemTooltip(ctx, Pf.basename(folder) .. "/" .. rel)
  ImGui.PopID(ctx)

  -- picture of the whole groove: kick, snare and hi-hat lanes, the matched bars highlighted
  local tx, ty = x + 8, y + math.floor((ITEM_H - THUMB_H) / 2)
  ImGui.DrawList_AddRectFilled(dl, tx, ty, tx + THUMB_W, ty + THUMB_H, T.c.bg)
  local bar_len = P.bar_steps(rec.num, rec.den)
  local nbars = math.max(1, math.ceil(rec.len / bar_len - 0.01))
  local total = nbars * bar_len
  local pps = THUMB_W / total
  local ws = r.start_bar * bar_len
  ImGui.DrawList_AddRectFilled(dl, tx + ws * pps, ty, tx + math.min(total, ws + st.query_bars * bar_len) * pps,
    ty + THUMB_H, T.alpha(T.c.accent, 0.18))
  if pps * bar_len > 6 then
    for s = bar_len, total - 1, bar_len do
      ImGui.DrawList_AddLine(dl, tx + s * pps, ty, tx + s * pps, ty + THUMB_H, T.c.border, 1)
    end
  end
  local lane_h = THUMB_H / #B.LANES
  local hit_w = math.max(1.5, pps * 6 * 0.7)
  for li, lane in ipairs(B.LANES) do
    local col = T.lane[lane]
    local ly = ty + (li - 1) * lane_h
    for _, s in ipairs(rec.lanes[lane]) do
      if s < total then
        local hx = tx + s * pps
        ImGui.DrawList_AddRectFilled(dl, hx, ly + 0.8, hx + hit_w, ly + lane_h - 0.8, col)
      end
    end
  end
  if Pv.playing and Pv.key == rec.path then
    local q = heard_qn()
    if q then
      local hx = tx + (st.playing_from + q * P.STEPS_PER_QN) * pps
      ImGui.DrawList_AddLine(dl, hx, ty, hx, ty + THUMB_H, T.c.white, 1.5)
    end
  end
  ImGui.DrawList_AddRect(dl, tx, ty, tx + THUMB_W, ty + THUMB_H, T.c.border)

  -- match %, label, name; details below
  local lx = tx + THUMB_W + 12
  local right = x + w - 8
  local top = y + 8
  local score_col = r.score >= 0.70 and T.c.accent or T.c.score_low
  ImGui.DrawList_AddTextEx(dl, font_bold, st.fs, lx, top, score_col, string.format("%.1f%%", r.score * 100))
  ImGui.PushFont(ctx, font_bold, st.fs)
  local nx = lx + text_w("100.0%") + 10
  ImGui.PopFont(ctx)
  if r.label ~= "" then
    ImGui.DrawList_AddText(dl, nx, top, T.c.warn, r.label)
    nx = nx + text_w(r.label) + 10
  end
  local playing = Pv.playing and Pv.key == rec.path
  ImGui.DrawList_AddText(dl, nx, top, (st.sel == r or playing) and T.c.white or T.c.text,
    elide_middle(rec.name, right - nx))
  local small = st.fs - 1.5
  local bits = { plural(nbars, "bar") }
  if rec.bpm then bits[#bits + 1] = string.format("%g BPM", math.floor(rec.bpm * 10 + 0.5) / 10) end
  bits[#bits + 1] = map_name(Lib.map_of(rec.folder))
  local where = Pf.basename(folder)
  local sub = Pf.dirname(rel)
  if sub ~= "." then where = where .. "/" .. sub end
  bits[#bits + 1] = where
  if r.start_bar > 0 and not C.get("whole_groove") then bits[#bits + 1] = "from bar " .. (r.start_bar + 1) end
  local details = table.concat(bits, "  ·  ")
  ImGui.DrawList_AddTextEx(dl, ImGui.GetFont(ctx), small, lx, y + ITEM_H - 8 - small, T.c.muted,
    elide_middle(details, (right - lx) * st.fs / small))
end

local function draw_results(h)
  ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, T.c.surface)
  ImGui.PushStyleColor(ctx, ImGui.Col_Border, T.c.border)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowPadding, 4, 4)
  local visible = ImGui.BeginChild(ctx, "##results", 0, h, ImGui.ChildFlags_Borders)
  ImGui.PopStyleVar(ctx)
  ImGui.PopStyleColor(ctx, 2)
  if not visible then return end
  if #st.shown == 0 then
    ImGui.Dummy(ctx, 0, 4)
    ImGui.Indent(ctx, 8)
    local s
    if st.search then s = "Searching…"
    elseif not st.searched then s = "Draw or tap a beat, then click Find Matches: the closest grooves are listed here."
    elseif #st.results > 0 then s = "No matches pass the filter."
    else s = "No matches. Try with the hi-hat off, fills on, or any tempo." end
    ImGui.TextDisabled(ctx, s)
    ImGui.Unindent(ctx, 8)
  else
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 0, 0)
    ImGui.ListClipper_Begin(clipper, #st.shown, ITEM_H)
    if st.scroll then
      local k = shown_index(st.sel)
      if k then ImGui.ListClipper_IncludeItemByIndex(clipper, k - 1) end
    end
    while ImGui.ListClipper_Step(clipper) do
      local a, z = ImGui.ListClipper_GetDisplayRange(clipper)
      for k = a + 1, z do draw_result_row(k) end
    end
    ImGui.PopStyleVar(ctx)
  end
  ImGui.EndChild(ctx)
end

local function draw_preview_row()
  local r = st.sel
  local playing = r ~= nil and Pv.playing and Pv.key == r.rec.path
  if icon_button("preview", playing and "stop" or "play", playing and "Stop" or "Preview", 110,
      { disabled = r == nil, on = playing }) then
    preview_result(r, true)
  end
  ImGui.SameLine(ctx, 0, 14)
  label_text("Loop")
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 140)
  local ch, v = ImGui.Combo(ctx, "##scope", C.get("whole_groove") and 1 or 0, "Matched bars\0Whole groove\0")
  if ch then
    C.set("whole_groove", v == 1)
    if playing then preview_result(r) end
  end
  ImGui.SetItemTooltip(ctx, "What a groove's preview plays, and what Insert puts on the track")
  ImGui.SameLine(ctx)
  local c2, v2 = ImGui.Checkbox(ctx, "Groove's own tempo", C.get("own_tempo"))
  if c2 then
    C.set("own_tempo", v2)
    if playing then Pv.set_bpm((v2 and r.rec.bpm) or st.beat.bpm) end
  end
  ImGui.SetItemTooltip(ctx, "Off: every groove plays at the beat's BPM, which makes them easier to compare")
  ImGui.SameLine(ctx, 0, 14)
  ImGui.BeginDisabled(ctx, r == nil)
  if ImGui.Button(ctx, "Insert") then insert_result(r, st.track, reaper.GetCursorPosition()) end
  ImGui.SetItemTooltip(ctx, "At the edit cursor on the selected track (or double-click the groove, or drag it " ..
    "onto a track)")
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Fill time selection") then fill_time_selection(r) end
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx, 0, 14)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.TextDisabled(ctx, st.msg)
end

local function draw_finder()
  draw_header()
  ImGui.Spacing(ctx)
  draw_transport()
  draw_pattern_row()
  ImGui.Spacing(ctx)
  draw_grid()
  draw_hint()
  ImGui.Spacing(ctx)
  draw_search_row()
  ImGui.SetNextItemWidth(ctx, -1)
  local ch, txt = ImGui.InputTextWithHint(ctx, "##filter", "Filter by name, score (e.g. >80) or BPM (e.g. 120-140)",
    st.filter)
  if ch then
    st.filter = txt
    apply_filter()
  end
  local _, avail_h = ImGui.GetContentRegionAvail(ctx)
  draw_results(math.max(80, avail_h - ImGui.GetFrameHeightWithSpacing(ctx)))
  draw_preview_row()
end

---------------------------------------------------------------- drawing: library
local function draw_library_tab()
  ImGui.SeparatorText(ctx, "Groove folders")
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, T.c.muted)
  ImGui.TextWrapped(ctx, "Folders of .mid groove files (subfolders included). Pick the drum map each folder was " ..
    "written with, so its kick, snare and hi-hat are recognised and remapped to your drum plugin.")
  ImGui.PopStyleColor(ctx)
  ImGui.Spacing(ctx)
  ImGui.PushStyleColor(ctx, ImGui.Col_Button, T.c.accent_surface)
  if ImGui.Button(ctx, "Add folders…", 160, 0) then Browser.open() end
  ImGui.PopStyleColor(ctx)
  ImGui.SameLine(ctx)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.TextDisabled(ctx, "Search the whole computer by folder name, browse, or list every folder with MIDI files.")
  ImGui.Spacing(ctx)
  local ids = D.ids()
  local remove = nil
  if #Lib.folders > 0 and ImGui.BeginTable(ctx, "folders", 4, ImGui.TableFlags_RowBg | ImGui.TableFlags_BordersInnerV |
      ImGui.TableFlags_BordersOuter) then
    ImGui.TableSetupColumn(ctx, "Folder", ImGui.TableColumnFlags_WidthStretch)
    ImGui.TableSetupColumn(ctx, "Drum map", ImGui.TableColumnFlags_WidthFixed, 190)
    ImGui.TableSetupColumn(ctx, "Grooves", ImGui.TableColumnFlags_WidthFixed, 70)
    ImGui.TableSetupColumn(ctx, "", ImGui.TableColumnFlags_WidthFixed, 80)
    ImGui.TableHeadersRow(ctx)
    for i, f in ipairs(Lib.folders) do
      ImGui.PushID(ctx, "f" .. i)
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      ImGui.AlignTextToFramePadding(ctx)
      ImGui.Text(ctx, f.path)
      ImGui.TableNextColumn(ctx)
      ImGui.SetNextItemWidth(ctx, -1)
      local ch, ni = ImGui.Combo(ctx, "##map", index_of(ids, f.map) - 1, combo_items(ids, map_name))
      if ch then
        Lib.set_folder_map(i, ids[ni + 1])
        st.msg = "Map changed: click Rescan."
      end
      ImGui.TableNextColumn(ctx)
      ImGui.AlignTextToFramePadding(ctx)
      ImGui.Text(ctx, tostring(Lib.count(f.path)))
      ImGui.TableNextColumn(ctx)
      if ImGui.Button(ctx, "Remove", -1, 0) then remove = i end
      ImGui.PopID(ctx)
    end
    ImGui.EndTable(ctx)
  end
  if remove then Lib.remove_folder(remove) end
  ImGui.Spacing(ctx)
  local scanning = Lib.scan and not Lib.scan.done
  ImGui.BeginDisabled(ctx, scanning or #Lib.folders == 0)
  if ImGui.Button(ctx, "Rescan") then Lib.start_scan() end
  ImGui.EndDisabled(ctx)
  ImGui.SetItemTooltip(ctx, "Read new and changed files (unchanged ones are kept)")
  ImGui.SameLine(ctx)
  if Lib.scan and scanning and Lib.scan.total > 0 then
    ImGui.ProgressBar(ctx, Lib.scan.files / Lib.scan.total, 320, 0, Lib.scan.status)
  else
    ImGui.AlignTextToFramePadding(ctx)
    ImGui.TextDisabled(ctx, Lib.scan and Lib.scan.status or string.format("%s indexed.",
      plural(#Lib.records, "groove")))
  end
  if st.msg ~= "" then
    ImGui.Spacing(ctx)
    ImGui.TextDisabled(ctx, st.msg)
  end
end

---------------------------------------------------------------- drawing: settings
local function lane_row(kind, lane)
  local k = (kind == "key" and "keys_" or "midi_") .. lane
  ImGui.PushID(ctx, k)
  label_text(P.LANE_LABEL[lane])
  ImGui.SameLine(ctx, 130)
  ImGui.SetNextItemWidth(ctx, 180)
  local ch, v = ImGui.InputText(ctx, "##v", C.get(k))
  if ch then
    C.set(k, v)
    Tap.reload()
  end
  ImGui.SameLine(ctx)
  local learning = Tap.learn and Tap.learn.kind == kind and Tap.learn.lane == lane
  if toggle_button(learning and (kind == "key" and "Press a key…" or "Hit a pad…") or "Learn", learning, 110) then
    Tap.learn = (not learning) and { kind = kind, lane = lane } or nil
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Default") then
    C.set(k, C.defaults[k])
    Tap.reload()
  end
  ImGui.PopID(ctx)
end

local function draw_maps()
  local ids = D.ids()
  ImGui.SetNextItemWidth(ctx, 220)
  local ch, ni = ImGui.Combo(ctx, "Map to edit", index_of(ids, st.map_edit) - 1, combo_items(ids, map_name))
  if ch then st.map_edit = ids[ni + 1] end
  local m = D.get(st.map_edit)
  if not m then return end
  if m.verified == false then
    ImGui.TextColored(ctx, T.c.warn, "Not verified: compare with the plugin's own mapping page, and check by ear " ..
      "(click the lane names on the Finder tab).")
  end
  ImGui.TextDisabled(ctx, "MIDI notes per articulation, comma-separated; the first is the one written. Empty = use " ..
    "the fallback (e.g. rimshot → snare).")
  local ov = D.overrides[st.map_edit] or {}
  local changed = false
  if ImGui.BeginTable(ctx, "maptable", 2, ImGui.TableFlags_RowBg) then
    ImGui.TableSetupColumn(ctx, "Articulation", ImGui.TableColumnFlags_WidthFixed, 170)
    ImGui.TableSetupColumn(ctx, "Notes", ImGui.TableColumnFlags_WidthStretch)
    for _, art in ipairs(D.ARTICULATIONS) do
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      ImGui.AlignTextToFramePadding(ctx)
      ImGui.Text(ctx, art[2])
      ImGui.TableNextColumn(ctx)
      local list = m.notes[art[1]] or {}
      local t = {}
      for i, n in ipairs(list) do t[i] = tostring(n) end
      ImGui.SetNextItemWidth(ctx, 170)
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
  ImGui.SeparatorText(ctx, "Tapping")
  local c0, v0 = ImGui.Checkbox(ctx, "Find the tempo of free taps", C.get("tap_detect"))
  if c0 then C.set("tap_detect", v0) end
  ImGui.SetItemTooltip(ctx, "Off: free taps are placed at the BPM set on the Finder tab, the first kick on beat 1")
  ImGui.SetNextItemWidth(ctx, 100)
  local gi = index_of(GRID_ITEMS, C.get("grid")) - 1
  local cg, ng = ImGui.Combo(ctx, "Grid for tapped beats", gi, combo_items(GRID_ITEMS))
  if cg then C.set("grid", GRID_ITEMS[ng + 1]) end
  ImGui.SetItemTooltip(ctx, "auto: 16ths, 32nds when there is double kick, 16th triplets when the taps swing")
  ImGui.TextDisabled(ctx, string.format("A pause of %d seconds starts a new beat.", TAKE_GAP))
  ImGui.SeparatorText(ctx, "Computer keyboard (key names, e.g. F, D, Semicolon)")
  for _, lane in ipairs(P.LANES) do lane_row("key", lane) end
  ImGui.SeparatorText(ctx, "MIDI pads / e-drums (note numbers)")
  if not Tap.midi_available() then
    ImGui.TextColored(ctx, T.c.warn, "This REAPER version has no MIDI input history (MIDI_GetRecentInputEvent).")
  end
  ImGui.TextDisabled(ctx, "The pad's MIDI input must be enabled in REAPER > Settings > MIDI > MIDI Inputs. No track " ..
    "arming needed.")
  for _, lane in ipairs(P.LANES) do lane_row("midi", lane) end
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
local TABS = {
  { "Finder", draw_finder },
  { "Library", draw_library_tab },
  { "Settings", draw_settings_tab },
}

function M.init(imgui)
  ImGui = imgui
  ctx = ImGui.CreateContext("TapGroove")
  font_bold = ImGui.CreateFont("sans-serif", ImGui.FontFlags_Bold)
  ImGui.Attach(ctx, font_bold)
  clipper = ImGui.CreateListClipper(ctx)
  Browser.init(ImGui, ctx)
  ImGui.Attach(ctx, clipper)
  load_overrides()
  Tap.init(ImGui)
  Pv.init()
  Lib.load()
  update_track()
  load_beat()
end

function M.shutdown()
  if st.dirty then save_beat() end
  Pv.shutdown()
  Browser.shutdown()
end

-- One frame. Returns false when the window was closed.
function M.frame()
  local now = reaper.time_precise()
  update_track()
  Tap.poll_midi()
  route_taps()
  flash_playback()
  Lib.tick(0.02)
  tick_search()
  if st.dirty and not st.paint and now - st.saved_at > 1 then
    save_beat()
    st.saved_at = now
  end

  T.push(ImGui, ctx)
  ImGui.SetNextWindowSize(ctx, 1100, 800, ImGui.Cond_FirstUseEver)
  ImGui.SetNextWindowSizeConstraints(ctx, 860, 600, 100000, 100000)
  local visible, open = ImGui.Begin(ctx, "TapGroove", true, ImGui.WindowFlags_NoCollapse)
  if visible then
    st.fs = ImGui.GetFontSize(ctx)
    local browsing = Browser.is_open()
    if not browsing then Tap.poll_keys(ctx) end
    route_taps()
    if not browsing then handle_keys() end
    if ImGui.BeginTabBar(ctx, "tabs") then
      for _, tab in ipairs(TABS) do
        local flags = st.tab_select == tab[1] and ImGui.TabItemFlags_SetSelected or ImGui.TabItemFlags_None
        if ImGui.BeginTabItem(ctx, tab[1], nil, flags) then
          ImGui.Spacing(ctx)
          tab[2]()
          ImGui.EndTabItem(ctx)
        end
      end
      st.tab_select = nil
      ImGui.EndTabBar(ctx)
    end
    local added = Browser.draw()
    if added then st.msg = added end
    finish_drag()
    ImGui.End(ctx)
  end
  T.pop(ImGui, ctx)
  for lane, f in pairs(st.flash) do st.flash[lane] = f > 0.02 and f * 0.85 or 0 end
  return open
end

return M
