--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/edit.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Formatter for edit_file, undo_edit, and create_file tool calls.
===============================================================================
--]]

local helpers = require("codecompanion.amp.tool_formatters.helpers")

local M = {}

---Extract the diff string from a tool result content.
---
---Amp tool results use two content formats:
---  edit_file: JSON-decoded table with a "diff" key (string)
---  undo_edit: plain string containing the diff
---
---@param content any
---@return string|nil
local function extract_edit_diff(content)
  local raw
  if type(content) == "string" then
    raw = content
  elseif type(content) == "table" and type(content.diff) == "string" then
    raw = content.diff
  end
  if not raw then
    return nil
  end

  if raw:sub(-1) ~= "\n" then
    raw = raw .. "\n"
  end
  return raw
end

---Format the descriptive text for an edit/create tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local name = tool_call.name or "unknown"
  local display = helpers.friendly_name(name)
  local file_path = tool_call.input and tool_call.input.path or ""
  local display_path = file_path ~= "" and helpers.short_path(file_path) or ""
  if display_path ~= "" then
    return string.format("%s: %s", display, display_path)
  end
  return display
end

---Format tool call message for an edit/create tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  local name = tool_call.name or "unknown"
  local display = helpers.friendly_name(name)
  local status = tool_call.status or "in_progress"

  if name == "edit_file" or name == "undo_edit" then
    local file_path = tool_call.input and tool_call.input.path or ""
    local display_path = file_path ~= "" and helpers.short_path(file_path) or ""

    if status == "completed" and tool_call.content then
      local diff = extract_edit_diff(tool_call.content)
      if diff then
        return diff, true
      end
    end

    if display_path ~= "" then
      return string.format("%s: %s", display, display_path), false
    end
    return display, false
  end

  -- create_file
  local file_path = tool_call.input and tool_call.input.path or ""
  local display_path = file_path ~= "" and helpers.short_path(file_path) or ""
  if display_path ~= "" then
    return string.format("%s: %s", display, display_path), false
  end
  return display, false
end

return M
