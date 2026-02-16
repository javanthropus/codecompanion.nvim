--[[
===============================================================================
    File:       codecompanion/adapters/amp/amp.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Amp CLI adapter for CodeCompanion.
      Uses Amp's --stream-json and --stream-json-input for communication.
===============================================================================
--]]

---@class CodeCompanion.AmpAdapter.Amp: CodeCompanion.AmpAdapter
return {
  name = "amp",
  formatted_name = "Amp",
  type = "amp",
  roles = {
    llm = "assistant",
    user = "user",
  },
  opts = {
    vision = true,
    allow_resume_other_user_threads = false, -- Allow resuming threads created in different contexts (e.g., CLI vs plugin)
    approve_commands = true, -- Show a Neovim confirmation dialog for Bash commands that require approval
    tool_output_max_lines = 200, -- Maximum lines to display from tool output (Bash, Grep, etc.)
    tool_output_tail_lines = 15, -- Number of trailing lines visible outside the fold
    mode = nil, -- Amp agent mode: "smart", "rush", "deep", or "free" (nil = Amp default)
    show_mode = true, -- Display the current agent mode right-justified on the user prompt header
  },
  commands = {
    -- By default, Bash commands requiring approval are delegated to a
    -- Neovim confirmation dialog (see opts.approve_commands above).
    -- Set approve_commands = false to disable this and fall back to
    -- Amp's default behavior (rejecting unapproved commands).
    -- Select the "dangerously_allow_all" command variant to bypass
    -- all permission checks entirely.
    default = {
      "amp",
      "--execute",
      "--stream-json",
      "--stream-json-input",
      "--stream-json-thinking",
    },
    dangerously_allow_all = {
      "amp",
      "--execute",
      "--stream-json",
      "--stream-json-input",
      "--stream-json-thinking",
      "--dangerously-allow-all",
    },
  },
  defaults = {
    timeout = 60000, -- 60 seconds (Amp can take longer due to tool use)
  },
  env = {
    AMP_API_KEY = "AMP_API_KEY",
  },
  handlers = {
    ---@param _ CodeCompanion.AmpAdapter
    ---@return boolean
    setup = function(_)
      return true
    end,

    ---@param _ CodeCompanion.AmpAdapter
    ---@param messages table
    ---@param _ table
    ---@return table
    form_messages = function(_, messages, _)
      local formed = {}

      for _, msg in ipairs(messages) do
        local role = msg.role
        if role == "llm" or role == "assistant" then
          role = "assistant"
        elseif role == "user" then
          role = "user"
        elseif role == "system" then
          role = "system"
        end

        local content = msg.content
        if type(content) == "string" then
          content = { { type = "text", text = content } }
        end

        table.insert(formed, {
          role = role,
          content = content,
        })
      end

      return formed
    end,

    ---@param _ CodeCompanion.AmpAdapter
    ---@param code number
    ---@return nil
    on_exit = function(_, code)
      if code ~= 0 then
        require("codecompanion.utils.log"):warn("[amp::on_exit] Amp exited with code %d", code)
      end
    end,
  },
}
