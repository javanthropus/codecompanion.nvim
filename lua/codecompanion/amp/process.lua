--[[
===============================================================================
    File:       codecompanion/amp/process.lua
    Author:     Jeremy Bopp (based on ACP implementation by Oli Morris)
-------------------------------------------------------------------------------
    Description:
      Process lifecycle management for Amp CLI connections.
      Handles adapter preparation, command building, subprocess spawning,
      stdout buffering, and process exit handling.

      This code is licensed under the MIT License.
===============================================================================
--]]

local M = {}

local dispatcher = require("codecompanion.amp.dispatcher")
local log = require("codecompanion.utils.log")
local settings = require("codecompanion.amp.settings")
local threads = require("codecompanion.amp.threads")

---Attempt to connect with retry
---@param args { connection: CodeCompanion.Amp.Connection, max_attempts?: number, delay_ms?: number }
---@return boolean success
function M.connect_with_retry(args)
  local max_attempts = args.max_attempts or 2
  local delay_ms = args.delay_ms or 100

  for i = 1, max_attempts do
    if args.connection:connect_and_initialize() then
      return true
    end
    if i < max_attempts then
      vim.wait(delay_ms)
    end
  end

  return false
end

---Setup the adapter, making a copy and setting environment variables
---@param connection CodeCompanion.Amp.Connection
---@return CodeCompanion.AmpAdapter
function M.prepare_adapter(connection)
  local adapter_utils = require("codecompanion.utils.adapters")
  local config = require("codecompanion.config")

  local adapter = vim.deepcopy(connection.adapter)
  adapter = adapter_utils.get_env_vars(adapter, { timeout = config.adapters.opts.cmd_timeout })
  adapter.command = adapter_utils.set_env_vars(adapter, adapter.commands.selected or adapter.commands.default)

  return adapter
end

---Build the command for starting Amp
---@param connection CodeCompanion.Amp.Connection
---@return string[]
function M.build_command(connection)
  local base_cmd = connection.adapter_modified.command
  if not base_cmd or #base_cmd == 0 then
    return {}
  end

  -- If continuing an existing thread, use `amp threads continue <id>`
  local cmd
  if connection.continue_thread_id then
    cmd = threads.build_continue_command(connection.continue_thread_id, base_cmd)
  else
    cmd = vim.deepcopy(base_cmd)
  end

  -- Append --mode flag if explicitly configured
  local opts = connection.adapter_modified.opts
  local mode = opts and opts.mode
  if mode then
    table.insert(cmd, "--mode")
    table.insert(cmd, mode)
    connection.mode = mode
  end

  return cmd
end

---Start the Amp subprocess
---@param connection CodeCompanion.Amp.Connection
---@param live_connections table<CodeCompanion.Amp.Connection, boolean>
---@return boolean success
function M.start_amp_process(connection, live_connections)
  connection.adapter_modified = M.prepare_adapter(connection)

  local cmd = M.build_command(connection)
  if not cmd or #cmd == 0 then
    log:error("[amp::start_amp_process] No command configured for adapter")
    return false
  end

  -- Set up delegate approval if enabled and not using dangerously_allow_all
  local approve_enabled = connection.adapter_modified.opts
    and connection.adapter_modified.opts.approve_commands ~= false
  local using_dangerously_allow_all = false
  for _, arg in ipairs(cmd) do
    if arg == "--dangerously-allow-all" then
      using_dangerously_allow_all = true
      break
    end
  end

  local scripts_dir = settings.find_approve_script_dir()

  if approve_enabled and not using_dangerously_allow_all then
    if scripts_dir then
      local settings_file = settings.create_session_settings({ amp_cmd = cmd[1] })
      if settings_file then
        connection._state.settings_file = settings_file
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
  connection._state.resolved_blocked = false
  if connection.continue_thread_id then
    connection._state.resolved_blocked =
      threads.resolve_blocked_tool_calls({ thread_id = connection.continue_thread_id })
  end

  log:debug("[amp::start_amp_process] Starting Amp with command: %s", vim.inspect(cmd))

  -- Increment generation to invalidate callbacks from previous processes
  connection._state.generation = connection._state.generation + 1
  local current_generation = connection._state.generation

  -- Build environment - inherit parent's environment and add any needed overrides
  local env_override = nil
  if connection.adapter_modified.opts and connection.adapter_modified.opts.allow_resume_other_user_threads then
    env_override = {
      AMP_RESUME_OTHER_USER_THREADS_INSECURE = "1",
    }
  end

  if scripts_dir then
    env_override = env_override or {}
    env_override.PATH = scripts_dir .. ":" .. (vim.env.PATH or "")
  end

  local ok, sysobj = pcall(connection.methods.job, cmd, {
    stdin = true,
    cwd = vim.fn.getcwd(),
    env = env_override,
    stdout = function(err, data)
      if connection._state.generation ~= current_generation then
        return
      end
      if err then
        connection.methods.schedule(function()
          log:error("[amp::stdout] Error: %s", err)
        end)
        return
      end
      if data then
        M.buffer_and_schedule_dispatch(connection, data)
      end
    end,
    stderr = connection.methods.schedule_wrap(function(err, data)
      -- Ignore callbacks from old processes
      if connection._state.generation ~= current_generation then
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
    connection.methods.schedule(function()
      -- Only process exit if this is still the current generation
      -- This prevents race conditions when switching threads
      if connection._state.generation == current_generation then
        M.handle_process_exit({
          connection = connection,
          live_connections = live_connections,
          code = obj.code,
          signal = obj.signal,
        })
      else
        log:debug("[amp::start_amp_process] Ignoring exit from old process (code=%s)", obj.code)
      end
    end)
  end)

  if not ok then
    local err_str = tostring(sysobj)
    local friendly_msg
    if err_str:match("ENOENT") then
      friendly_msg = "Amp CLI not found. Please install `amp` or check your PATH."
    else
      friendly_msg = "Failed to start Amp: " .. err_str
    end
    require("codecompanion.utils").notify(friendly_msg, vim.log.levels.ERROR)
    log:error("[amp::start_amp_process] Failed to start process: %s", err_str)
    return false
  end

  connection._state.handle = sysobj
  return true
end

---Buffer stdout data, extract complete JSON lines, and schedule their dispatch.
---
---Runs in the raw libuv callback context so stdout is always drained even when
---Neovim is blocked by a modal dialog (e.g. vim.fn.confirm from the delegate
---approval script).  JSON parsing happens here; only the UI-touching dispatch
---is deferred via vim.schedule.
---@param connection CodeCompanion.Amp.Connection
---@param data string
function M.buffer_and_schedule_dispatch(connection, data)
  connection._state.stdout_buffer = connection._state.stdout_buffer .. data

  while true do
    local newline_pos = connection._state.stdout_buffer:find("\n")
    if not newline_pos then
      break
    end

    local line = connection._state.stdout_buffer:sub(1, newline_pos - 1):gsub("\r$", "")
    connection._state.stdout_buffer = connection._state.stdout_buffer:sub(newline_pos + 1)

    if line ~= "" then
      local decode_ok, message = pcall(connection.methods.decode, line)
      if decode_ok then
        connection.methods.schedule(function()
          dispatcher.dispatch(connection, message)
        end)
      end
    end
  end
end

---Trigger a handoff to a new thread when context is exhausted
---@param connection CodeCompanion.Amp.Connection
function M.trigger_handoff(connection)
  if not connection.session_id then
    log:error("[amp::trigger_handoff] No session_id available for handoff")
    if connection._active_prompt and connection._active_prompt.handlers.on_error then
      connection._active_prompt.handlers.on_error("Context limit reached but no session available for handoff")
    end
    connection._active_prompt = nil
    return
  end

  local goal = connection._last_user_message or "Continue the conversation"
  local old_session_id = connection.session_id

  log:info("[amp::trigger_handoff] Creating handoff from %s", old_session_id)

  -- Notify that we're handing off (before async operation)
  if connection._active_prompt and connection._active_prompt.handlers.on_message_chunk then
    connection._active_prompt.handlers.on_message_chunk("\n\n[Context limit reached - handing off to new thread...]\n")
  end

  -- Save the active prompt handlers for after reconnection
  local saved_prompt = connection._active_prompt
  connection:_fire_request_finished("success")
  connection._active_prompt = nil

  -- Perform handoff asynchronously
  threads.handoff({
    thread_id = old_session_id,
    goal = goal,
    callback = function(new_thread_id, err)
      if err or not new_thread_id then
        log:error("[amp::trigger_handoff] Handoff failed: %s", err or "No thread ID returned")
        require("codecompanion.utils").notify(
          "Handoff failed: " .. (err or "Unknown error") .. ". You can continue in the current thread.",
          vim.log.levels.WARN
        )
        if saved_prompt and saved_prompt.handlers.on_error then
          saved_prompt.handlers.on_error("Handoff failed: " .. (err or "Unknown error"))
        end
        return
      end

      log:info("[amp::trigger_handoff] Handoff successful: %s -> %s", old_session_id, new_thread_id)

      -- Disconnect current process
      connection:disconnect()

      -- Update to continue the new thread
      connection.continue_thread_id = new_thread_id
      connection.session_id = nil

      -- Reconnect
      if connection:connect_and_initialize() then
        -- Notify handlers of successful handoff
        if connection._handlers.on_handoff then
          connection._handlers.on_handoff(old_session_id, new_thread_id, goal)
        end
      else
        if saved_prompt and saved_prompt.handlers.on_error then
          saved_prompt.handlers.on_error("Failed to reconnect after handoff")
        end
      end
    end,
  })
end

---Handle process exit
---@param args { connection: CodeCompanion.Amp.Connection, live_connections: table, code: number, signal: number }
function M.handle_process_exit(args)
  local connection = args.connection
  local code = args.code
  local signal = args.signal

  log:debug("[amp::handle_process_exit] Code: %s, Signal: %s", code, signal)

  args.live_connections[connection] = nil

  if
    connection.adapter_modified
    and connection.adapter_modified.handlers
    and connection.adapter_modified.handlers.on_exit
  then
    connection.adapter_modified.handlers.on_exit(connection.adapter_modified, code)
  end

  connection:_preserve_thread_for_resume()

  connection._initialized = false
  connection.session_id = nil
  connection._state.handle = nil

  settings.cleanup(connection._state.settings_file)
  connection._state.settings_file = nil
  require("codecompanion.amp.approvals").cleanup_stale()

  if code ~= 0 then
    connection:_finalize_prompt({
      status = "error",
      message = "Amp process exited with code " .. code,
      request_status = "error",
    })
  else
    connection:_finalize_prompt({ status = "complete", message = "canceled", request_status = "cancelled" })
  end
end

return M
