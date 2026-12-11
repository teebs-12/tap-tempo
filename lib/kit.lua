-- TapGroove: the drum kit picture (layout and pad art from DRUMix), drawn with ImGui; pads flash when hit.

local M = {}

-- DRUMix's kit (src/drumgeometry.h kPads), on its 760 x 356 kit canvas.
M.CANVAS_W, M.CANVAS_H = 760, 356
M.PADS = {
  { name = "Kick", hex = true, x = 365, y = 245, r = 62, sprite = "hex62", lane = "kick", art = "kick" },
  { name = "Snare", hex = true, x = 215, y = 245, r = 54, sprite = "hex54", lane = "snare", art = "snare" },
  { name = "Tom 1", hex = true, x = 295, y = 115, r = 48, sprite = "hex48", art = "tom1" },
  { name = "Tom 2", hex = true, x = 435, y = 115, r = 48, sprite = "hex48", art = "tom2" },
  { name = "Floor Tom", hex = true, x = 520, y = 270, r = 54, sprite = "hex54", art = "tom3" },
  { name = "Hi-Hat", hex = false, x = 88, y = 225, r = 46, sprite = "cym46", lane = "hat", art = "hh_closed" },
  { name = "Crash 1", hex = false, x = 105, y = 95, r = 52, sprite = "cym52", art = "crash1" },
  { name = "Crash 2", hex = false, x = 585, y = 85, r = 52, sprite = "cym52", art = "crash2" },
  { name = "Ride", hex = false, x = 650, y = 215, r = 58, sprite = "cym58", art = "ride" },
}
local PAD_MARGIN = 14 -- transparent border baked into DRUMix's sprites

-- articulation -> pad index
local ART_PAD = {
  kick = 1, snare = 2, snare_rim = 2, snare_side = 2, tom1 = 3, tom2 = 4, tom3 = 5, tom4 = 5,
  hh_closed = 6, hh_tip = 6, hh_open = 6, hh_pedal = 6, crash1 = 7, splash = 7, crash2 = 8, china = 8,
  ride = 9, ride_bell = 9,
}
M.LANE_PAD = { kick = 1, snare = 2, hat = 6 }

local HIT_DECAY, HIT_FLOOR = 0.80, 0.06 -- DRUMix's flash fade (per frame)

local ImGui
local images = {}  -- name -> ImGui_Image (or false if missing)
local img_dir
M.flash = {}

function M.init(imgui, script_dir, ctx)
  ImGui = imgui
  img_dir = script_dir .. "img/"
  local function load(name)
    if images[name] ~= nil then return end
    local path = img_dir .. name .. ".png"
    if reaper.file_exists(path) and ImGui.CreateImage then
      local ok, img = pcall(ImGui.CreateImage, path)
      if ok and img then
        ImGui.Attach(ctx, img)
        images[name] = img
        return
      end
    end
    images[name] = false
  end
  load("background")
  for _, p in ipairs(M.PADS) do
    load("pad_" .. p.sprite .. "_base")
    load("pad_" .. p.sprite .. "_hit")
  end
  for i = 1, #M.PADS do M.flash[i] = 0 end
end

-- Pad index for a note in a map (lookup = drummaps.source_lookup(map)).
function M.pad_for_note(lookup, pitch)
  local art = lookup[pitch]
  return art and ART_PAD[art] or nil
end

function M.hit(pad)
  if pad then M.flash[pad] = 1 end
end

-- Draw the kit in a w x h area at the cursor. Returns the index of a clicked pad, or nil.
function M.draw(ctx, w, h)
  local dl = ImGui.GetWindowDrawList(ctx)
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  local s = math.min(w / M.CANVAS_W, h / M.CANVAS_H)
  local ox = x0 + (w - M.CANVAS_W * s) / 2
  local oy = y0 + (h - M.CANVAS_H * s) / 2
  ImGui.InvisibleButton(ctx, "##kit", w, h)
  local clicked_at = nil
  if ImGui.IsItemClicked(ctx, 0) then clicked_at = { ImGui.GetMousePos(ctx) } end

  local bg = images.background
  if bg then
    ImGui.DrawList_AddImage(dl, bg, ox, oy, ox + M.CANVAS_W * s, oy + M.CANVAS_H * s, 0, 0, 1, M.CANVAS_H / 480)
  else
    ImGui.DrawList_AddRectFilled(dl, ox, oy, ox + M.CANVAS_W * s, oy + M.CANVAS_H * s, 0x14171CFF, 6)
  end

  local clicked = nil
  for i, p in ipairs(M.PADS) do
    local cx, cy, r = ox + p.x * s, oy + p.y * s, p.r * s
    local half = (p.r + PAD_MARGIN) * s
    local base, hit = images["pad_" .. p.sprite .. "_base"], images["pad_" .. p.sprite .. "_hit"]
    local f = M.flash[i] or 0
    if base then
      ImGui.DrawList_AddImage(dl, base, cx - half, cy - half, cx + half, cy + half)
      if hit and f > 0 then
        local a = math.floor(f * 255 + 0.5)
        ImGui.DrawList_AddImage(dl, hit, cx - half, cy - half, cx + half, cy + half, 0, 0, 1, 1, 0xFFFFFF00 | a)
      end
    else
      local body = p.hex and 0x181A1FFF or 0x2A2D33FF
      if p.hex then
        ImGui.DrawList_AddNgonFilled(dl, cx, cy, r, body, 6)
        ImGui.DrawList_AddNgon(dl, cx, cy, r, 0x3A3F46FF, 6, 2)
      else
        ImGui.DrawList_AddCircleFilled(dl, cx, cy, r, body)
        ImGui.DrawList_AddCircle(dl, cx, cy, r, 0x3A3F46FF, 0, 2)
      end
      if f > 0 then
        local a = math.floor(f * 200 + 0.5)
        ImGui.DrawList_AddCircleFilled(dl, cx, cy, r * 0.9, 0xFFD24A00 | a)
      end
    end
    local tw = ImGui.CalcTextSize(ctx, p.name)
    ImGui.DrawList_AddText(dl, cx - tw / 2, cy + r + 2 * s, 0xCDD2D7FF, p.name)
    if clicked_at then
      local dx, dy = clicked_at[1] - cx, clicked_at[2] - cy
      if dx * dx + dy * dy <= r * r then clicked = i end
    end
    -- fade (DRUMix: x0.80 per tick until below 0.06)
    if f > 0 then
      f = f * HIT_DECAY
      if f < HIT_FLOOR then f = 0 end
      M.flash[i] = f
    end
  end
  return clicked
end

-- The articulation a pad stands for (for audition).
function M.pad_art(i)
  return M.PADS[i] and M.PADS[i].art
end

M.ART_PAD = ART_PAD

return M
