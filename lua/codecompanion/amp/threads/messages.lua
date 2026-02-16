--[[
===============================================================================
    File:       codecompanion/amp/threads/messages.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Display message extraction from Amp thread JSON files.
      Converts raw thread messages into a sequence of display messages
      suitable for replay via the chat builder.
===============================================================================
--]]

local log = require("codecompanion.utils.log")

local uv = vim.uv or vim.loop

local M = {}

---@return string
local function amp_threads_dir()
  local xdg = vim.env.XDG_DATA_HOME
  if not xdg or xdg == "" then
    xdg = uv.os_homedir() .. "/.local/share"
  end
  return xdg .. "/amp/threads"
end

---Build a map from toolUseID to tool_result run data across all messages.
---@param raw_messages table[] The raw messages array from the thread JSON
---@return table<string, table> Map of tool_use id → { status, result, error }
local function build_tool_result_map(raw_messages)
  local results = {}
  for _, msg in ipairs(raw_messages) do
    if msg.role == "user" and type(msg.content) == "table" then
      for _, block in ipairs(msg.content) do
        if type(block) == "table" and block.type == "tool_result" and block.toolUseID then
          results[block.toolUseID] = block.run or {}
        end
      end
    end
  end
  return results
end

---@class CodeCompanion.Amp.DisplayMessage
---@field role string "user" or "llm"
---@field content string Text content for the message
---@field type string "text", "reasoning", or "tool"
---@field tool_name? string Tool name (for type="tool")
---@field tool_input? table Tool input arguments (for type="tool")
---@field tool_result_content? any Tool result content (for type="tool")
---@field tool_is_error? boolean Whether the tool errored (for type="tool")

---Read a thread's messages from its local JSON file and convert to a sequence
---of display messages suitable for replay via the chat builder.
---Each entry has a type field indicating how it should be rendered:
---  "text" — standard user or assistant text
---  "reasoning" — thinking block (rendered with ### Reasoning header)
---  "tool" — tool_use summary with result content
---@param args { thread_id: string }
---@return CodeCompanion.Amp.DisplayMessage[]|nil
function M.read_display_messages(args)
  local dir = amp_threads_dir()
  local path = dir .. "/" .. args.thread_id .. ".json"

  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    log:debug("[amp::threads::read_display_messages] Thread file not found: %s", path)
    return nil
  end

  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local data = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  if not data then
    return nil
  end

  local ok, obj = pcall(vim.json.decode, data)
  if not ok or type(obj) ~= "table" then
    return nil
  end

  local raw_messages = obj.messages
  if type(raw_messages) ~= "table" or #raw_messages == 0 then
    return nil
  end

  local tool_results = build_tool_result_map(raw_messages)

  local last_usage = nil
  for i = #raw_messages, 1, -1 do
    local msg = raw_messages[i]
    if msg.role == "assistant" and type(msg.usage) == "table" then
      last_usage = msg.usage
      break
    end
  end

  local display_messages = {}
  for _, msg in ipairs(raw_messages) do
    local role = msg.role
    if role == "assistant" then
      local content_blocks = msg.content
      if type(content_blocks) == "table" then
        for _, block in ipairs(content_blocks) do
          if type(block) == "table" then
            if block.type == "thinking" and type(block.thinking) == "string" and block.thinking ~= "" then
              table.insert(display_messages, {
                role = "llm",
                content = block.thinking,
                type = "reasoning",
              })
            elseif block.type == "text" and type(block.text) == "string" and block.text ~= "" then
              table.insert(display_messages, {
                role = "llm",
                content = block.text,
                type = "text",
              })
            elseif block.type == "tool_use" then
              local tool_id = block.id or ""
              local run = tool_results[tool_id] or {}
              local is_error = run.status == "error"
              local result_content = nil
              if is_error and run.error then
                result_content = type(run.error) == "table" and run.error.message or tostring(run.error)
              elseif run.result then
                result_content = run.result
              end
              table.insert(display_messages, {
                role = "llm",
                content = "",
                type = "tool",
                tool_name = block.name or "unknown",
                tool_input = block.input or {},
                tool_result_content = result_content,
                tool_is_error = is_error,
              })
            end
          end
        end
      elseif type(content_blocks) == "string" and content_blocks ~= "" then
        table.insert(display_messages, {
          role = "llm",
          content = content_blocks,
          type = "text",
        })
      end
    elseif role == "user" then
      local content_blocks = msg.content
      if type(content_blocks) == "table" then
        local texts = {}
        for _, block in ipairs(content_blocks) do
          if type(block) == "table" and block.type == "text" and type(block.text) == "string" and block.text ~= "" then
            table.insert(texts, block.text)
          end
        end
        if #texts > 0 then
          table.insert(display_messages, {
            role = "user",
            content = table.concat(texts, "\n\n"),
            type = "text",
          })
        end
      elseif type(content_blocks) == "string" and content_blocks ~= "" then
        table.insert(display_messages, {
          role = "user",
          content = content_blocks,
          type = "text",
        })
      end
    end
  end

  if #display_messages == 0 then
    return nil
  end

  return display_messages, last_usage
end

return M
