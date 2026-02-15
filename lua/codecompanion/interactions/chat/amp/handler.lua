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
local log = require("codecompanion.utils.log")

---Format context window size for display
---@param max number Maximum tokens
---@return string Formatted size (e.g., "168K", "1.0M")
local function format_context_size(max)
  if max >= 1000000 then
    return string.format("%.1fM", max / 1000000)
  elseif max >= 1000 then
    return string.format("%dK", math.floor(max / 1000))
  else
    return tostring(max)
  end
end

---Normalize usage data field names to snake_case.
---Amp's live stream uses snake_case (input_tokens) while thread JSON files
---use camelCase (inputTokens). This function accepts either format.
---@param usage table Raw usage data
---@return table Normalized usage with snake_case keys
local function normalize_usage(usage)
  if not usage then
    return {}
  end
  return {
    input_tokens = usage.input_tokens or usage.inputTokens or 0,
    output_tokens = usage.output_tokens or usage.outputTokens or 0,
    max_tokens = usage.max_tokens or usage.maxInputTokens or 0,
    cache_creation_input_tokens = usage.cache_creation_input_tokens or usage.cacheCreationInputTokens or 0,
    cache_read_input_tokens = usage.cache_read_input_tokens or usage.cacheReadInputTokens or 0,
  }
end

---Format token usage for display as virtual text segments with context warnings.
---Returns a table of {text, hl_group} pairs suitable for nvim_buf_set_extmark virt_text.
---@param usage table Amp usage data (raw, will be normalized)
---@return table[] Virtual text segments
local function format_usage_display(usage)
  if not usage then
    return { { "", "CodeCompanionChatTokens" } }
  end

  local u = normalize_usage(usage)
  local total_context = u.input_tokens + u.cache_creation_input_tokens + u.cache_read_input_tokens

  local percentage = 0
  if u.max_tokens > 0 then
    percentage = math.floor((total_context / u.max_tokens) * 100)
  end

  local segments = {
    { string.format(" (%d%% of %s)", percentage, format_context_size(u.max_tokens)), "CodeCompanionChatTokens" },
  }

  if percentage >= 90 then
    table.insert(segments, { " ⚠ context limit", "DiagnosticError" })
  elseif percentage >= 80 then
    table.insert(segments, { " ⚠ context limit", "DiagnosticWarn" })
  end

  return segments
end

-- Track whether we've registered the Amp extensions
local amp_extensions_registered = false

-- Store the original token_count function to chain with
local original_token_count = nil

-- Map of chat buffer numbers to their amp usage display strings
local amp_usage_by_bufnr = {}

---Register Amp-specific slash commands and display customizations dynamically
local function register_amp_extensions()
  if amp_extensions_registered then
    return
  end

  -- Add /thread command for Amp adapters (project-specific threads)
  config.interactions.chat.slash_commands["thread"] = {
    callback = "interactions.chat.amp.slash_commands.thread",
    description = "List and switch Amp threads (current project)",
    ---@param opts { adapter: CodeCompanion.HTTPAdapter|CodeCompanion.ACPAdapter|CodeCompanion.AmpAdapter }
    ---@return boolean
    enabled = function(opts)
      if opts.adapter and opts.adapter.type == "amp" then
        return true
      end
      return false
    end,
    opts = {
      contains_code = false,
    },
  }

  -- Add /thread-all command for Amp adapters (all threads)
  config.interactions.chat.slash_commands["thread-all"] = {
    callback = "interactions.chat.amp.slash_commands.thread_all",
    description = "List and switch Amp threads (all projects)",
    ---@param opts { adapter: CodeCompanion.HTTPAdapter|CodeCompanion.ACPAdapter|CodeCompanion.AmpAdapter }
    ---@return boolean
    enabled = function(opts)
      if opts.adapter and opts.adapter.type == "amp" then
        return true
      end
      return false
    end,
    opts = {
      contains_code = false,
    },
  }

  -- Add /thread-new command for Amp adapters
  config.interactions.chat.slash_commands["thread-new"] = {
    callback = "interactions.chat.amp.slash_commands.thread_new",
    description = "Start a new Amp thread",
    ---@param opts { adapter: CodeCompanion.HTTPAdapter|CodeCompanion.ACPAdapter|CodeCompanion.AmpAdapter }
    ---@return boolean
    enabled = function(opts)
      if opts.adapter and opts.adapter.type == "amp" then
        return true
      end
      return false
    end,
    opts = {
      contains_code = false,
    },
  }

  -- Add /handoff command for Amp adapters
  config.interactions.chat.slash_commands["handoff"] = {
    callback = "interactions.chat.amp.slash_commands.handoff",
    description = "Create a handoff to a new Amp thread",
    ---@param opts { adapter: CodeCompanion.HTTPAdapter|CodeCompanion.ACPAdapter|CodeCompanion.AmpAdapter }
    ---@return boolean
    enabled = function(opts)
      if opts.adapter and opts.adapter.type == "amp" then
        return true
      end
      return false
    end,
    opts = {
      contains_code = false,
    },
  }

  original_token_count = config.display.chat.token_count
  config.display.chat.token_count = function(tokens, adapter)
    if adapter and adapter.type == "amp" then
      local bufnr = vim.api.nvim_get_current_buf()
      if amp_usage_by_bufnr[bufnr] then
        return amp_usage_by_bufnr[bufnr]
      end
    end
    if type(original_token_count) == "function" then
      return original_token_count(tokens, adapter)
    end
    return " (" .. tokens .. " tokens)"
  end

  amp_extensions_registered = true
  log:debug("[amp::handler] Registered Amp extensions (slash commands, token display)")
end

---@class CodeCompanion.Chat.AmpHandler
---@field chat CodeCompanion.Chat
---@field output table Standard output message from Amp
---@field reasoning table Reasoning output from Amp
---@field tools table<string, table> Cache of tool calls by their ID
local AmpHandler = {}

local AmpHandlerUI = {} -- Cache of tool call UI states by chat buffer

local NS_TOOL_ANCHORS = vim.api.nvim_create_namespace("CodeCompanion-amp-tool-anchors")
local NS_TOOL_ICONS = vim.api.nvim_create_namespace("CodeCompanion-tool_icons")

---@param chat CodeCompanion.Chat
---@return CodeCompanion.Chat.AmpHandler
function AmpHandler.new(chat)
  local self = setmetatable({
    chat = chat,
    output = {},
    reasoning = {},
    tools = {},
  }, { __index = AmpHandler })

  AmpHandlerUI[chat.bufnr] = {}

  return self
end

---Return the Amp client
---@return CodeCompanion.Amp.Connection
local get_client = function()
  return require("codecompanion.amp")
end

---Merge an incoming tool call/update into the cache
---@param existing table|nil
---@param incoming table|nil
---@return table
local function merge_tool_call(existing, incoming)
  local out = vim.deepcopy(existing or {})
  for k, v in pairs(incoming or {}) do
    if v ~= vim.NIL then
      out[k] = v
    end
  end
  return out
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
    register_amp_extensions()

    self.chat.amp_connection = get_client().new({
      adapter = self.chat.adapter,
    })

    local chat = self.chat
    self.chat.amp_connection:on("on_handoff", function(old_id, new_id, goal)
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

    local connected = self.chat.amp_connection:connect_and_initialize()

    if not connected then
      return false
    end

    self.chat:update_metadata()
  end

  -- Verify the connection is still alive (process may have died)
  if not self.chat.amp_connection:is_connected() then
    log:debug("[Amp::Handler] Connection lost, attempting to reconnect")
    local resuming = self.chat.amp_connection.continue_thread_id ~= nil
    local reconnected = self.chat.amp_connection:connect_and_initialize()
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
    :on_message_chunk(function(content)
      self:handle_message_chunk(content)
    end)
    :on_thought_chunk(function(content)
      self:handle_thought_chunk(content)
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

---Handle incoming message chunks
---@param content string
function AmpHandler:handle_message_chunk(content)
  self:_clear_prompt_area_if_listening()
  table.insert(self.output, content)
  self.chat:add_buf_message(
    { role = require("codecompanion.config").constants.LLM_ROLE, content = content },
    { type = self.chat.MESSAGE_TYPES.LLM_MESSAGE }
  )
end

---Handle incoming thought chunks
---@param content string
function AmpHandler:handle_thought_chunk(content)
  self:_clear_prompt_area_if_listening()
  table.insert(self.reasoning, content)
  self.chat:add_buf_message(
    { role = require("codecompanion.config").constants.LLM_ROLE, content = content },
    { type = self.chat.MESSAGE_TYPES.REASONING_MESSAGE }
  )
end

---Extract the diff string from a tool result content.
---
---Amp tool results use two content formats:
---  edit_file: JSON-decoded table with a "diff" key (string)
---  undo_edit: plain string containing the diff
---
---@param content any
---@return string|nil
local function extract_edit_diff(content)
  local raw
  if type(content) == "string" then
    raw = content
  elseif type(content) == "table" and type(content.diff) == "string" then
    raw = content.diff
  end
  if not raw then
    return nil
  end

  if raw:sub(-1) ~= "\n" then
    raw = raw .. "\n"
  end
  return raw
end

---Truncate an array of lines to a maximum count, appending a notice if truncated.
---
---@param lines string[] Array of output lines
---@param max_lines number Maximum number of lines to keep
---@return string[] truncated_lines
---@return boolean was_truncated
local function truncate_lines(lines, max_lines)
  if #lines <= max_lines then
    return lines, false
  end
  local truncated = {}
  for i = 1, max_lines do
    truncated[i] = lines[i]
  end
  table.insert(truncated, string.format("... (%d lines truncated)", #lines - max_lines))
  return truncated, true
end

---Extract displayable output from a Bash tool result.
---
---Amp Bash results are JSON-decoded tables with "output" (string) and "exitCode" (number).
---
---@param content any
---@param max_lines? number Maximum output lines to display
---@return string|nil
local function extract_bash_output(content, max_lines)
  if type(content) ~= "table" or type(content.output) ~= "string" then
    return nil
  end
  local output = content.output
  if output == "" then
    return nil
  end

  local lines = vim.split(output, "\n", { plain = true, trimempty = true })
  if max_lines and max_lines > 0 then
    lines = truncate_lines(lines, max_lines)
  end

  local result = "````\n" .. table.concat(lines, "\n") .. "\n````\n"
  return result
end

---Extract displayable output from a Grep tool result.
---
---Amp Grep results are JSON arrays of match strings (e.g., "file:line:content").
---
---@param content any
---@param max_lines? number Maximum output lines to display
---@return string|nil
local function extract_grep_output(content, max_lines)
  if type(content) ~= "table" then
    return nil
  end
  -- Must be an array (sequential integer keys), not a dict
  if #content == 0 then
    return nil
  end

  local lines = {}
  for _, match in ipairs(content) do
    if type(match) == "string" then
      table.insert(lines, match)
    end
  end
  if #lines == 0 then
    return nil
  end

  if max_lines and max_lines > 0 then
    lines = truncate_lines(lines, max_lines)
  end

  local result = "````\n" .. table.concat(lines, "\n") .. "\n````\n"
  return result
end

---Shorten a file path for display by showing only the last N components.
---@param path string
---@param max_components? number
---@return string
local function short_path(path, max_components)
  max_components = max_components or 3
  local parts = {}
  for part in path:gmatch("[^/\\]+") do
    table.insert(parts, part)
  end
  if #parts <= max_components then
    return path
  end
  local start = #parts - max_components + 1
  return ".../" .. table.concat(parts, "/", start)
end

---Convert a raw tool name into a presentable display name.
---Names containing underscores are converted: replace "_" with " " and capitalize
---the first letter. Names without underscores are returned as-is.
---@param name string
---@return string
local function friendly_name(name)
  if not name:find("_") then
    return name
  end
  local s = name:gsub("_", " ")
  return s:sub(1, 1):upper() .. s:sub(2)
end

---Format the descriptive text for a tool call (name + relevant details, no icon).
---@param tool_call table
---@return string
local function format_tool_description(tool_call)
  local name = tool_call.name or "unknown"
  local display = friendly_name(name)

  if name == "edit_file" or name == "undo_edit" or name == "create_file" then
    local file_path = tool_call.input and tool_call.input.path or ""
    local display_path = file_path ~= "" and short_path(file_path) or ""
    if display_path ~= "" then
      return string.format("%s: %s", display, display_path)
    end
  end

  if name == "Bash" then
    return display
  end

  if name == "Grep" then
    local pattern = tool_call.input and tool_call.input.pattern or ""
    if pattern ~= "" then
      return string.format("%s: `%s`", display, pattern)
    end
  end

  if name == "Read" then
    local file_path = tool_call.input and tool_call.input.path or ""
    local display_path = file_path ~= "" and short_path(file_path) or ""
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

---Format tool call for display
---@param tool_call table
---@param adapter_opts? table Adapter opts containing tool_output_max_lines
---@return string
---@return boolean is_multiline Whether the message contains multiple lines
local function format_tool_message(tool_call, adapter_opts)
  local name = tool_call.name or "unknown"
  local display = friendly_name(name)
  local status = tool_call.status or "in_progress"
  local max_lines = adapter_opts and adapter_opts.tool_output_max_lines or nil

  if name == "edit_file" or name == "undo_edit" then
    local file_path = tool_call.input and tool_call.input.path or ""
    local display_path = file_path ~= "" and short_path(file_path) or ""

    if status == "completed" and tool_call.content then
      local diff = extract_edit_diff(tool_call.content)
      if diff then
        return diff, true
      end
    end

    if display_path ~= "" then
      return string.format("%s: %s", display, display_path), false
    end
    return display, false
  end

  if name == "create_file" then
    local file_path = tool_call.input and tool_call.input.path or ""
    local display_path = file_path ~= "" and short_path(file_path) or ""
    if display_path ~= "" then
      return string.format("%s: %s", display, display_path), false
    end
    return display, false
  end

  if name == "Bash" then
    local cmd = tool_call.input and tool_call.input.cmd or ""

    if cmd ~= "" then
      local cmd_block = "````sh\n" .. cmd .. "\n````\n"
      if status == "completed" then
        local output = tool_call.content and extract_bash_output(tool_call.content, max_lines)
        if output then
          return cmd_block .. output, true
        end
      end
      return cmd_block, true
    end
    return display, false
  end

  if name == "Grep" then
    local pattern = tool_call.input and tool_call.input.pattern or ""

    if status == "completed" and tool_call.content then
      local output = extract_grep_output(tool_call.content, max_lines)
      if output then
        return output, true
      end
    end

    if pattern ~= "" then
      return string.format("%s: `%s`", display, pattern), false
    end
    return display, false
  end

  if name == "Read" then
    local file_path = tool_call.input and tool_call.input.path or ""
    local display_path = file_path ~= "" and short_path(file_path) or ""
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

---Create a fold over leading lines of multiline tool output, leaving tail_lines visible.
---
---This bypasses Folds:_create to avoid adding inline icon extmarks (we manage
---icons separately via NS_TOOL_ICONS). The fold type is set to "reasoning" so
---that _format_fold_text renders a neutral fold indicator without prepending a
---tool status icon.
---
---@param args { bufnr: number, winnr: number, fold_start: number, fold_end: number }
local function fold_tool_output(args)
  if args.fold_start >= args.fold_end or args.fold_start < 0 then
    return
  end

  local fold_text = "  " .. (config.display.chat.icons.chat_fold or "") .. " ..."
  local folds = require("codecompanion.interactions.chat.ui.folds")
  folds.fold_summaries[args.bufnr] = folds.fold_summaries[args.bufnr] or {}
  folds.fold_summaries[args.bufnr][args.fold_start] = {
    content = fold_text,
    type = "reasoning",
  }

  if args.winnr and vim.api.nvim_win_is_valid(args.winnr) then
    pcall(function()
      vim.api.nvim_win_call(args.winnr, function()
        vim.cmd(string.format("%d,%dfold", args.fold_start + 1, args.fold_end + 1))
      end)
    end)
  end
end

---Get the current 0-based line of an anchor extmark
---@param bufnr number
---@param anchor_id number
---@return number|nil
local function get_anchor_line(bufnr, anchor_id)
  local ok, pos = pcall(vim.api.nvim_buf_get_extmark_by_id, bufnr, NS_TOOL_ANCHORS, anchor_id, {})
  if ok and pos and #pos >= 1 then
    return pos[1]
  end
  return nil
end

---Update the summary line text and icon at the given 0-based row
---@param args { bufnr: number, row: number, text: string, status: string, icon_id: number|nil }
---@return number|nil icon_id The new icon extmark id
local function update_summary_line(args)
  pcall(vim.api.nvim_buf_set_lines, args.bufnr, args.row, args.row + 1, false, { args.text })
  if args.icon_id then
    pcall(vim.api.nvim_buf_del_extmark, args.bufnr, NS_TOOL_ICONS, args.icon_id)
  end
  local Icons = require("codecompanion.interactions.chat.ui.icons")
  return Icons.apply(args.bufnr, args.row, args.status, { virt_text_pos = "inline", priority = 120 })
end

---Detect fenced code blocks (opening/closing ```` pairs) in a list of lines.
---Returns an array of {start, stop} pairs (0-based offsets within the lines array).
---@param lines string[]
---@return table[] Array of {start=number, stop=number}
local function find_fenced_blocks(lines)
  local blocks = {}
  local fence_open = nil
  for i, line in ipairs(lines) do
    if line:match("^````") then
      if fence_open then
        table.insert(blocks, { start = fence_open, stop = i })
        fence_open = nil
      else
        fence_open = i
      end
    end
  end
  return blocks
end

---Insert multiline content below a 0-based row.
---Detects fenced code blocks and folds each independently based on tail_lines.
---@param args { chat: CodeCompanion.Chat, row: number, content: string, tail_lines: number }
---@return number total_lines Number of content lines inserted
local function insert_multiline_below(args)
  local lines = vim.split(args.content, "\n", { plain = true, trimempty = false })
  if lines[#lines] == "" then
    table.remove(lines)
  end
  local total = #lines
  if total == 0 then
    return 0
  end

  local insert_at = args.row + 1
  table.insert(lines, "")
  vim.api.nvim_buf_set_lines(args.chat.bufnr, insert_at, insert_at, false, lines)

  local blocks = find_fenced_blocks(lines)
  if #blocks > 0 then
    for _, block in ipairs(blocks) do
      local interior = block.stop - block.start - 1
      if interior > args.tail_lines then
        local fold_start = insert_at + block.start
        local fold_end = insert_at + block.stop - args.tail_lines - 1
        fold_tool_output({
          bufnr = args.chat.bufnr,
          winnr = args.chat.ui and args.chat.ui.winnr,
          fold_start = fold_start,
          fold_end = fold_end,
        })
      end
    end
  else
    local foldable = total - 1
    if foldable > args.tail_lines then
      local fold_start = insert_at + 1
      local fold_end = insert_at + total - args.tail_lines - 1
      fold_tool_output({
        bufnr = args.chat.bufnr,
        winnr = args.chat.ui and args.chat.ui.winnr,
        fold_start = fold_start,
        fold_end = fold_end,
      })
    end
  end

  return total
end

---Output tool call to the chat
---@param tool_call table
---@return nil
function AmpHandler:process_tool_call(tool_call)
  local id = tool_call.toolCallId

  local prev = self.tools[id]
  local merged = merge_tool_call(prev, tool_call)
  tool_call = merged or tool_call

  local adapter_opts = self.chat.adapter and self.chat.adapter.opts or {}
  local content, is_multiline = format_tool_message(tool_call, adapter_opts)

  if tool_call.status == "completed" then
    self.tools[id] = nil
  else
    self.tools[id] = merged
  end

  local bufnr = self.chat.bufnr
  local entry = AmpHandlerUI[bufnr][id]

  if entry then
    local row = get_anchor_line(bufnr, entry.anchor_id)
    if not row then
      AmpHandlerUI[bufnr][id] = nil
      return
    end

    self.chat.ui:unlock_buf()

    if is_multiline then
      local description = format_tool_description(tool_call)
      update_summary_line({
        bufnr = bufnr,
        row = row,
        text = description,
        status = tool_call.status or "in_progress",
        icon_id = entry.icon_id,
      })

      local body_start = row + 1
      local body_end = body_start + (entry.content_lines or 0)
      if body_end > body_start then
        pcall(vim.api.nvim_buf_set_lines, bufnr, body_start, body_end, false, {})
      end

      local tail_lines = adapter_opts.tool_output_tail_lines or 15
      local inserted = insert_multiline_below({
        chat = self.chat,
        row = row,
        content = content,
        tail_lines = tail_lines,
      })

      if tool_call.status == "completed" then
        AmpHandlerUI[bufnr][id] = nil
      else
        entry.content_lines = inserted
      end
    else
      local summary_text = content
      local new_icon_id = update_summary_line({
        bufnr = bufnr,
        row = row,
        text = summary_text,
        status = tool_call.status or "in_progress",
        icon_id = entry.icon_id,
      })
      entry.icon_id = new_icon_id

      if tool_call.status == "completed" then
        AmpHandlerUI[bufnr][id] = nil
      end
    end

    self.chat.ui:lock_buf()
    return
  end

  local status = tool_call.status or "in_progress"

  if is_multiline then
    local description = format_tool_description(tool_call)
    local line_number = self.chat:add_buf_message({
      role = require("codecompanion.config").constants.LLM_ROLE,
      content = description,
    }, {
      tools = { call_id = id },
      type = self.chat.MESSAGE_TYPES.TOOL_MESSAGE,
      virt_text_pos = "inline",
      no_fold = true,
    })

    if line_number then
      local anchor_row = line_number - 1
      local Icons = require("codecompanion.interactions.chat.ui.icons")
      local icon_id = Icons.apply(bufnr, anchor_row, status, { virt_text_pos = "inline", priority = 120 })

      self.chat.ui:unlock_buf()
      local tail_lines = adapter_opts.tool_output_tail_lines or 15
      local inserted = insert_multiline_below({
        chat = self.chat,
        row = anchor_row,
        content = content,
        tail_lines = tail_lines,
      })
      self.chat.ui:lock_buf()

      if status ~= "completed" and status ~= "error" then
        local anchor_id = vim.api.nvim_buf_set_extmark(bufnr, NS_TOOL_ANCHORS, anchor_row, 0, { right_gravity = true })
        AmpHandlerUI[bufnr][id] = { anchor_id = anchor_id, icon_id = icon_id, content_lines = inserted }
      end
    end
    return
  end

  local line_number = self.chat:add_buf_message({
    role = require("codecompanion.config").constants.LLM_ROLE,
    content = content,
  }, {
    tools = { call_id = id },
    type = self.chat.MESSAGE_TYPES.TOOL_MESSAGE,
    virt_text_pos = "inline",
    no_fold = true,
  })

  if line_number then
    local anchor_row = line_number - 1
    local Icons = require("codecompanion.interactions.chat.ui.icons")

    if status == "completed" or status == "error" then
      Icons.apply(bufnr, anchor_row, status, { virt_text_pos = "inline", priority = 120 })
    else
      local anchor_id = vim.api.nvim_buf_set_extmark(bufnr, NS_TOOL_ANCHORS, anchor_row, 0, { right_gravity = true })
      local icon_id = Icons.apply(bufnr, anchor_row, status, { virt_text_pos = "inline", priority = 120 })
      AmpHandlerUI[bufnr][id] = { anchor_id = anchor_id, icon_id = icon_id }
    end
  end
end

---Handle tool call notifications
---@param tool_call table
function AmpHandler:handle_tool_call(tool_call)
  self:_clear_prompt_area_if_listening()
  return self:process_tool_call(tool_call)
end

---Handle tool call updates and their respective status
---@param tool_call table
function AmpHandler:handle_tool_update(tool_call)
  return self:process_tool_call(tool_call)
end

---Handle usage statistics
---@param usage table Raw usage data (accepts both snake_case and camelCase field names)
function AmpHandler:handle_usage(usage)
  if not usage then
    return
  end

  local u = normalize_usage(usage)
  local total_context = u.input_tokens + u.cache_creation_input_tokens + u.cache_read_input_tokens

  self.chat.ui.tokens = total_context
  self.chat.ui.amp_usage = u
  self.chat.ui.amp_usage_display = format_usage_display(usage)

  amp_usage_by_bufnr[self.chat.bufnr] = self.chat.ui.amp_usage_display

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
  local threads_mod = require("codecompanion.amp.threads")
  local display_messages, last_usage = threads_mod.read_display_messages({ thread_id = thread_id })
  if not display_messages or #display_messages == 0 then
    return
  end

  local handler = AmpHandler.new(chat)
  local config_ = require("codecompanion.config")

  for i, msg in ipairs(display_messages) do
    if msg.role == "user" then
      chat:add_buf_message(
        { role = config_.constants.USER_ROLE, content = msg.content },
        { type = chat.MESSAGE_TYPES.USER_MESSAGE }
      )
    elseif msg.type == "reasoning" then
      handler:handle_thought_chunk(msg.content)
    elseif msg.type == "tool" then
      local tool_id = "restore_" .. i
      local final_status = msg.tool_is_error and "error" or "completed"
      handler:process_tool_call({
        toolCallId = tool_id,
        name = msg.tool_name or "unknown",
        input = msg.tool_input or {},
        content = msg.tool_result_content,
        is_error = msg.tool_is_error,
        status = final_status,
      })
    else
      handler:handle_message_chunk(msg.content)
    end
  end

  if last_usage then
    handler:handle_usage(last_usage)
  end

  chat.status = "success"
  chat:done(handler.output, handler.reasoning, {})

  vim.schedule(function()
    chat.ui.cursor.has_moved = false
    chat.ui.cursor.pos = nil
    chat.ui:follow()
  end)
end

---Create a new Amp connection for the given chat
---@param chat CodeCompanion.Chat The chat instance
---@return boolean
function AmpHandler.create_connection(chat)
  local handler = AmpHandler.new(chat)
  return handler:ensure_connection()
end

return AmpHandler
