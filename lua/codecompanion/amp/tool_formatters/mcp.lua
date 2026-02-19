--[[
===============================================================================
    File:       codecompanion/amp/tool_formatters/mcp.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Formatter for MCP (Model Context Protocol) tool calls.
      MCP tool names follow the pattern "mcp__<server>__<tool_name>".
===============================================================================
--]]

local helpers = require("codecompanion.amp.tool_formatters.helpers")

local M = {}

---Parse an MCP tool name into its server and tool components.
---MCP names follow the pattern "mcp__<server>__<tool_name>".
---@param name string
---@return string server The MCP server name
---@return string tool The tool name within the server
local function parse_mcp_name(name)
  local server, tool = name:match("^mcp__(.-)__(.+)$")
  if server and tool then
    return server, tool
  end
  return "", name
end

---Build a friendly display string for an MCP tool call.
---Produces "**MCP server: Tool Name**" or "**MCP Tool Name**" if no server.
---@param name string
---@return string
local function friendly_mcp_name(name)
  local server, tool = parse_mcp_name(name)
  local tool_display = helpers.friendly_name(tool):gsub("^%*%*(.-)%*%*$", "%1")
  if server ~= "" then
    return string.format("**MCP %s: %s**", server, tool_display)
  end
  return string.format("**MCP %s**", tool_display)
end

---Extract displayable text from an MCP tool result.
---
---MCP results arrive as a JSON array of content blocks:
---  [{"type":"text","text":"..."}]
---or as a plain string.
---
---@param content any
---@param max_lines? number
---@return string|nil
local function extract_mcp_output(content, max_lines)
  local raw
  if type(content) == "string" then
    raw = content
  elseif type(content) == "table" then
    local parts = {}
    for _, block in ipairs(content) do
      if type(block) == "table" and block.type == "text" and type(block.text) == "string" then
        table.insert(parts, block.text)
      elseif type(block) == "string" then
        table.insert(parts, block)
      end
    end
    if #parts > 0 then
      raw = table.concat(parts, "\n")
    end
  end

  if not raw or raw == "" then
    return nil
  end

  local lines = vim.split(raw, "\n", { plain = true, trimempty = true })
  if #lines == 0 then
    return nil
  end

  if max_lines and max_lines > 0 then
    lines = helpers.truncate_lines(lines, max_lines)
  end

  return "````\n" .. table.concat(lines, "\n") .. "\n````\n"
end

---Format the descriptive text for an MCP tool call.
---@param tool_call table
---@return string
function M.format_description(tool_call)
  local name = tool_call.name or "unknown"
  local display = friendly_mcp_name(name)
  local input = tool_call.input
  if input and type(input) == "table" and next(input) ~= nil then
    local ok, json = pcall(vim.json.encode, input)
    if ok then
      local summary = json:match("^([^\n]+)") or json
      if #summary > 80 then
        summary = summary:sub(1, 80) .. "..."
      end
      return string.format("%s %s", display, summary)
    end
  end
  return display
end

---Format tool call message for an MCP tool call.
---@param tool_call table
---@param opts? table Adapter opts containing tool_output_max_lines
---@return string content
---@return boolean is_multiline
function M.format_message(tool_call, opts)
  local status = tool_call.status or "in_progress"
  local max_lines = opts and opts.tool_output_max_lines or nil

  if status == "completed" and tool_call.content then
    local output = extract_mcp_output(tool_call.content, max_lines)
    if output then
      return output, true
    end
  end

  return M.format_description(tool_call), false
end

return M
