--[[
===============================================================================
    File:       codecompanion/interactions/chat/amp/handler.lua
    Author:     Jeremy Bopp (based on ACP handler by Oli Morris)
-------------------------------------------------------------------------------
    Description:
      Chat handler for Amp integration in CodeCompanion.

    Maintainer notes:
      * All multi-line tool descriptions and outputs must be fenced and folded.
      * Any exceptions to that rule will be handled on a case-by-case basis.
===============================================================================
--]]

local config = require("codecompanion.config")
local extensions = require("codecompanion.interactions.chat.amp.extensions")
local log = require("codecompanion.utils.log")
local process = require("codecompanion.amp.process")
local renderer = require("codecompanion.interactions.chat.amp.renderer")
local restore = require("codecompanion.interactions.chat.amp.restore")
local usage_mod = require("codecompanion.amp.usage")

local prefix_subagent = renderer.prefix_subagent

---@class CodeCompanion.Chat.AmpHandler
---@field chat CodeCompanion.Chat
---@field output table Standard output message from Amp
---@field reasoning table Reasoning output from Amp
---@field tools table<string, table> Cache of tool calls by their ID
local AmpHandler = {}

---@param chat CodeCompanion.Chat
---@return CodeCompanion.Chat.AmpHandler
function AmpHandler.new(chat)
  local self = setmetatable({
    chat = chat,
    output = {},
    reasoning = {},
    tools = {},
  }, { __index = AmpHandler })

  renderer.init_ui(chat.bufnr)

  return self
end

---Return the Amp client
---@return CodeCompanion.Amp.Connection
local get_client = function()
  return require("codecompanion.amp")
end

---Submit payload to Amp and handle streaming response
---@param payload table The payload to send to the LLM
---@return table|nil Request object or nil on error
function AmpHandler:submit(payload)
  if not self:ensure_connection({ sending = true }) then
    self.chat.status = "error"
    return self.chat:done(self.output)
  end

  return self:create_and_send_prompt(payload)
end

---Ensure Amp connection is established
---@param opts? { sending?: boolean }
---@return boolean success
function AmpHandler:ensure_connection(opts)
  opts = opts or {}

  if not self.chat.amp_connection then
    -- Register Amp-specific slash commands on first connection
    extensions.register()

    self.chat.amp_connection = get_client().new({
      adapter = self.chat.adapter,
    })

    local chat = self.chat
    self.chat.amp_connection:on("on_init", function()
      chat:update_metadata()

      -- Set initial mode display before any usage data arrives.
      -- Use keep_existing so we don't overwrite full usage+mode data
      -- that restore_thread may have already set.
      local adapter_opts = chat.adapter and chat.adapter.opts or {}
      local mode = chat.amp_connection and chat.amp_connection.mode
      if adapter_opts.show_mode ~= false and mode then
        local initial_display = usage_mod.format_display(nil, { mode = mode, show_mode = true })
        extensions.set_usage_display(chat.bufnr, initial_display, { keep_existing = true })
        if chat.ui.tokens == nil then
          chat.ui.tokens = 0
        end
        chat.ui:display_tokens(chat.chat_parser, 1)
      end
    end)
    self.chat.amp_connection:on("on_handoff", function(old_id, new_id, goal)
      AmpHandler.clear_thread_state(chat)
      chat:clear()
      chat:update_metadata()

      local threads_mod = require("codecompanion.amp.threads")
      local handoff_info = threads_mod.read_handoff_info({ thread_id = new_id })
      if handoff_info then
        local full_text = handoff_info.context
        if handoff_info.goal ~= "" then
          full_text = full_text .. "\n\n" .. handoff_info.goal
        end
        chat:add_buf_message({ role = config.constants.USER_ROLE, content = full_text })
      end

      local handler = AmpHandler.new(chat)
      handler:listen_for_response()
    end)

    local connected = process.connect_with_retry({ connection = self.chat.amp_connection })

    if not connected then
      return false
    end

    self.chat:update_metadata()
  end

  -- Verify the connection is still alive (process may have died)
  if not self.chat.amp_connection:is_connected() then
    log:debug("[Amp::Handler] Connection lost, attempting to reconnect")
    local resuming = self.chat.amp_connection.continue_thread_id ~= nil
    local reconnected = process.connect_with_retry({ connection = self.chat.amp_connection })
    if not reconnected then
      return false
    end
    self.chat:update_metadata()

    -- When resuming a thread that had blocked tool calls resolved, Amp
    -- will auto-retry them.  Set up a listener so those messages are not
    -- silently dropped.  Skip this when the caller is about to send a
    -- prompt (opts.sending) — the send() call will register its own
    -- active prompt and handle any auto-retry events that arrive first.
    if resuming and not opts.sending and self.chat.amp_connection._state.resolved_blocked then
      self:listen_for_response()
    end
  end

  return true
end

---Extract the last user message from the payload
---@param messages table
---@return table|nil
local function last_user_message(messages)
  for i = #messages, 1, -1 do
    if messages[i].role == "user" then
      return messages[i]
    end
  end
  return nil
end

---Attach all response handlers to a prompt builder
---@param builder CodeCompanion.Amp.PromptBuilder
---@return CodeCompanion.Amp.PromptBuilder
function AmpHandler:attach_handlers(builder)
  return builder
    :on_message_chunk(function(content, meta)
      self:handle_message_chunk(content, meta)
    end)
    :on_thought_chunk(function(content, meta)
      self:handle_thought_chunk(content, meta)
    end)
    :on_tool_call(function(tool_call)
      self:handle_tool_call(tool_call)
    end)
    :on_tool_update(function(tool_update)
      self:handle_tool_update(tool_update)
    end)
    :on_usage(function(usage)
      self:handle_usage(usage)
    end)
    :on_complete(function(stop_reason)
      self:handle_completion(stop_reason)
    end)
    :on_error(function(error)
      self:handle_error(error)
    end)
    :with_options({ bufnr = self.chat.bufnr, interaction = "chat" })
end

---Create and configure the prompt request with all handlers
---@param payload table
---@return table Request object
function AmpHandler:create_and_send_prompt(payload)
  return self:attach_handlers(self.chat.amp_connection:session_prompt(last_user_message(payload.messages))):send()
end

---Listen for Amp's auto-processed response (e.g., handoff thread first message)
---without sending a new message on stdin.
---@return table Request object
function AmpHandler:listen_for_response()
  vim.cmd("stopinsert")
  self._listening = true
  return self:attach_handlers(self.chat.amp_connection:session_listen()):listen()
end

---When listening for an auto-response after restoring a thread, remove
---the trailing user prompt area on the first piece of output so the chat
---doesn't briefly show an editable prompt while the assistant is working.
function AmpHandler:_clear_prompt_area_if_listening()
  if not self._listening then
    return
  end
  self._listening = false

  local chat = self.chat
  local bufnr = chat.bufnr
  local line_count = vim.api.nvim_buf_line_count(bufnr)

  -- The prompt area added by ready_chat_buffer consists of the user
  -- role header (e.g. "## user") followed by an empty line. Walk
  -- backwards from the end to find and remove them.
  local user_header = require("codecompanion.config").constants.USER_ROLE
  local remove_from = nil
  for i = line_count, math.max(1, line_count - 4), -1 do
    local line = vim.api.nvim_buf_get_lines(bufnr, i - 1, i, false)[1] or ""
    if line:find(user_header, 1, true) then
      remove_from = i
      break
    end
  end

  if remove_from then
    chat.ui:unlock_buf()
    vim.api.nvim_buf_set_lines(bufnr, remove_from - 1, line_count, false, {})
    chat.ui:lock_buf()
  end
end

---Check if the meta indicates a subagent (Task) message
---@param meta table|nil
---@return boolean
local function is_subagent(meta)
  return meta ~= nil and meta.parent_tool_use_id ~= nil
end

---Handle incoming message chunks
---@param content string
---@param meta? table
function AmpHandler:handle_message_chunk(content, meta)
  self:_clear_prompt_area_if_listening()
  table.insert(self.output, content)
  local display_content = is_subagent(meta) and prefix_subagent(content) or content
  self.chat:add_buf_message(
    { role = config.constants.LLM_ROLE, content = display_content },
    { type = self.chat.MESSAGE_TYPES.LLM_MESSAGE }
  )
end

---Handle incoming thought chunks
---@param content string
---@param meta? table
function AmpHandler:handle_thought_chunk(content, meta)
  self:_clear_prompt_area_if_listening()
  table.insert(self.reasoning, content)
  local display_content = is_subagent(meta) and prefix_subagent(content) or content
  self.chat:add_buf_message(
    { role = config.constants.LLM_ROLE, content = display_content },
    { type = self.chat.MESSAGE_TYPES.REASONING_MESSAGE }
  )
end

---Handle tool call notifications
---@param tool_call table
function AmpHandler:handle_tool_call(tool_call)
  self:_clear_prompt_area_if_listening()
  return renderer.process_tool_call({
    chat = self.chat,
    tools_cache = self.tools,
    tool_call = tool_call,
  })
end

---Handle tool call updates and their respective status
---@param tool_call table
function AmpHandler:handle_tool_update(tool_call)
  return renderer.process_tool_call({
    chat = self.chat,
    tools_cache = self.tools,
    tool_call = tool_call,
  })
end

---Handle usage statistics
---@param usage table Raw usage data (accepts both snake_case and camelCase field names)
function AmpHandler:handle_usage(usage)
  if not usage then
    return
  end

  local u = usage_mod.normalize(usage)
  local total_context = usage_mod.compute_total_context(u)

  local adapter_opts = self.chat.adapter and self.chat.adapter.opts or {}
  local conn = self.chat.amp_connection

  -- Lazy-discover mode from thread file for new threads where on_init
  -- couldn't read it (file may not have existed yet at init time)
  if conn and not conn.mode and conn.session_id then
    local threads_mod = require("codecompanion.amp.threads")
    local file_mode = threads_mod.read_agent_mode({ thread_id = conn.session_id })
    if file_mode then
      conn.mode = file_mode
    end
  end

  local mode = conn and conn.mode

  self.chat.ui.tokens = total_context
  self.chat.ui.amp_usage = u
  self.chat.ui.amp_usage_display = usage_mod.format_display(usage, {
    mode = mode,
    show_mode = adapter_opts.show_mode,
  })

  extensions.set_usage_display(self.chat.bufnr, self.chat.ui.amp_usage_display)

  log:debug(
    "[Amp::Handler] Usage: context=%d (in:%d, cache_create:%d, cache_read:%d), out:%d, max:%d",
    total_context,
    u.input_tokens,
    u.cache_creation_input_tokens,
    u.cache_read_input_tokens,
    u.output_tokens,
    u.max_tokens
  )
end

---Handle completion
---@param _ string|nil stop_reason
function AmpHandler:handle_completion(_)
  if not self.chat.status or self.chat.status == "" then
    self.chat.status = "success"
  end
  self.chat:done(self.output, self.reasoning, {})
end

---Handle errors
---@param error string
function AmpHandler:handle_error(error)
  self.chat.status = "error"
  log:error("[Amp::Handler] %s", error)

  self.chat:add_buf_message(
    { role = require("codecompanion.config").constants.LLM_ROLE, content = string.format("````txt\n%s\n````", error) },
    { type = self.chat.MESSAGE_TYPES.LLM_MESSAGE }
  )

  self.chat:done(self.output)
end

---Restore a thread's history into the chat buffer using the same rendering
---paths as live operation.
---@param chat CodeCompanion.Chat
---@param thread_id string
---@return nil
function AmpHandler.restore_thread(chat, thread_id)
  return restore.restore_thread(chat, thread_id)
end

---Create a new Amp connection for the given chat
---@param chat CodeCompanion.Chat The chat instance
---@return boolean
function AmpHandler.create_connection(chat)
  local handler = AmpHandler.new(chat)
  return handler:ensure_connection()
end

---Clear stale usage and token data for a chat buffer.
---Call this when switching away from a thread so the new thread
---does not inherit the old thread's display state.
---@param chat CodeCompanion.Chat
function AmpHandler.clear_thread_state(chat)
  extensions.clear_usage_display(chat.bufnr)
  chat.ui.tokens = nil
end

return AmpHandler
