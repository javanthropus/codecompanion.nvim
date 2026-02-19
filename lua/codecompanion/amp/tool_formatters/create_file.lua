--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/create_file.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Formatter for create_file tool calls.
===============================================================================
--]]

local helpers = require("codecompanion.amp.tool_formatters.helpers")

local M = {}

---Format the descriptive text for a create_file tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local name = tool_call.name or "unknown"
  local display = helpers.friendly_name(name)
  local file_path = tool_call.input and tool_call.input.path or ""
  local display_path = file_path ~= "" and helpers.short_path(file_path) or ""
  if display_path ~= "" then
    return string.format("%s `%s`", display, display_path)
  end
  return display
end

---Format tool call message for a create_file tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  local display = helpers.friendly_name(tool_call.name or "unknown")
  local file_path = tool_call.input and tool_call.input.path or ""
  local display_path = file_path ~= "" and helpers.short_path(file_path) or ""
  local file_content = tool_call.input and tool_call.input.content

  if file_content and file_content ~= "" then
    local lang = file_path:match("%.([^%.]+)$") or ""
    local fenced = "````" .. lang .. "\n" .. file_content
    if fenced:sub(-1) ~= "\n" then
      fenced = fenced .. "\n"
    end
    fenced = fenced .. "````\n"
    return fenced, true
  end

  if display_path ~= "" then
    return string.format("%s `%s`", display, display_path), false
  end
  return display, false
end

return M
