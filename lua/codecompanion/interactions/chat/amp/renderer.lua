--[[
===============================================================================
    File:       codecompanion/interactions/chat/amp/renderer.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Buffer rendering operations for Amp tool calls in CodeCompanion chat.

    Maintainer notes:
      * All multi-line tool descriptions and outputs must be fenced and folded.
      * Any exceptions to that rule will be handled on a case-by-case basis.
===============================================================================
--]]

local config = require("codecompanion.config")

local M = {}

local AmpHandlerUI = {} -- Cache of tool call UI states by chat buffer

local NS_TOOL_ANCHORS = vim.api.nvim_create_namespace("CodeCompanion-amp-tool-anchors")
local NS_TOOL_ICONS = vim.api.nvim_create_namespace("CodeCompanion-tool_icons")

local tool_formatters = require("codecompanion.amp.tool_formatters")
local format_tool_description = tool_formatters.format_description
local format_tool_message = tool_formatters.format_message

local SUBAGENT_CONTINUATION = "│  "
local SUBAGENT_BRANCH = "├─ "

---Prefix every line of a string with continuation line art for subagent output
---@param text string
---@return string
local function prefix_subagent(text)
  local lines = vim.split(text, "\n", { plain = true })
  for i, line in ipairs(lines) do
    lines[i] = SUBAGENT_CONTINUATION .. line
  end
  return table.concat(lines, "\n")
end

---Prefix a single-line string with branch line art for subagent tool headers
---@param text string
---@return string
local function prefix_subagent_branch(text)
  return SUBAGENT_BRANCH .. text
end

M.prefix_subagent = prefix_subagent
M.prefix_subagent_branch = prefix_subagent_branch

---Initialize the UI state cache for a chat buffer
---@param bufnr number
function M.init_ui(bufnr)
  AmpHandlerUI[bufnr] = {}
end

---Merge an incoming tool call/update into the cache
---@param existing table|nil
---@param incoming table|nil
---@return table
function M.merge_tool_call(existing, incoming)
  local out = vim.deepcopy(existing or {})
  for k, v in pairs(incoming or {}) do
    if v ~= vim.NIL then
      out[k] = v
    end
  end
  return out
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
  local Icons = require("codecompanion.interactions.chat.ui.icons")
  return Icons.apply(args.bufnr, args.row, args.status, { virt_text_pos = "inline", priority = 120, id = args.icon_id })
end

---Detect fenced code blocks (opening/closing ```` pairs) in a list of lines.
---Handles both plain and indented fences (e.g. subagent output).
---Returns an array of {start, stop} pairs (0-based offsets within the lines array).
---@param lines string[]
---@return table[] Array of {start=number, stop=number}
local function find_fenced_blocks(lines)
  local blocks = {}
  local fence_open = nil
  for i, line in ipairs(lines) do
    if line:match("^%s*````") then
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

---Whether a tool call status indicates the tool is still in progress and
---its UI entry should be tracked for future updates.
---@param status string
---@return boolean
local function should_track_ui(status)
  return status ~= "completed" and status ~= "error"
end

---Create an anchor extmark and cache a UI entry for a tool call so that
---future updates can locate and modify it.
---@param args { bufnr: number, id: string, row: number, icon_id: number|nil, content_lines: number|nil }
local function create_ui_entry(args)
  local anchor_id = vim.api.nvim_buf_set_extmark(args.bufnr, NS_TOOL_ANCHORS, args.row, 0, { right_gravity = true })
  AmpHandlerUI[args.bufnr][args.id] = {
    anchor_id = anchor_id,
    icon_id = args.icon_id,
    content_lines = args.content_lines,
  }
end

---Output tool call to the chat buffer
---@param args { chat: CodeCompanion.Chat, tools_cache: table, tool_call: table }
---@return nil
function M.process_tool_call(args)
  local chat = args.chat
  local tools_cache = args.tools_cache
  local tool_call = args.tool_call

  local id = tool_call.toolCallId

  local prev = tools_cache[id]
  local merged = M.merge_tool_call(prev, tool_call)
  tool_call = merged or tool_call

  local adapter_opts = chat.adapter and chat.adapter.opts or {}
  local content, is_multiline = format_tool_message(tool_call, adapter_opts)
  local is_sub = tool_call.parent_tool_use_id ~= nil
  local status = tool_call.status or "in_progress"

  if is_sub and is_multiline then
    content = prefix_subagent(content)
  end

  -- Compute the summary/header line text once
  local header
  if is_multiline then
    header = format_tool_description(tool_call)
  else
    header = content
  end
  if is_sub then
    header = prefix_subagent_branch(header)
  end

  if status == "completed" then
    tools_cache[id] = nil
  else
    tools_cache[id] = merged
  end

  local bufnr = chat.bufnr
  local tail_lines = adapter_opts.tool_output_tail_lines or 15
  local entry = AmpHandlerUI[bufnr][id]

  -- Update an existing tool call entry in-place
  if entry then
    local row = get_anchor_line(bufnr, entry.anchor_id)
    if not row then
      AmpHandlerUI[bufnr][id] = nil
      return
    end

    chat.ui:unlock_buf()

    if is_multiline then
      update_summary_line({
        bufnr = bufnr,
        row = row,
        text = header,
        status = status,
        icon_id = entry.icon_id,
      })

      local body_start = row + 1
      local body_end = body_start + (entry.content_lines or 0)
      if body_end > body_start then
        pcall(vim.api.nvim_buf_set_lines, bufnr, body_start, body_end, false, {})
      end
      entry.content_lines = insert_multiline_below({
        chat = chat,
        row = row,
        content = content,
        tail_lines = tail_lines,
      })
    else
      entry.icon_id = update_summary_line({
        bufnr = bufnr,
        row = row,
        text = header,
        status = status,
        icon_id = entry.icon_id,
      })
    end

    if not should_track_ui(status) then
      AmpHandlerUI[bufnr][id] = nil
    end

    chat.ui:lock_buf()
    chat.ui:follow()
    return
  end

  -- Write a new tool call entry to the buffer
  local line_number = chat:add_buf_message({
    role = config.constants.LLM_ROLE,
    content = header,
  }, {
    tools = { call_id = id },
    type = chat.MESSAGE_TYPES.TOOL_MESSAGE,
    virt_text_pos = "inline",
    no_fold = true,
  })

  if not line_number then
    return
  end

  local anchor_row = line_number - 1
  local Icons = require("codecompanion.interactions.chat.ui.icons")
  local icon_id = Icons.apply(bufnr, anchor_row, status, { virt_text_pos = "inline", priority = 120 })

  local inserted
  if is_multiline then
    chat.ui:unlock_buf()
    inserted = insert_multiline_below({
      chat = chat,
      row = anchor_row,
      content = content,
      tail_lines = tail_lines,
    })
    chat.ui:lock_buf()
  end

  if should_track_ui(status) then
    create_ui_entry({ bufnr = bufnr, id = id, row = anchor_row, icon_id = icon_id, content_lines = inserted })
  end

  if is_multiline then
    chat.ui:follow()
  end
end

return M
