-- TapGroove: taps from the computer keyboard and MIDI pads / e-drums.
-- A tap: { t = seconds (time_precise clock), lane = "kick"|"snare"|"hat", vel = 1..127, qn = project QN or nil,
--          src = "key"|"midi" }.
-- qn is set when the transport was playing (taps placed straight onto the project's grid).
-- New taps queue up in M.fresh; the UI takes them every frame (M.take).

local C = require("config")

local M = {}

M.fresh = {}        -- taps the UI hasn't taken yet
M.learn = nil       -- { kind = "key"|"midi", lane = ... } while waiting for a key or pad to learn

local ImGui
local keys = {}     -- lane -> { ImGui key code, ... }
local key_names = {}
local notes = {}    -- MIDI note -> lane
local midi_seq = nil

-- Keys that can be learned (ImGui key names without "Key_"). Space, Enter and the arrows are TapGroove's own.
local LEARNABLE = {}
for c in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"):gmatch(".") do LEARNABLE[#LEARNABLE + 1] = c end
for _, k in ipairs({ "Semicolon", "Apostrophe", "Comma", "Period", "Slash", "LeftBracket", "RightBracket",
  "Backslash", "GraveAccent", "Minus", "Equal", "Tab", "LeftShift", "RightShift", "Keypad0", "Keypad1", "Keypad2",
  "Keypad3", "Keypad4", "Keypad5", "Keypad6", "Keypad7", "Keypad8", "Keypad9" }) do
  LEARNABLE[#LEARNABLE + 1] = k
end

function M.init(imgui)
  ImGui = imgui
  M.reload()
end

-- Re-read the key and MIDI assignments from the settings.
function M.reload()
  keys, key_names, notes = {}, {}, {}
  for _, lane in ipairs({ "kick", "snare", "hat" }) do
    keys[lane], key_names[lane] = {}, {}
    for _, name in ipairs(C.list("keys_" .. lane)) do
      local code = rawget(ImGui, "Key_" .. name) -- (a plain index raises an error for a name ImGui doesn't have)
      if code then
        keys[lane][#keys[lane] + 1] = code
        key_names[lane][#key_names[lane] + 1] = name
      end
    end
    for _, n in ipairs(C.list("midi_" .. lane, true)) do notes[n] = lane end
  end
end

function M.key_names(lane) return key_names[lane] or {} end

local function add(lane, t, vel, qn, src)
  M.fresh[#M.fresh + 1] = { t = t, lane = lane, vel = vel or 100, qn = qn, src = src }
end

-- The taps since the last call, oldest first.
function M.take()
  local f = M.fresh
  M.fresh = {}
  return f
end

-- Project QN under the play cursor if the transport is playing (what you hear), else nil.
local function play_qn()
  if reaper.GetPlayState() & 1 == 1 then
    return reaper.TimeMap2_timeToQN(0, reaper.GetPlayPosition())
  end
  return nil
end

-- Keyboard: call once per frame inside the window (keys reach ImGui only while it has focus).
function M.poll_keys(ctx)
  if M.learn and M.learn.kind == "key" then
    for _, name in ipairs(LEARNABLE) do
      local code = rawget(ImGui, "Key_" .. name)
      if code and ImGui.IsKeyPressed(ctx, code, false) then
        local list = C.list("keys_" .. M.learn.lane)
        local have = false
        for _, k in ipairs(list) do if k == name then have = true end end
        if not have then list[#list + 1] = name end
        C.set_list("keys_" .. M.learn.lane, list)
        M.learn = nil
        M.reload()
        return
      end
    end
    return
  end
  if ImGui.IsAnyItemActive(ctx) then return end -- typing in a text field, or drawing on the grid
  local now = reaper.time_precise()
  local qn = nil
  for lane, codes in pairs(keys) do
    for _, code in ipairs(codes) do
      if ImGui.IsKeyPressed(ctx, code, false) then
        qn = qn or play_qn()
        add(lane, now, 100, qn, "key")
      end
    end
  end
end

-- MIDI input (REAPER's global input history: works without arming a track; timestamps are sample-accurate).
local function srate()
  local ok, s = reaper.GetAudioDeviceInfo("SRATE")
  return (ok and tonumber(s)) or 48000
end

function M.midi_available()
  return reaper.MIDI_GetRecentInputEvent ~= nil
end

function M.poll_midi()
  if not reaper.MIDI_GetRecentInputEvent then return end
  local seq0 = reaper.MIDI_GetRecentInputEvent(0) -- latches the newest event
  if midi_seq == nil then midi_seq = seq0 return end -- first call: ignore what came before
  if seq0 == 0 or seq0 == midi_seq then return end
  local now = reaper.time_precise()
  local sr = srate()
  local new = {}
  local idx = 0
  while true do
    local seq, buf, ts, _, proj_pos = reaper.MIDI_GetRecentInputEvent(idx)
    if seq == 0 or seq == midi_seq then break end
    new[#new + 1] = { buf = buf, ts = ts, pos = proj_pos }
    idx = idx + 1
    if idx > 256 then break end
  end
  midi_seq = seq0
  for i = #new, 1, -1 do -- oldest first
    local e = new[i]
    local st, n, v = e.buf:byte(1, 3)
    if st and (st & 0xF0) == 0x90 and v and v > 0 then
      if M.learn and M.learn.kind == "midi" then
        local list = C.list("midi_" .. M.learn.lane, true)
        local have = false
        for _, k in ipairs(list) do if k == n then have = true end end
        if not have then list[#list + 1] = n end
        -- a note belongs to one lane only
        for _, other in ipairs({ "kick", "snare", "hat" }) do
          if other ~= M.learn.lane then
            local ol, keep = C.list("midi_" .. other, true), {}
            for _, k in ipairs(ol) do if k ~= n then keep[#keep + 1] = k end end
            C.set_list("midi_" .. other, keep)
          end
        end
        C.set_list("midi_" .. M.learn.lane, list)
        M.learn = nil
        M.reload()
      elseif notes[n] then
        local qn = nil
        if e.pos and e.pos >= 0 then qn = reaper.TimeMap2_timeToQN(0, e.pos) end
        add(notes[n], now + e.ts / sr, v, qn, "midi")
      end
    end
  end
end

return M
