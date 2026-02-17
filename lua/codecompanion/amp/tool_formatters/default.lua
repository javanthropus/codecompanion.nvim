--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/default.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Default fallback formatter for Read, Task, and unknown tool calls.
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

---Format the descriptive text for a Read, Task, or unknown tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local name = tool_call.name or "unknown"
  local display = helpers.friendly_name(name)

  if name == "Read" then
    local file_path = tool_call.input and tool_call.input.path or ""
    local display_path = file_path ~= "" and helpers.short_path(file_path) or ""
    if display_path ~= "" then
      return string.format("%s %s", display, display_path)
    end
  end

  if name == "Task" then
    local description = tool_call.input and tool_call.input.description or ""
    if description ~= "" then
      local first_line = description:match("^([^\n]+)") or description
      if #first_line > 100 then
        first_line = first_line:sub(1, 100) .. "..."
      end
      return string.format("%s %s", display, first_line)
    end
  end

  if tool_call.input and type(tool_call.input) == "table" then
    local summary = summarize_input(tool_call.input)
    if summary then
      return string.format("%s %s", display, summary)
    end
  end

  return display
end

---Format tool call message for a Read, Task, or unknown tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  local name = tool_call.name or "unknown"
  local display = helpers.friendly_name(name)

  if name == "Read" then
    local file_path = tool_call.input and tool_call.input.path or ""
    local display_path = file_path ~= "" and helpers.short_path(file_path) or ""
    if display_path ~= "" then
      return string.format("%s %s", display, display_path), false
    end
    return display, false
  end

  if name == "Task" then
    local description = tool_call.input and tool_call.input.description or ""
    local prompt = tool_call.input and tool_call.input.prompt or ""
    if description ~= "" then
      if #description > 100 then
        description = description:sub(1, 100) .. "..."
      end
      return string.format("%s %s", display, description), false
    elseif prompt ~= "" then
      local summary = prompt:match("^([^\n]+)")
      if summary and #summary > 100 then
        summary = summary:sub(1, 100) .. "..."
      end
      return string.format("%s %s", display, summary or prompt:sub(1, 100)), false
    end
    return display, false
  end

  return M.format_description(tool_call), false
end

return M
