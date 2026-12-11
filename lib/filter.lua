-- TapGroove: the results filter. Space-separated terms, all of which must match:
--   >80  >=80  <50  <=50   the match score, in percent
--   120-140                the groove's tempo (BPM)
--   anything else          part of the groove's name or folder (or its half-time / double-time label)
-- Pure Lua, unit-tested offline.

local M = {}

local function compare(op, v)
  if op == ">" then return function(x) return x > v end end
  if op == ">=" then return function(x) return x >= v end end
  if op == "<" then return function(x) return x < v end end
  return function(x) return x <= v end
end

-- The text a word is looked for in: the library folder's name, the path below it, and the result's label.
local function haystack(r)
  local rec = r.rec
  local folder = rec.folder or ""
  local rel = (folder ~= "" and rec.path:sub(1, #folder) == folder) and rec.path:sub(#folder + 2) or rec.path
  return ((folder:match("([^/\\]+)$") or "") .. "/" .. rel .. " " .. (r.label or "")):lower()
end

-- A test for results ({ score = 0..1, label, rec = { path, folder, bpm } }), or nil if the text has no terms.
function M.compile(text)
  local tests = {}
  for term in (text or ""):lower():gmatch("%S+") do
    local op, num = term:match("^([<>]=?)(%d+%.?%d*)%%?$")
    local lo, hi = term:match("^(%d+%.?%d*)%-(%d+%.?%d*)$")
    if op then
      local ok = compare(op, tonumber(num) / 100)
      tests[#tests + 1] = function(r) return ok(r.score) end
    elseif lo then
      lo, hi = tonumber(lo), tonumber(hi)
      if lo > hi then lo, hi = hi, lo end
      tests[#tests + 1] = function(r)
        local bpm = r.rec.bpm
        return bpm ~= nil and bpm >= lo - 0.5 and bpm <= hi + 0.5
      end
    else
      tests[#tests + 1] = function(r) return haystack(r):find(term, 1, true) ~= nil end
    end
  end
  if #tests == 0 then return nil end
  return function(r)
    for _, t in ipairs(tests) do
      if not t(r) then return false end
    end
    return true
  end
end

return M
