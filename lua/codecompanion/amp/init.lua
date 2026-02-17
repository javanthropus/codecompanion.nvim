--[[
===============================================================================
    File:       codecompanion/amp/init.lua
    Author:     Jeremy Bopp (based on ACP implementation by Oli Morris)
-------------------------------------------------------------------------------
    Description:
      This module implements Amp CLI communication in CodeCompanion.
      It provides an interface for interacting with Amp via --stream-json,
      handling session management, and processing streaming responses.

      This code is licensed under the MIT License.
===============================================================================
--]]

local PromptBuilder = require("codecompanion.amp.prompt_builder")
local approvals = require("codecompanion.amp.approvals")
local log = require("codecompanion.utils.log")
local process = require("codecompanion.amp.process")
local settings = require("codecompanion.amp.settings")

local api = vim.api

---Global registry of live Amp connections for cleanup on VimLeavePre
---@type table<CodeCompanion.Amp.Connection, boolean>
local _live_connections = {}
local _vim_leave_registered = false

local function register_vim_leave_cleanup()
  if _vim_leave_registered then
    return
  end
  _vim_leave_registered = true

  api.nvim_create_autocmd("VimLeavePre", {
    group = api.nvim_create_augroup("codecompanion.amp.disconnect", { clear = true }),
    callback = function()
      for conn in pairs(_live_connections) do
        pcall(function()
          conn:disconnect()
        end)
      end
    end,
  })
end

---@class CodeCompanion.Amp.Connection
---@field adapter CodeCompanion.AmpAdapter
---@field adapter_modified CodeCompanion.AmpAdapter Modified adapter with environment variables set
---@field session_id string|nil
---@field continue_thread_id string|nil Thread ID to continue (if resuming an existing thread)
---@field mode string|nil
---@field _initialized boolean
---@field _active_prompt CodeCompanion.Amp.PromptBuilder|nil
---@field _last_user_message string|nil Last user message (for handoff context)
---@field _state {handle: table, stdout_buffer: string, tools: string[], generation: number, settings_file: string|nil, finalized_generation: number}
---@field _handlers {on_handoff?: fun(old_id: string, new_id: string, goal: string)}
---@field methods table
local Connection = {}

Connection.static = {}

Connection.static.methods = {
  decode = { default = vim.json.decode },
  encode = { default = vim.json.encode },
  job = { default = vim.system },
  schedule = { default = vim.schedule },
  schedule_wrap = { default = vim.schedule_wrap },
}

---Transform static methods for easier testing
---@param opts? table
---@return table
local function transform_static_methods(opts)
  local ret = {}
  for k, v in pairs(Connection.static.methods) do
    ret[k] = (opts and opts[k]) or v.default
  end
  return ret
end

---@class CodeCompanion.AmpConnectionArgs
---@field adapter CodeCompanion.AmpAdapter
---@field session_id? string
---@field continue_thread_id? string Thread ID to continue (resume existing thread)
---@field opts? table

---Create new Amp connection
---@param args CodeCompanion.AmpConnectionArgs
---@return CodeCompanion.Amp.Connection
function Connection.new(args)
  args = args or {}

  local self = setmetatable({
    adapter = args.adapter,
    adapter_modified = {},
    session_id = args.session_id,
    continue_thread_id = args.continue_thread_id,
    mode = nil,
    methods = transform_static_methods(args.opts),
    _initialized = false,
    _last_user_message = nil,
    _state = { handle = nil, stdout_buffer = "", tools = {}, generation = 0, finalized_generation = -1 },
    _handlers = {},
  }, { __index = Connection })

  return self
end

---Check if the connection is ready
---@return boolean
function Connection:is_connected()
  return self._state.handle ~= nil and self._initialized
end

---Connect and initialize the Amp process
---@return CodeCompanion.Amp.Connection|nil self for chaining, nil on error
function Connection:connect_and_initialize()
  if self:is_connected() then
    return self
  end

  if not process.start_amp_process(self, _live_connections) then
    return nil
  end

  self._initialized = true

  _live_connections[self] = true
  register_vim_leave_cleanup()

  return self
end

---Trigger a handoff to a new thread when context is exhausted
function Connection:trigger_handoff()
  return process.trigger_handoff(self)
end

---Fire the RequestFinished event for the active prompt
---@param status string
function Connection:_fire_request_finished(status)
  if self._active_prompt then
    local opts = self._active_prompt.options
    if opts and not vim.tbl_isempty(opts) and not opts.silent then
      opts.status = status
      require("codecompanion.utils").fire("RequestFinished", opts)
    end
  end
end

---Finalize the active prompt exactly once per generation.
---
---Both handle_result and handle_process_exit may fire for the same prompt
---(their vim.schedule ordering is non-deterministic when callbacks queue up
---behind a blocking vim.fn.confirm).  This method ensures the prompt's
---on_error / on_complete handler fires at most once.
---@param args { status: string, message?: string, request_status: string }
---@return boolean finalized True if this call actually finalized (first caller wins)
function Connection:_finalize_prompt(args)
  local gen = self._state.generation
  if self._state.finalized_generation == gen then
    return false
  end
  self._state.finalized_generation = gen

  local prompt = self._active_prompt
  if not prompt then
    return false
  end

  if args.status == "error" then
    if prompt.handlers.on_error then
      pcall(prompt.handlers.on_error, args.message or "Unknown error")
    end
  else
    if prompt.handlers.on_complete then
      pcall(prompt.handlers.on_complete, args.message)
    end
  end

  self:_fire_request_finished(args.request_status)
  self._active_prompt = nil
  return true
end

---Preserve the current session_id as continue_thread_id so that a subsequent
---connect_and_initialize resumes the same thread instead of starting a new one.
function Connection:_preserve_thread_for_resume()
  if self.session_id and not self.continue_thread_id then
    self.continue_thread_id = self.session_id
  end
end

---Write a message to the Amp process stdin
---@param data string
---@return boolean success
function Connection:write_message(data)
  if not self._state.handle then
    log:error("[amp::write_message] No process handle")
    return false
  end

  local ok, err = pcall(function()
    self._state.handle:write(data)
  end)

  if not ok then
    log:error("[amp::write_message] Failed to write: %s", err)
    return false
  end

  return true
end

---Disconnect from Amp
function Connection:disconnect()
  _live_connections[self] = nil

  local handle = self._state.handle
  if not handle then
    self:_preserve_thread_for_resume()
    self._initialized = false
    self.session_id = nil
    return
  end

  self._state.generation = self._state.generation + 1

  pcall(function()
    handle:write(nil)
  end)
  pcall(function()
    handle:kill(9)
  end)

  self._state.handle = nil
  self:_preserve_thread_for_resume()
  self._initialized = false
  self.session_id = nil

  settings.cleanup(self._state.settings_file)
  self._state.settings_file = nil
  approvals.cleanup_stale()
end

---Initiate a prompt
---@param message table A single user message ({role, content})
---@return CodeCompanion.Amp.PromptBuilder
function Connection:session_prompt(message)
  if message then
    if type(message.content) == "string" then
      self._last_user_message = message.content
    elseif type(message.content) == "table" then
      for _, part in ipairs(message.content) do
        if part.type == "text" then
          self._last_user_message = part.text
          break
        end
      end
    end
  end

  return PromptBuilder.new(self, message)
end

---Create a prompt builder that listens for Amp's auto-processed response
---without sending a new message on stdin.
---@return CodeCompanion.Amp.PromptBuilder
function Connection:session_listen()
  return PromptBuilder.new(self, nil)
end

---Register a handler for connection events
---@param event string Event name ("on_handoff")
---@param handler function Handler function
function Connection:on(event, handler)
  self._handlers[event] = handler
end

---Switch to a different thread
---@param thread_id string Thread ID to switch to
---@param callback? fun(success: boolean, err?: string)
function Connection:switch_thread(thread_id, callback)
  log:info("[amp::switch_thread] Switching to thread %s", thread_id)

  -- Disconnect current process
  self:disconnect()

  -- Update to continue the specified thread
  self.continue_thread_id = thread_id
  self.session_id = nil

  -- Reconnect
  local success = self:connect_and_initialize() ~= nil

  if callback then
    if success then
      callback(true, nil)
    else
      callback(false, "Failed to connect to thread")
    end
  end

  return success
end

---Get the current thread ID
---@return string|nil
function Connection:get_thread_id()
  return self.session_id or self.continue_thread_id
end

return Connection
