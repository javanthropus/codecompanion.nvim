--[[
===============================================================================
    File:       codecompanion/interactions/chat/amp/slash_commands/thread_picker.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Shared thread picker UI and switch logic for Amp thread slash commands.
      Used by /thread and /thread-all to avoid duplicating the picker and
      switch callback.
===============================================================================
--]]

local utils = require("codecompanion.utils")

local M = {}

---Show thread selection UI and handle switching
---@param args { threads: CodeCompanion.Amp.Thread[], current_thread_id: string|nil, Chat: CodeCompanion.Chat, scope_label: string }
function M.show(args)
  local threads = args.threads
  local current_thread_id = args.current_thread_id
  local Chat = args.Chat
  local scope_label = args.scope_label or ""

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

    -- Clear stale thread state before switching
    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    AmpHandler.clear_thread_state(Chat)

    Chat.amp_connection:switch_thread(selected.id, function(success, switch_err)
      if not success then
        return utils.notify("Failed to switch thread: " .. (switch_err or "Unknown error"), vim.log.levels.ERROR)
      end

      Chat:clear({ restore_thread_id = selected.id })

      -- If blocked tool calls were resolved, Amp will auto-retry them.
      -- Listen for the response and lock the buffer while waiting.
      if Chat.amp_connection._state.resolved_blocked then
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

return M
