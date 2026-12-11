-- Shared test helpers: module path, assertions, a seeded random generator (same on Lua 5.3 and 5.4).
package.path = "lib/?.lua;maps/?.lua;" .. package.path

local H = {}
local failures = 0

function H.check(cond, msg)
  if not cond then
    failures = failures + 1
    io.write("  FAIL: ", msg, "\n")
  end
end

function H.near(a, b, tol, msg)
  H.check(math.abs(a - b) <= tol, string.format("%s: got %.4f, want %.4f +/- %.4f", msg, a, b, tol))
end

function H.done()
  if failures > 0 then
    io.write(failures, " failure(s)\n")
    os.exit(1)
  end
end

-- Park-Miller LCG: deterministic across Lua versions.
function H.rng(seed)
  local s = seed
  return function()
    s = (s * 16807) % 2147483647
    return s / 2147483647
  end
end

return H
