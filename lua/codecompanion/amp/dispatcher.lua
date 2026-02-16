--[[
===============================================================================
    File:       codecompanion/amp/dispatcher.lua
    Author:     Jeremy Bopp (based on ACP implementation by Oli Morris)
-------------------------------------------------------------------------------
    Description:
      Message dispatching logic for Amp CLI streaming JSON responses.
      Routes and handles init, assistant, user, and result messages
      received from the Amp process.

      This code is licensed under the MIT License.
===============================================================================
--]]

local log = require("codecompanion.utils.log")

local M = {}

---Dispatch a pre-decoded message from Amp.
---Must be called from the Neovim main loop (vim.schedule context).
---@param connection CodeCompanion.Amp.Connection
---@param message table
function M.dispatch(connection, message)
  log:debug("[amp::dispatch_message] type: %s", message.type or "unknown")

  if message.type == "system" and message.subtype == "init" then
    M.handle_init(connection, message)
  elseif message.type == "assistant" then
    M.handle_assistant_message(connection, message)
  elseif message.type == "user" then
    M.handle_user_message(connection, message)
  elseif message.type == "result" then
    M.handle_result(connection, message)
  end
end

---Handle init message from Amp
---@param connection CodeCompanion.Amp.Connection
---@param message table
function M.handle_init(connection, message)
  connection.session_id = message.session_id
  connection._state.tools = message.tools or {}

  -- Read the actual agent mode from the thread file
  local threads_mod = require("codecompanion.amp.threads")
  local file_mode = threads_mod.read_agent_mode({ thread_id = message.session_id })
  if file_mode then
    connection.mode = file_mode
  end

  log:debug(
    "[amp::handle_init] Session ID: %s, Tools: %d, Mode: %s",
    connection.session_id,
    #connection._state.tools,
    connection.mode or "unknown"
  )

  if connection._handlers.on_init then
    connection._handlers.on_init()
  end
end

---Handle assistant message from Amp
---@param connection CodeCompanion.Amp.Connection
---@param message table
function M.handle_assistant_message(connection, message)
  if not connection._active_prompt then
    return
  end

  local parent_id = message.parent_tool_use_id
  if parent_id == vim.NIL then
    parent_id = nil
  end

  local content = message.message and message.message.content
  if content then
    for _, block in ipairs(content) do
      if block.type == "text" then
        connection._active_prompt:_fire_streaming()
        if connection._active_prompt.handlers.on_message_chunk then
          connection._active_prompt.handlers.on_message_chunk(block.text, { parent_tool_use_id = parent_id })
        end
      elseif block.type == "thinking" then
        connection._active_prompt:_fire_streaming()
        if connection._active_prompt.handlers.on_thought_chunk then
          connection._active_prompt.handlers.on_thought_chunk(block.thinking, { parent_tool_use_id = parent_id })
        end
      elseif block.type == "tool_use" then
        connection._active_prompt:_fire_streaming()
        if connection._active_prompt.handlers.on_tool_call then
          connection._active_prompt.handlers.on_tool_call({
            toolCallId = block.id,
            name = block.name,
            input = block.input,
            status = "in_progress",
            parent_tool_use_id = parent_id,
          })
        end
      end
    end
  end

  -- Surface any permission denials as messages
  local denials = message.message and message.message.permission_denials
  if denials and #denials > 0 then
    for _, denial in ipairs(denials) do
      if connection._active_prompt.handlers.on_message_chunk then
        connection._active_prompt.handlers.on_message_chunk(
          "\n[Permission denied: " .. denial .. "]\n",
          { parent_tool_use_id = parent_id }
        )
      end
    end
  end

  -- Extract and store usage data
  local usage = message.message and message.message.usage
  if usage then
    if connection._active_prompt.handlers.on_usage then
      connection._active_prompt.handlers.on_usage(usage)
    end
  end

  -- Detect turn completion via stop_reason instead of waiting for result message
  -- This allows keeping stdin open for multi-turn conversations
  local stop_reason = message.message and message.message.stop_reason
  if stop_reason == "end_turn" then
    log:debug("[amp::handle_assistant_message] Turn complete (stop_reason=%s)", stop_reason)
    if connection._active_prompt.handlers.on_complete then
      connection._active_prompt.handlers.on_complete(stop_reason)
    end
    connection:_fire_request_finished("success")
    connection._active_prompt = nil
  elseif stop_reason == "max_tokens" then
    log:warn("[amp::handle_assistant_message] Context limit reached (stop_reason=%s)", stop_reason)
    connection:trigger_handoff()
  end
end

---Handle user message (tool results) from Amp
---@param connection CodeCompanion.Amp.Connection
---@param message table
function M.handle_user_message(connection, message)
  if not connection._active_prompt then
    return
  end

  local parent_id = message.parent_tool_use_id
  if parent_id == vim.NIL then
    parent_id = nil
  end

  local content = message.message and message.message.content
  if not content then
    return
  end

  for _, block in ipairs(content) do
    if block.type == "tool_result" then
      if connection._active_prompt.handlers.on_tool_update then
        local result_content = block.content
        if type(result_content) == "string" and result_content:sub(1, 1) == "{" then
          local decode_ok, decoded = pcall(connection.methods.decode, result_content)
          if decode_ok and type(decoded) == "table" then
            result_content = decoded
          end
        end

        connection._active_prompt.handlers.on_tool_update({
          toolCallId = block.tool_use_id,
          content = result_content,
          is_error = block.is_error,
          status = "completed",
          parent_tool_use_id = parent_id,
        })
      end
    end
  end
end

---Handle result message from Amp
---@param connection CodeCompanion.Amp.Connection
---@param message table
function M.handle_result(connection, message)
  log:debug("[amp::handle_result] is_error=%s, subtype=%s", tostring(message.is_error), tostring(message.subtype))

  if not connection._active_prompt then
    log:warn("[amp::handle_result] No active prompt to handle result")
    return
  end

  if message.is_error then
    connection:_finalize_prompt({
      status = "error",
      message = message.error or "Unknown error",
      request_status = "error",
    })
  else
    connection:_finalize_prompt({ status = "complete", message = message.subtype, request_status = "success" })
  end
end

return M
