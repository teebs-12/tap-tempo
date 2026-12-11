-- TapGroove: the window's look: flat and dark, one accent colour, one colour per drum lane (used on the grid and in
-- the results' pictures alike). Colours are ImGui's 0xRRGGBBAA.

local M = {}

local function rgb(hex, a) return (tonumber(hex:sub(2), 16) << 8) | (a or 0xFF) end

M.c = {
  bg = rgb("#1e1e1e"), surface = rgb("#262626"), surface2 = rgb("#2b2b2b"), surface3 = rgb("#333333"),
  border = rgb("#3a3a3a"), border_light = rgb("#444444"),
  text = rgb("#dddddd"), muted = rgb("#909090"), disabled = rgb("#666666"), white = rgb("#ffffff"),
  accent = rgb("#3ddc84"), accent_surface = rgb("#2c4a3a"), hover = rgb("#3a3a3a"),
  cell = rgb("#2b2b2b"), cell_beat = rgb("#3a3a3a"), bar_line = rgb("#dddddd"),
  score_low = rgb("#c8c8c8"), warn = rgb("#ffb04a"),
  mute_bg = rgb("#5c2a2a"), mute_fg = rgb("#ff6b6b"), solo_bg = rgb("#1a4a3a"), solo_fg = rgb("#4ecdc4"),
}
M.lane = { kick = rgb("#ff8a5c"), snare = rgb("#ffd166"), hat = rgb("#4cc9f0") }

-- Colour with its red, green and blue multiplied by f (lighter above 1, darker below).
function M.scale(col, f)
  local function ch(shift) return math.min(255, math.floor(((col >> shift) & 0xFF) * f + 0.5)) end
  return (ch(24) << 24) | (ch(16) << 16) | (ch(8) << 8) | (col & 0xFF)
end

-- Colour with alpha a (0..1).
function M.alpha(col, a)
  return (col & 0xFFFFFF00) | math.max(0, math.min(255, math.floor(a * 255 + 0.5)))
end

local colors, vars

local function build(ImGui)
  local c = M.c
  colors = {
    { ImGui.Col_WindowBg, c.bg }, { ImGui.Col_ChildBg, 0 }, { ImGui.Col_PopupBg, c.surface },
    { ImGui.Col_Border, c.border_light }, { ImGui.Col_Text, c.text }, { ImGui.Col_TextDisabled, c.muted },
    { ImGui.Col_FrameBg, c.surface2 }, { ImGui.Col_FrameBgHovered, c.hover }, { ImGui.Col_FrameBgActive, c.surface3 },
    { ImGui.Col_TitleBg, c.surface }, { ImGui.Col_TitleBgActive, c.surface3 }, { ImGui.Col_TitleBgCollapsed, c.surface },
    { ImGui.Col_Button, c.surface2 }, { ImGui.Col_ButtonHovered, c.hover }, { ImGui.Col_ButtonActive, c.surface3 },
    { ImGui.Col_Header, c.accent_surface }, { ImGui.Col_HeaderHovered, c.hover },
    { ImGui.Col_HeaderActive, c.accent_surface },
    { ImGui.Col_Tab, c.surface }, { ImGui.Col_TabHovered, c.hover }, { ImGui.Col_TabSelected, c.surface3 },
    { ImGui.Col_TabSelectedOverline, c.accent }, { ImGui.Col_TabDimmed, c.surface },
    { ImGui.Col_TabDimmedSelected, c.surface3 }, { ImGui.Col_TabDimmedSelectedOverline, c.accent },
    { ImGui.Col_CheckMark, c.accent }, { ImGui.Col_SliderGrab, c.accent }, { ImGui.Col_SliderGrabActive, c.accent },
    { ImGui.Col_Separator, c.border }, { ImGui.Col_PlotHistogram, c.accent },
    { ImGui.Col_TextSelectedBg, c.accent_surface }, { ImGui.Col_NavCursor, c.accent },
    { ImGui.Col_DragDropTarget, c.accent },
    { ImGui.Col_ScrollbarBg, c.bg }, { ImGui.Col_ScrollbarGrab, c.border_light },
    { ImGui.Col_ScrollbarGrabHovered, rgb("#555555") }, { ImGui.Col_ScrollbarGrabActive, rgb("#666666") },
    { ImGui.Col_TableHeaderBg, c.surface }, { ImGui.Col_TableBorderStrong, c.border },
    { ImGui.Col_TableBorderLight, c.border }, { ImGui.Col_TableRowBg, 0 }, { ImGui.Col_TableRowBgAlt, c.surface },
    { ImGui.Col_ResizeGrip, 0 }, { ImGui.Col_ResizeGripHovered, c.border_light },
    { ImGui.Col_ResizeGripActive, c.accent },
  }
  vars = {
    { ImGui.StyleVar_WindowPadding, 12, 10 }, { ImGui.StyleVar_FramePadding, 10, 5 },
    { ImGui.StyleVar_ItemSpacing, 6, 6 }, { ImGui.StyleVar_ItemInnerSpacing, 6, 4 },
    { ImGui.StyleVar_FrameRounding, 4 }, { ImGui.StyleVar_FrameBorderSize, 1 }, { ImGui.StyleVar_GrabRounding, 3 },
    { ImGui.StyleVar_ChildRounding, 4 }, { ImGui.StyleVar_PopupRounding, 4 }, { ImGui.StyleVar_ScrollbarRounding, 4 },
    { ImGui.StyleVar_ScrollbarSize, 12 }, { ImGui.StyleVar_TabRounding, 0 }, { ImGui.StyleVar_WindowRounding, 0 },
  }
end

-- Push the theme (before ImGui.Begin) and pop it (after ImGui.End).
function M.push(ImGui, ctx)
  if not colors then build(ImGui) end
  for _, c in ipairs(colors) do ImGui.PushStyleColor(ctx, c[1], c[2]) end
  for _, v in ipairs(vars) do ImGui.PushStyleVar(ctx, v[1], v[2], v[3]) end
end

function M.pop(ImGui, ctx)
  ImGui.PopStyleVar(ctx, #vars)
  ImGui.PopStyleColor(ctx, #colors)
end

return M
