--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/helpers.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Shared helper functions for Amp tool formatting.
===============================================================================
--]]

local M = {}

---Shorten a file path for display by showing only the last N components.
---@param path string
---@param max_components? number
---@return string
function M.short_path(path, max_components)
  max_components = max_components or 3
  local parts = {}
  for part in path:gmatch("[^/\\]+") do
    table.insert(parts, part)
  end
  if #parts <= max_components then
    return path
  end
  local start = #parts - max_components + 1
  return ".../" .. table.concat(parts, "/", start)
end

---Convert a raw tool name into a presentable display name.
---Names containing underscores are converted: replace "_" with " " and capitalize
---the first letter. Names without underscores are returned as-is.
---@param name string
---@return string
function M.friendly_name(name)
  if not name:find("_") then
    return name
  end
  local s = name:gsub("_", " ")
  return s:sub(1, 1):upper() .. s:sub(2)
end

---Truncate an array of lines to a maximum count, appending a notice if truncated.
---
---@param lines string[] Array of output lines
---@param max_lines number Maximum number of lines to keep
---@return string[] truncated_lines
---@return boolean was_truncated
function M.truncate_lines(lines, max_lines)
  if #lines <= max_lines then
    return lines, false
  end
  local truncated = {}
  for i = 1, max_lines do
    truncated[i] = lines[i]
  end
  table.insert(truncated, string.format("... (%d lines truncated)", #lines - max_lines))
  return truncated, true
end

return M
