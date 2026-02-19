--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/glob.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Formatter for glob (file pattern matching) tool calls.
===============================================================================
--]]

local helpers = require("codecompanion.amp.tool_formatters.helpers")

local M = {}

---Format the descriptive text for a glob tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local display = helpers.friendly_name(tool_call.name or "unknown")
  local input = tool_call.input
  if input and type(input) == "table" then
    local pattern = input.filePattern or input.pattern or ""
    if pattern ~= "" then
      return string.format("%s `%s`", display, pattern)
    end
  end
  return display
end

---Format tool call message for a glob tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  return M.format_description(tool_call), false
end

return M
