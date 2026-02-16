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

---Execute the slash command
---@return nil
function SlashCommand:execute()
  local Chat = self.Chat

  if not Chat.amp_connection then
    return utils.notify("No Amp connection available", vim.log.levels.WARN)
  end

  local threads_mod = require("codecompanion.amp.threads")
  local thread_picker = require("codecompanion.interactions.chat.amp.slash_commands.thread_picker")
  local current_thread_id = Chat.amp_connection:get_thread_id()

  threads_mod.list_local({
    workspace_only = true,
    callback = function(threads, err)
      if err then
        return utils.notify("Failed to list threads: " .. err, vim.log.levels.ERROR)
      end
      thread_picker.show({
        threads = threads,
        current_thread_id = current_thread_id,
        Chat = Chat,
        scope_label = " (project)",
      })
    end,
  })
end

return SlashCommand
