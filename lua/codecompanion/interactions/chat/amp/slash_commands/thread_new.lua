--[[
===============================================================================
    File:       codecompanion/interactions/chat/amp/slash_commands/thread_new.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Slash command for creating a new Amp thread.
===============================================================================
--]]

local log = require("codecompanion.utils.log")
local utils = require("codecompanion.utils")

---@class CodeCompanion.SlashCommand.ThreadNew: CodeCompanion.SlashCommand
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

  local current_thread_id = Chat.amp_connection:get_thread_id()

  vim.ui.select({ "Yes", "No" }, {
    prompt = "Start a new thread? This will disconnect from the current thread.",
  }, function(confirm)
    if confirm ~= "Yes" then
      return
    end

    -- Clear stale thread state before switching
    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    AmpHandler.clear_thread_state(Chat)

    -- Disconnect and clear thread continuation to start fresh
    Chat.amp_connection:disconnect()
    Chat.amp_connection.continue_thread_id = nil

    -- Clear the chat buffer so old messages aren't resent
    Chat:clear()

    -- Reconnect to start a new thread
    local success = Chat.amp_connection:connect_and_initialize()
    if not success then
      return utils.notify("Failed to create new thread", vim.log.levels.ERROR)
    end

    utils.notify("Started new thread", vim.log.levels.INFO)

    if Chat.update_metadata then
      Chat:update_metadata()
    end

    utils.fire("ChatAmpThreadNew", {
      old_thread_id = current_thread_id,
      new_thread_id = Chat.amp_connection:get_thread_id(),
    })
  end)
end

return SlashCommand
