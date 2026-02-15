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
local log = require("codecompanion.utils.log")
local threads = require("codecompanion.amp.threads")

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

---Find the directory containing the delegate approval script
---@return string|nil
local function find_approve_script_dir()
  local paths = api.nvim_get_runtime_file("scripts/codecompanion-amp-approve", false)
  if paths and #paths > 0 then
    return vim.fn.fnamemodify(paths[1], ":h")
  end
  return nil
end

---Create a temporary settings file for the Amp session with delegate approval.
---Copies the user's existing settings and adds a delegate permission rule.
---@return string|nil path Path to the temp settings file, nil on error
local function create_session_settings()
  local user_settings_path = vim.fn.expand("~/.config/amp/settings.json")
  local settings = {}

  local user_file = io.open(user_settings_path, "r")
  if user_file then
    local content = user_file:read("*a")
    user_file:close()
    if content and content ~= "" then
      local ok, parsed = pcall(vim.json.decode, content)
      if ok and type(parsed) == "table" then
        settings = parsed
      else
        log:warn("[amp::create_session_settings] Failed to parse user settings, starting fresh")
      end
    end
  end

  local permissions = settings["amp.permissions"] or {}

  local safe_tools = {
    "Read",
    "Grep",
    "glob",
    "finder",
    "web_search",
    "read_web_page",
    "librarian",
    "oracle",
    "find_thread",
    "read_thread",
    "look_at",
    "mermaid",
    "skill",
    "handoff",
  }
  for _, tool in ipairs(safe_tools) do
    table.insert(permissions, { tool = tool, action = "allow" })
  end

  table.insert(permissions, {
    tool = "*",
    action = "delegate",
    to = "codecompanion-amp-approve",
  })
  settings["amp.permissions"] = permissions

  local tmpfile = vim.fn.tempname() .. "-amp-settings.json"
  local f = io.open(tmpfile, "w")
  if not f then
    log:error("[amp::create_session_settings] Failed to create temp settings file: %s", tmpfile)
    return nil
  end

  local ok, encoded = pcall(vim.json.encode, settings)
  if not ok then
    f:close()
    os.remove(tmpfile)
    log:error("[amp::create_session_settings] Failed to encode settings")
    return nil
  end

  f:write(encoded)
  f:close()

  return tmpfile
end

---Clean up a temporary settings file
---@param path string|nil
local function cleanup_settings_file(path)
  if path then
    pcall(os.remove, path)
  end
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

  if not self:start_amp_process() then
    return nil
  end

  self._initialized = true

  _live_connections[self] = true
  register_vim_leave_cleanup()

  return self
end

---Setup the adapter, making a copy and setting environment variables
---@return CodeCompanion.AmpAdapter
function Connection:prepare_adapter()
  local adapter_utils = require("codecompanion.utils.adapters")
  local config = require("codecompanion.config")

  local adapter = vim.deepcopy(self.adapter)
  adapter = adapter_utils.get_env_vars(adapter, { timeout = config.adapters.opts.cmd_timeout })
  adapter.command = adapter_utils.set_env_vars(adapter, adapter.commands.selected or adapter.commands.default)

  return adapter
end

---Build the command for starting Amp
---@return string[]
function Connection:build_command()
  local base_cmd = self.adapter_modified.command
  if not base_cmd or #base_cmd == 0 then
    return {}
  end

  -- If continuing an existing thread, use `amp threads continue <id>`
  if self.continue_thread_id then
    return threads.build_continue_command(self.continue_thread_id, base_cmd)
  end

  return vim.deepcopy(base_cmd)
end

---Start the Amp subprocess
---@return boolean success
function Connection:start_amp_process()
  self.adapter_modified = self:prepare_adapter()

  local cmd = self:build_command()
  if not cmd or #cmd == 0 then
    log:error("[amp::start_amp_process] No command configured for adapter")
    return false
  end

  -- Set up delegate approval if enabled and not using dangerously_allow_all
  local approve_enabled = self.adapter_modified.opts and self.adapter_modified.opts.approve_commands ~= false
  local using_dangerously_allow_all = false
  for _, arg in ipairs(cmd) do
    if arg == "--dangerously-allow-all" then
      using_dangerously_allow_all = true
      break
    end
  end

  local scripts_dir = find_approve_script_dir()

  if approve_enabled and not using_dangerously_allow_all then
    if scripts_dir then
      local settings_file = create_session_settings()
      if settings_file then
        self._state.settings_file = settings_file
        table.insert(cmd, "--settings-file")
        table.insert(cmd, settings_file)
      end
    else
      log:warn(
        "[amp::start_amp_process] Approval script not found; Bash commands requiring permission will be rejected"
      )
    end
  end

  -- Resolve any blocked-on-user tool calls before continuing a thread
  self._state.resolved_blocked = false
  if self.continue_thread_id then
    self._state.resolved_blocked = threads.resolve_blocked_tool_calls({ thread_id = self.continue_thread_id })
  end

  log:debug("[amp::start_amp_process] Starting Amp with command: %s", vim.inspect(cmd))

  -- Increment generation to invalidate callbacks from previous processes
  self._state.generation = self._state.generation + 1
  local current_generation = self._state.generation

  -- Build environment - inherit parent's environment and add any needed overrides
  local env_override = nil
  if self.adapter_modified.opts and self.adapter_modified.opts.allow_resume_other_user_threads then
    env_override = {
      AMP_RESUME_OTHER_USER_THREADS_INSECURE = "1",
    }
  end

  if scripts_dir then
    env_override = env_override or {}
    env_override.PATH = scripts_dir .. ":" .. (vim.env.PATH or "")
  end

  local ok, sysobj = pcall(self.methods.job, cmd, {
    stdin = true,
    cwd = vim.fn.getcwd(),
    env = env_override,
    stdout = function(err, data)
      if self._state.generation ~= current_generation then
        return
      end
      if err then
        self.methods.schedule(function()
          log:error("[amp::stdout] Error: %s", err)
        end)
        return
      end
      if data then
        self:buffer_and_schedule_dispatch(data)
      end
    end,
    stderr = self.methods.schedule_wrap(function(err, data)
      -- Ignore callbacks from old processes
      if self._state.generation ~= current_generation then
        return
      end
      if err then
        log:error("[amp::stderr] Error: %s", err)
        return
      end
      if data and data ~= "" then
        log:debug("[amp::stderr] %s", data)
      end
    end),
  }, function(obj)
    self.methods.schedule(function()
      -- Only process exit if this is still the current generation
      -- This prevents race conditions when switching threads
      if self._state.generation == current_generation then
        self:handle_process_exit(obj.code, obj.signal)
      else
        log:debug("[amp::start_amp_process] Ignoring exit from old process (code=%s)", obj.code)
      end
    end)
  end)

  if not ok then
    log:error("[amp::start_amp_process] Failed to start process: %s", sysobj)
    return false
  end

  self._state.handle = sysobj
  return true
end

---Buffer stdout data, extract complete JSON lines, and schedule their dispatch.
---
---Runs in the raw libuv callback context so stdout is always drained even when
---Neovim is blocked by a modal dialog (e.g. vim.fn.confirm from the delegate
---approval script).  JSON parsing happens here; only the UI-touching dispatch
---is deferred via vim.schedule.
---@param data string
function Connection:buffer_and_schedule_dispatch(data)
  self._state.stdout_buffer = self._state.stdout_buffer .. data

  while true do
    local newline_pos = self._state.stdout_buffer:find("\n")
    if not newline_pos then
      break
    end

    local line = self._state.stdout_buffer:sub(1, newline_pos - 1):gsub("\r$", "")
    self._state.stdout_buffer = self._state.stdout_buffer:sub(newline_pos + 1)

    if line ~= "" then
      local decode_ok, message = pcall(self.methods.decode, line)
      if decode_ok then
        self.methods.schedule(function()
          self:dispatch_message(message)
        end)
      end
    end
  end
end

---Buffer stdout data and dispatch complete JSON lines
---@param data string
function Connection:buffer_stdout_and_dispatch(data)
  log:trace("[amp::buffer_stdout] Received %d bytes", #data)
  self._state.stdout_buffer = self._state.stdout_buffer .. data

  while true do
    local newline_pos = self._state.stdout_buffer:find("\n")
    if not newline_pos then
      if #self._state.stdout_buffer > 0 then
        log:trace("[amp::buffer_stdout] Buffered incomplete line: %d chars", #self._state.stdout_buffer)
      end
      break
    end

    local line = self._state.stdout_buffer:sub(1, newline_pos - 1):gsub("\r$", "")
    self._state.stdout_buffer = self._state.stdout_buffer:sub(newline_pos + 1)

    if line ~= "" then
      self:handle_message(line)
    end
  end
end

---Handle a single JSON message from Amp (raw line, decodes then dispatches)
---@param line string
function Connection:handle_message(line)
  local ok, message = pcall(self.methods.decode, line)
  if not ok then
    log:warn("[amp::handle_message] Failed to parse JSON: %s", line)
    return
  end
  self:dispatch_message(message)
end

---Dispatch a pre-decoded message from Amp.
---Must be called from the Neovim main loop (vim.schedule context).
---@param message table
function Connection:dispatch_message(message)
  log:debug("[amp::dispatch_message] type: %s", message.type or "unknown")

  if message.type == "system" and message.subtype == "init" then
    self:handle_init(message)
  elseif message.type == "assistant" then
    self:handle_assistant_message(message)
  elseif message.type == "user" then
    self:handle_user_message(message)
  elseif message.type == "result" then
    self:handle_result(message)
  end
end

---Handle init message from Amp
---@param message table
function Connection:handle_init(message)
  self.session_id = message.session_id
  self._state.tools = message.tools or {}
  log:debug("[amp::handle_init] Session ID: %s, Tools: %d", self.session_id, #self._state.tools)
end

---Handle assistant message from Amp
---@param message table
function Connection:handle_assistant_message(message)
  if not self._active_prompt then
    return
  end

  local content = message.message and message.message.content
  if content then
    for _, block in ipairs(content) do
      if block.type == "text" then
        self._active_prompt:_fire_streaming()
        if self._active_prompt.handlers.on_message_chunk then
          self._active_prompt.handlers.on_message_chunk(block.text)
        end
      elseif block.type == "thinking" then
        self._active_prompt:_fire_streaming()
        if self._active_prompt.handlers.on_thought_chunk then
          self._active_prompt.handlers.on_thought_chunk(block.thinking)
        end
      elseif block.type == "tool_use" then
        self._active_prompt:_fire_streaming()
        if self._active_prompt.handlers.on_tool_call then
          self._active_prompt.handlers.on_tool_call({
            toolCallId = block.id,
            name = block.name,
            input = block.input,
            status = "in_progress",
          })
        end
      end
    end
  end

  -- Surface any permission denials as messages
  local denials = message.message and message.message.permission_denials
  if denials and #denials > 0 then
    for _, denial in ipairs(denials) do
      if self._active_prompt.handlers.on_message_chunk then
        self._active_prompt.handlers.on_message_chunk("\n[Permission denied: " .. denial .. "]\n")
      end
    end
  end

  -- Extract and store usage data
  local usage = message.message and message.message.usage
  if usage then
    if self._active_prompt.handlers.on_usage then
      self._active_prompt.handlers.on_usage(usage)
    end
  end

  -- Detect turn completion via stop_reason instead of waiting for result message
  -- This allows keeping stdin open for multi-turn conversations
  local stop_reason = message.message and message.message.stop_reason
  if stop_reason == "end_turn" then
    log:debug("[amp::handle_assistant_message] Turn complete (stop_reason=%s)", stop_reason)
    if self._active_prompt.handlers.on_complete then
      self._active_prompt.handlers.on_complete(stop_reason)
    end
    self:_fire_request_finished("success")
    self._active_prompt = nil
  elseif stop_reason == "max_tokens" then
    log:warn("[amp::handle_assistant_message] Context limit reached (stop_reason=%s)", stop_reason)
    self:trigger_handoff()
  end
end

---Trigger a handoff to a new thread when context is exhausted
function Connection:trigger_handoff()
  if not self.session_id then
    log:error("[amp::trigger_handoff] No session_id available for handoff")
    if self._active_prompt and self._active_prompt.handlers.on_error then
      self._active_prompt.handlers.on_error("Context limit reached but no session available for handoff")
    end
    self._active_prompt = nil
    return
  end

  local goal = self._last_user_message or "Continue the conversation"
  local old_session_id = self.session_id

  log:info("[amp::trigger_handoff] Creating handoff from %s", old_session_id)

  -- Notify that we're handing off (before async operation)
  if self._active_prompt and self._active_prompt.handlers.on_message_chunk then
    self._active_prompt.handlers.on_message_chunk("\n\n[Context limit reached - handing off to new thread...]\n")
  end

  -- Save the active prompt handlers for after reconnection
  local saved_prompt = self._active_prompt
  self:_fire_request_finished("success")
  self._active_prompt = nil

  -- Perform handoff asynchronously
  threads.handoff({
    thread_id = old_session_id,
    goal = goal,
    callback = function(new_thread_id, err)
      if err or not new_thread_id then
        log:error("[amp::trigger_handoff] Handoff failed: %s", err or "No thread ID returned")
        if saved_prompt and saved_prompt.handlers.on_error then
          saved_prompt.handlers.on_error("Handoff failed: " .. (err or "Unknown error"))
        end
        return
      end

      log:info("[amp::trigger_handoff] Handoff successful: %s -> %s", old_session_id, new_thread_id)

      -- Disconnect current process
      self:disconnect()

      -- Update to continue the new thread
      self.continue_thread_id = new_thread_id
      self.session_id = nil

      -- Reconnect
      if self:connect_and_initialize() then
        -- Notify handlers of successful handoff
        if self._handlers.on_handoff then
          self._handlers.on_handoff(old_session_id, new_thread_id, goal)
        end
      else
        if saved_prompt and saved_prompt.handlers.on_error then
          saved_prompt.handlers.on_error("Failed to reconnect after handoff")
        end
      end
    end,
  })
end

---Handle user message (tool results) from Amp
---@param message table
function Connection:handle_user_message(message)
  if not self._active_prompt then
    return
  end

  local content = message.message and message.message.content
  if not content then
    return
  end

  for _, block in ipairs(content) do
    if block.type == "tool_result" then
      if self._active_prompt.handlers.on_tool_update then
        local result_content = block.content
        if type(result_content) == "string" and result_content:sub(1, 1) == "{" then
          local decode_ok, decoded = pcall(self.methods.decode, result_content)
          if decode_ok and type(decoded) == "table" then
            result_content = decoded
          end
        end

        self._active_prompt.handlers.on_tool_update({
          toolCallId = block.tool_use_id,
          content = result_content,
          is_error = block.is_error,
          status = "completed",
        })
      end
    end
  end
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

---Handle result message from Amp
---@param message table
function Connection:handle_result(message)
  log:debug("[amp::handle_result] is_error=%s, subtype=%s", tostring(message.is_error), tostring(message.subtype))

  if not self._active_prompt then
    log:warn("[amp::handle_result] No active prompt to handle result")
    return
  end

  if message.is_error then
    self:_finalize_prompt({ status = "error", message = message.error or "Unknown error", request_status = "error" })
  else
    self:_finalize_prompt({ status = "complete", message = message.subtype, request_status = "success" })
  end
end

---Preserve the current session_id as continue_thread_id so that a subsequent
---connect_and_initialize resumes the same thread instead of starting a new one.
function Connection:_preserve_thread_for_resume()
  if self.session_id and not self.continue_thread_id then
    self.continue_thread_id = self.session_id
  end
end

---Handle process exit
---@param code number
---@param signal number
function Connection:handle_process_exit(code, signal)
  log:debug("[amp::handle_process_exit] Code: %s, Signal: %s", code, signal)

  _live_connections[self] = nil

  if self.adapter_modified and self.adapter_modified.handlers and self.adapter_modified.handlers.on_exit then
    self.adapter_modified.handlers.on_exit(self.adapter_modified, code)
  end

  self:_preserve_thread_for_resume()

  self._initialized = false
  self.session_id = nil
  self._state.handle = nil

  cleanup_settings_file(self._state.settings_file)
  self._state.settings_file = nil

  if code ~= 0 then
    self:_finalize_prompt({
      status = "error",
      message = "Amp process exited with code " .. code,
      request_status = "error",
    })
  else
    self:_finalize_prompt({ status = "complete", message = "canceled", request_status = "cancelled" })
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

  cleanup_settings_file(self._state.settings_file)
  self._state.settings_file = nil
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

  local old_session_id = self.session_id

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
