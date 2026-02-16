--[[
===============================================================================
    File:       codecompanion/interactions/chat/amp/restore.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Restores an Amp thread's history into a CodeCompanion chat buffer
      using the same rendering paths as live operation.
===============================================================================
--]]

local renderer = require("codecompanion.interactions.chat.amp.renderer")

local M = {}

---Restore a thread's history into the chat buffer using the same rendering
---paths as live operation.
---@param chat CodeCompanion.Chat
---@param thread_id string
---@return nil
function M.restore_thread(chat, thread_id)
  local threads_mod = require("codecompanion.amp.threads")
  local display_messages, last_usage = threads_mod.read_display_messages({ thread_id = thread_id })
  if not display_messages or #display_messages == 0 then
    return
  end

  local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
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
      renderer.process_tool_call({
        chat = chat,
        tools_cache = handler.tools,
        tool_call = {
          toolCallId = tool_id,
          name = msg.tool_name or "unknown",
          input = msg.tool_input or {},
          content = msg.tool_result_content,
          is_error = msg.tool_is_error,
          status = final_status,
        },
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

return M
