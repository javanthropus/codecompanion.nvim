--[[
===============================================================================
    File:       codecompanion/interactions/chat/amp/slash_commands/handoff.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Slash command for manually triggering an Amp thread handoff.
      Creates a new thread that continues from the current thread's context.
===============================================================================
--]]

local log = require("codecompanion.utils.log")
local utils = require("codecompanion.utils")

---@class CodeCompanion.SlashCommand.Handoff: CodeCompanion.SlashCommand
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
  local current_thread_id = Chat.amp_connection:get_thread_id()

  if not current_thread_id then
    return utils.notify("No active thread to handoff from", vim.log.levels.WARN)
  end

  vim.ui.input({
    prompt = "Handoff goal (what should continue in new thread): ",
    default = "Continue the conversation",
  }, function(goal)
    if not goal or goal == "" then
      return
    end

    utils.notify("Creating handoff...", vim.log.levels.INFO)

    threads_mod.handoff({
      thread_id = current_thread_id,
      goal = goal,
      callback = function(new_thread_id, err)
        if err or not new_thread_id then
          return utils.notify("Handoff failed: " .. (err or "Unknown error"), vim.log.levels.ERROR)
        end

        log:info("[handoff] Created new thread %s from %s", new_thread_id, current_thread_id)

        -- Switch to the new thread
        Chat.amp_connection:switch_thread(new_thread_id, function(success, switch_err)
          if not success then
            return utils.notify("Handoff created but failed to switch: " .. (switch_err or "Unknown error"), vim.log.levels.ERROR)
          end

          Chat:clear()

          utils.notify("Handed off to new thread", vim.log.levels.INFO)

          if Chat.update_metadata then
            Chat:update_metadata()
          end

          utils.fire("ChatAmpThreadHandoff", {
            old_thread_id = current_thread_id,
            new_thread_id = new_thread_id,
            goal = goal,
          })
        end)
      end,
    })
  end)
end

return SlashCommand
