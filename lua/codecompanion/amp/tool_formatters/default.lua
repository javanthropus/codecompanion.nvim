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
      return string.format("%s: %s", display, display_path)
    end
  end

  if name == "Task" then
    local description = tool_call.input and tool_call.input.description or ""
    if description ~= "" then
      local first_line = description:match("^([^\n]+)") or description
      if #first_line > 100 then
        first_line = first_line:sub(1, 100) .. "..."
      end
      return string.format("%s: %s", display, first_line)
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
      return string.format("%s: %s", display, display_path), false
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
      return string.format("%s: %s", display, description), false
    elseif prompt ~= "" then
      local summary = prompt:match("^([^\n]+)")
      if summary and #summary > 100 then
        summary = summary:sub(1, 100) .. "..."
      end
      return string.format("%s: %s", display, summary or prompt:sub(1, 100)), false
    end
    return display, false
  end

  local msg = display

  if tool_call.content and tool_call.content ~= "" then
    local content_str = type(tool_call.content) == "string" and tool_call.content or ""
    if content_str ~= "" then
      if #content_str > 100 then
        content_str = content_str:sub(1, 100) .. "..."
      end
      msg = msg .. ": " .. content_str
    end
  end

  return msg, false
end

return M
