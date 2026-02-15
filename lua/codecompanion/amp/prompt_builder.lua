--[[
===============================================================================
    File:       codecompanion/amp/prompt_builder.lua
    Author:     Jeremy Bopp (based on ACP implementation by Oli Morris)
-------------------------------------------------------------------------------
    Description:
      Fluent API for building and sending prompts to Amp via --stream-json-input.
===============================================================================
--]]

local log = require("codecompanion.utils.log")
local utils = require("codecompanion.utils")

---@class CodeCompanion.Amp.PromptBuilder
---@field connection CodeCompanion.Amp.Connection
---@field message table A single user message ({role, content})
---@field handlers table
---@field options table
---@field _streaming_started boolean
local PromptBuilder = {}

---Create a new PromptBuilder
---@param connection CodeCompanion.Amp.Connection
---@param message table A single user message ({role, content})
---@return CodeCompanion.Amp.PromptBuilder
function PromptBuilder.new(connection, message)
  local self = setmetatable({
    connection = connection,
    message = message,
    handlers = {},
    options = {},
  }, { __index = PromptBuilder })

  return self
end

---Register handler for message chunks
---@param handler fun(content: string)
---@return CodeCompanion.Amp.PromptBuilder
function PromptBuilder:on_message_chunk(handler)
  self.handlers.on_message_chunk = handler
  return self
end

---Register handler for thought/reasoning chunks
---@param handler fun(content: string)
---@return CodeCompanion.Amp.PromptBuilder
function PromptBuilder:on_thought_chunk(handler)
  self.handlers.on_thought_chunk = handler
  return self
end

---Register handler for tool calls
---@param handler fun(tool_call: table)
---@return CodeCompanion.Amp.PromptBuilder
function PromptBuilder:on_tool_call(handler)
  self.handlers.on_tool_call = handler
  return self
end

---Register handler for tool updates
---@param handler fun(tool_update: table)
---@return CodeCompanion.Amp.PromptBuilder
function PromptBuilder:on_tool_update(handler)
  self.handlers.on_tool_update = handler
  return self
end

---Register handler for completion
---@param handler fun(stop_reason: string|nil)
---@return CodeCompanion.Amp.PromptBuilder
function PromptBuilder:on_complete(handler)
  self.handlers.on_complete = handler
  return self
end

---Register handler for errors
---@param handler fun(error: string)
---@return CodeCompanion.Amp.PromptBuilder
function PromptBuilder:on_error(handler)
  self.handlers.on_error = handler
  return self
end

---Register handler for usage statistics
---@param handler fun(usage: table)
---@return CodeCompanion.Amp.PromptBuilder
function PromptBuilder:on_usage(handler)
  self.handlers.on_usage = handler
  return self
end

---Set additional options
---@param opts table
---@return CodeCompanion.Amp.PromptBuilder
function PromptBuilder:with_options(opts)
  self.options = vim.tbl_extend("force", self.options, opts or {})
  return self
end

---Build the prompt content for Amp's --stream-json-input format.
---@return table
function PromptBuilder:build_prompt()
  local content = {}

  if self.message then
    if type(self.message.content) == "string" then
      table.insert(content, { type = "text", text = self.message.content })
    elseif type(self.message.content) == "table" then
      for _, part in ipairs(self.message.content) do
        if part.type == "text" then
          table.insert(content, { type = "text", text = part.text })
        elseif part.type == "image" or part.type == "image_url" then
          table.insert(content, part)
        end
      end
    end
  end

  return {
    type = "user",
    message = {
      role = "user",
      content = content,
    },
  }
end

---Fire the RequestStreaming event on the first chunk of output
function PromptBuilder:_fire_streaming()
  if self._streaming_started then
    return
  end
  self._streaming_started = true
  if not vim.tbl_isempty(self.options) and not self.options.silent then
    utils.fire("RequestStreaming", self.options)
  end
end

---Listen for a response from Amp without sending a message.
---Used when Amp auto-processes an existing message (e.g., handoff thread).
---@return table Request object with cancel method
function PromptBuilder:listen()
  self.connection._active_prompt = self
  self.connection._state.finalized_generation = -1
  self._streaming_started = false

  if not vim.tbl_isempty(self.options) then
    self.options.id = math.random(10000000)
    self.options.adapter = {
      name = self.connection.adapter.name,
      formatted_name = self.connection.adapter.formatted_name,
      type = self.connection.adapter.type,
      model = nil,
    }

    if not self.options.silent then
      utils.fire("RequestStarted", self.options)
    end
  end

  return {
    cancel = function()
      self:cancel()
    end,
  }
end

---Send the prompt to Amp
---@return table Request object with cancel method
function PromptBuilder:send()
  self.connection._active_prompt = self
  self.connection._state.finalized_generation = -1
  self._streaming_started = false

  -- Set up request options for events
  if not vim.tbl_isempty(self.options) then
    self.options.id = math.random(10000000)
    self.options.adapter = {
      name = self.connection.adapter.name,
      formatted_name = self.connection.adapter.formatted_name,
      type = self.connection.adapter.type,
      model = nil,
    }

    if not self.options.silent then
      utils.fire("RequestStarted", self.options)
    end
  end

  local prompt = self:build_prompt()
  local json = self.connection.methods.encode(prompt)

  log:debug("[amp::prompt_builder::send] Sending: %s", json)

  local ok = self.connection:write_message(json .. "\n")
  if not ok then
    self.connection._active_prompt = nil
    if self.handlers.on_error then
      self.handlers.on_error("Failed to send prompt to Amp - connection may be closed")
    end
    if not vim.tbl_isempty(self.options) and not self.options.silent then
      self.options.status = "error"
      utils.fire("RequestFinished", self.options)
    end
    return {
      cancel = function() end,
    }
  end

  return {
    cancel = function()
      self:cancel()
    end,
  }
end

---Cancel the current prompt
function PromptBuilder:cancel()
  if self.connection._active_prompt == self then
    self.connection._active_prompt = nil
    if self.handlers.on_complete then
      self.handlers.on_complete("canceled")
    end
    if not vim.tbl_isempty(self.options) and not self.options.silent then
      self.options.status = "cancelled"
      utils.fire("RequestFinished", self.options)
    end
  end
end

return PromptBuilder
