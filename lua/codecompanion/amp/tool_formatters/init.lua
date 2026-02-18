--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/init.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Registry and dispatch for Amp tool call formatting.
      Routes tool calls to per-tool formatter modules based on tool name.
===============================================================================
--]]

local M = {}

---@type table<string, table>
local formatters = {
  edit_file = require("codecompanion.amp.tool_formatters.edit"),
  undo_edit = require("codecompanion.amp.tool_formatters.edit"),
  create_file = require("codecompanion.amp.tool_formatters.create_file"),
  Bash = require("codecompanion.amp.tool_formatters.bash"),
  Grep = require("codecompanion.amp.tool_formatters.grep"),
}

local default_formatter = require("codecompanion.amp.tool_formatters.default")

---Get the formatter module for a given tool name.
---@param name string
---@return table
local function get_formatter(name)
  return formatters[name] or default_formatter
end

---Format the descriptive text for a tool call (name + relevant details, no icon).
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local name = tool_call.name or "unknown"
  return get_formatter(name).format_description(tool_call)
end

---Format tool call for display.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline Whether the message contains multiple lines
function M.format_message(tool_call, opts)
  local name = tool_call.name or "unknown"
  return get_formatter(name).format_message(tool_call, opts)
end

return M
