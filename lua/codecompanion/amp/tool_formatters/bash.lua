--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/bash.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Formatter for Bash tool calls.
===============================================================================
--]]

local helpers = require("codecompanion.amp.tool_formatters.helpers")

local M = {}

---Extract displayable output from a Bash tool result.
---
---Amp Bash results are JSON-decoded tables with "output" (string) and "exitCode" (number).
---
---@param content any
---@param max_lines? number Maximum output lines to display
---@return string|nil
local function extract_bash_output(content, max_lines)
  if type(content) ~= "table" or type(content.output) ~= "string" then
    return nil
  end
  local output = content.output
  if output == "" then
    return nil
  end

  local lines = vim.split(output, "\n", { plain = true, trimempty = true })
  if max_lines and max_lines > 0 then
    lines = helpers.truncate_lines(lines, max_lines)
  end

  local result = "````\n" .. table.concat(lines, "\n") .. "\n````\n"
  return result
end

---Format the descriptive text for a Bash tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  return helpers.friendly_name(tool_call.name or "unknown")
end

---Format tool call message for a Bash tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  local display = helpers.friendly_name(tool_call.name or "unknown")
  local status = tool_call.status or "in_progress"
  local max_lines = opts and opts.tool_output_max_lines or nil
  local cmd = tool_call.input and tool_call.input.cmd or ""

  if cmd ~= "" then
    local cmd_block = "````sh\n" .. cmd .. "\n````\n"
    if status == "completed" then
      local output = tool_call.content and extract_bash_output(tool_call.content, max_lines)
      if output then
        return cmd_block .. output, true
      end
    end
    return cmd_block, true
  end
  return display, false
end

return M
