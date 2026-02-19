--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/grep.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Formatter for Grep tool calls.
===============================================================================
--]]

local helpers = require("codecompanion.amp.tool_formatters.helpers")

local M = {}

---Extract displayable output from a Grep tool result.
---
---Amp Grep results are JSON arrays of match strings (e.g., "file:line:content").
---
---@param content any
---@param max_lines? number Maximum output lines to display
---@return string|nil
local function extract_grep_output(content, max_lines)
  if type(content) ~= "table" then
    return nil
  end
  -- Must be an array (sequential integer keys), not a dict
  if #content == 0 then
    return nil
  end

  local lines = {}
  for _, match in ipairs(content) do
    if type(match) == "string" then
      table.insert(lines, match)
    end
  end
  if #lines == 0 then
    return nil
  end

  if max_lines and max_lines > 0 then
    lines = helpers.truncate_lines(lines, max_lines)
  end

  local result = "````\n" .. table.concat(lines, "\n") .. "\n````\n"
  return result
end

---Build a summary string from pattern and path inputs.
---@param input table
---@return string|nil
local function grep_summary(input)
  local pattern = input.pattern or ""
  if pattern == "" then
    return nil
  end
  local path = input.path or ""
  if path ~= "" then
    return string.format("`%s` in `%s`", pattern, helpers.short_path(path))
  end
  return string.format("`%s`", pattern)
end

---Format the descriptive text for a Grep tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local display = helpers.friendly_name(tool_call.name or "unknown")
  local summary = tool_call.input and grep_summary(tool_call.input) or nil
  if summary then
    return string.format("%s %s", display, summary)
  end
  return display
end

---Format tool call message for a Grep tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  local status = tool_call.status or "in_progress"
  local max_lines = opts and opts.tool_output_max_lines or nil

  if status == "completed" and tool_call.content then
    local output = extract_grep_output(tool_call.content, max_lines)
    if output then
      return output, true
    end
  end

  return M.format_description(tool_call), false
end

return M
