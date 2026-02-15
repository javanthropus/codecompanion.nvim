--[[
===============================================================================
    File:       codecompanion/interactions/chat/amp/slash_commands/thread.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Slash command for managing Amp threads (current project).
      Allows listing and switching between Amp threads.
===============================================================================
--]]

local log = require("codecompanion.utils.log")
local utils = require("codecompanion.utils")

---@class CodeCompanion.SlashCommand.Thread: CodeCompanion.SlashCommand
local SlashCommand = {}

---@param args CodeCompanion.SlashCommand
function SlashCommand.new(args)
  local self = setmetatable({
    Chat = args.Chat,
    config = args.config,
    context = args.context,
  }, { __index = SlashCommand })

  return self
end

---Show thread selection UI
---@param threads CodeCompanion.Amp.Thread[]
---@param current_thread_id string|nil
---@param Chat CodeCompanion.Chat
---@param scope_label string
local function show_thread_picker(threads, current_thread_id, Chat, scope_label)
  if not threads or #threads == 0 then
    return utils.notify("No threads found" .. scope_label, vim.log.levels.WARN)
  end

  local threads_mod = require("codecompanion.amp.threads")
  local roots = threads_mod.group_threads_by_handoff(threads)
  local entries = threads_mod.flatten_thread_trees({
    roots = roots,
    current_thread_id = current_thread_id,
  })

  local choices = {}
  local thread_map = {}
  for i, entry in ipairs(entries) do
    table.insert(choices, entry.display)
    thread_map[i] = entry.thread
  end

  vim.ui.select(choices, {
    prompt = "Select Amp Thread" .. scope_label .. ":",
    kind = "codecompanion.nvim",
  }, function(_, idx)
    if not idx then
      return
    end

    local selected = thread_map[idx]
    if selected.id == current_thread_id then
      return utils.notify("Already in this thread", vim.log.levels.INFO)
    end

    Chat.amp_connection:switch_thread(selected.id, function(success, switch_err)
      if not success then
        return utils.notify("Failed to switch thread: " .. (switch_err or "Unknown error"), vim.log.levels.ERROR)
      end

      Chat:clear({ restore_thread_id = selected.id })

      -- If blocked tool calls were resolved, Amp will auto-retry them.
      -- Listen for the response and lock the buffer while waiting.
      if Chat.amp_connection._state.resolved_blocked then
        local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
        local handler = AmpHandler.new(Chat)
        handler:listen_for_response()
        Chat.ui:lock_buf()
      end

      utils.notify("Switched to thread: " .. selected.title:sub(1, 40), vim.log.levels.INFO)

      if Chat.update_metadata then
        Chat:update_metadata()
      end

      utils.fire("ChatAmpThreadChanged", {
        old_thread_id = current_thread_id,
        new_thread_id = selected.id,
      })
    end)
  end)
end

---Execute the slash command
---@return nil
function SlashCommand:execute()
  local Chat = self.Chat

  if not Chat.amp_connection then
    return utils.notify("No Amp connection available", vim.log.levels.WARN)
  end

  local threads_mod = require("codecompanion.amp.threads")
  local current_thread_id = Chat.amp_connection:get_thread_id()

  threads_mod.list_local({
    workspace_only = true,
    callback = function(threads, err)
      if err then
        return utils.notify("Failed to list threads: " .. err, vim.log.levels.ERROR)
      end
      show_thread_picker(threads, current_thread_id, Chat, " (project)")
    end,
  })
end

return SlashCommand
