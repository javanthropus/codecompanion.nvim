--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/read.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Formatter for Read tool calls.
===============================================================================
--]]

local helpers = require("codecompanion.amp.tool_formatters.helpers")

local M = {}

---Format the descriptive text for a Read tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local display = helpers.friendly_name(tool_call.name or "unknown")
  local file_path = tool_call.input and tool_call.input.path or ""
  local display_path = file_path ~= "" and helpers.short_path(file_path) or ""
  if display_path ~= "" then
    return string.format("%s `%s`", display, display_path)
  end
  return display
end

---Format tool call message for a Read tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  return M.format_description(tool_call), false
end

return M
