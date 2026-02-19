--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/task.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Formatter for Task tool calls.
===============================================================================
--]]

local helpers = require("codecompanion.amp.tool_formatters.helpers")

local M = {}

---Extract a short summary from Task input.
---Prefers description, falls back to first line of prompt.
---@param input table
---@return string|nil
local function task_summary(input)
  local description = input.description or ""
  if description ~= "" then
    local first_line = description:match("^([^\n]+)") or description
    if #first_line > 100 then
      first_line = first_line:sub(1, 100) .. "..."
    end
    return first_line
  end

  local prompt = input.prompt or ""
  if prompt ~= "" then
    local first_line = prompt:match("^([^\n]+)") or prompt
    if #first_line > 100 then
      first_line = first_line:sub(1, 100) .. "..."
    end
    return first_line
  end

  return nil
end

---Format the descriptive text for a Task tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local display = helpers.friendly_name(tool_call.name or "unknown")
  local summary = tool_call.input and task_summary(tool_call.input) or nil
  if summary then
    return string.format("%s %s", display, summary)
  end
  return display
end

---Format tool call message for a Task tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  return M.format_description(tool_call), false
end

return M
