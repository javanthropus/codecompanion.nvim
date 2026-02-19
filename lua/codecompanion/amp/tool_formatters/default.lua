--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/default.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Default fallback formatter for unknown tool calls.
===============================================================================
--]]

local helpers = require("codecompanion.amp.tool_formatters.helpers")

local M = {}

---Extract a short summary from a tool call's input parameters.
---Checks common descriptive field names and returns the first non-empty value,
---truncated to a single line of at most 100 characters.
---@param input table
---@return string|nil
local function summarize_input(input)
  local candidates = { "description", "query", "objective", "url", "path", "pattern", "prompt" }
  for _, key in ipairs(candidates) do
    local val = input[key]
    if type(val) == "string" and val ~= "" then
      local first_line = val:match("^([^\n]+)") or val
      if #first_line > 100 then
        first_line = first_line:sub(1, 100) .. "..."
      end
      return first_line
    end
  end
  return nil
end

---Format the descriptive text for an unknown tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local name = tool_call.name or "unknown"
  local display = helpers.friendly_name(name)

  if tool_call.input and type(tool_call.input) == "table" then
    local summary = summarize_input(tool_call.input)
    if summary then
      return string.format("%s %s", display, summary)
    end
  end

  return display
end

---Format tool call message for an unknown tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  return M.format_description(tool_call), false
end

return M
