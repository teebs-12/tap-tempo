-- TapGroove: OS-specific helpers (paths, files). Adapted from Throw Editor's platform.lua.

local M = {}

local os_name = reaper.GetOS() -- "Win32"/"Win64"/"OSX32"/"OSX64"/"macOS-arm64"/"Other" (Linux)
M.os_name = os_name
M.is_windows = os_name:find("^Win") ~= nil
M.is_mac = os_name:find("^OSX") ~= nil or os_name:find("^macOS") ~= nil
M.is_linux = not M.is_windows and not M.is_mac
M.sep = M.is_windows and "\\" or "/"

-- Join path parts with the OS separator, without doubling separators.
function M.join(...)
  local out = nil
  for _, part in ipairs({ ... }) do
    if part and part ~= "" then
      if not out then
        out = part
      else
        out = out:gsub("[/\\]+$", "") .. M.sep .. part:gsub("^[/\\]+", "")
      end
    end
  end
  return out or ""
end

function M.dirname(path)
  return path:match("^(.*)[/\\][^/\\]*$") or "."
end

function M.basename(path)
  return path:match("([^/\\]+)$") or path
end

function M.file_exists(path)
  return path ~= nil and path ~= "" and reaper.file_exists(path)
end

function M.read_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

function M.write_file(path, data)
  local f, err = io.open(path, "wb")
  if not f then return false, err end
  f:write(data)
  f:close()
  return true
end

-- Size of a file in bytes, or nil (used to notice changed library files without a stat API).
function M.file_size(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local n = f:seek("end")
  f:close()
  return n
end

function M.mkdir(path)
  reaper.RecursiveCreateDirectory(path, 0)
  return true
end

-- TapGroove's data folder in REAPER's resource path (index cache, error log).
function M.data_dir()
  local dir = M.join(reaper.GetResourcePath(), "Data", "TapGroove")
  M.mkdir(dir)
  return dir
end

return M
