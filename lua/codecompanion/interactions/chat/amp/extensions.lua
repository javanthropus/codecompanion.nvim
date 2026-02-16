--[[
===============================================================================
    File:       codecompanion/interactions/chat/amp/extensions.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      One-time registration of Amp-specific slash commands and display
      customizations for CodeCompanion chat.
===============================================================================
--]]

local config = require("codecompanion.config")
local log = require("codecompanion.utils.log")

local M = {}

-- Track whether we've registered the Amp extensions
local amp_extensions_registered = false

-- Store the original token_count function to chain with
local original_token_count = nil

-- Map of chat buffer numbers to their amp usage display strings
local amp_usage_by_bufnr = {}

---Check if the adapter is an Amp adapter
---@param opts { adapter: CodeCompanion.HTTPAdapter|CodeCompanion.ACPAdapter|CodeCompanion.AmpAdapter }
---@return boolean
function M.is_amp_enabled(opts)
  return opts.adapter ~= nil and opts.adapter.type == "amp"
end

---Register Amp-specific slash commands and display customizations dynamically
function M.register()
  if amp_extensions_registered then
    return
  end

  -- Add /thread command for Amp adapters (project-specific threads)
  config.interactions.chat.slash_commands["thread"] = {
    callback = "interactions.chat.amp.slash_commands.thread",
    description = "List and switch Amp threads (current project)",
    enabled = M.is_amp_enabled,
    opts = {
      contains_code = false,
    },
  }

  -- Add /thread-all command for Amp adapters (all threads)
  config.interactions.chat.slash_commands["thread-all"] = {
    callback = "interactions.chat.amp.slash_commands.thread_all",
    description = "List and switch Amp threads (all projects)",
    enabled = M.is_amp_enabled,
    opts = {
      contains_code = false,
    },
  }

  -- Add /thread-new command for Amp adapters
  config.interactions.chat.slash_commands["thread-new"] = {
    callback = "interactions.chat.amp.slash_commands.thread_new",
    description = "Start a new Amp thread",
    enabled = M.is_amp_enabled,
    opts = {
      contains_code = false,
    },
  }

  -- Add /handoff command for Amp adapters
  config.interactions.chat.slash_commands["handoff"] = {
    callback = "interactions.chat.amp.slash_commands.handoff",
    description = "Create a handoff to a new Amp thread",
    enabled = M.is_amp_enabled,
    opts = {
      contains_code = false,
    },
  }

  original_token_count = config.display.chat.token_count
  config.display.chat.token_count = function(tokens, adapter, bufnr)
    if adapter and adapter.type == "amp" then
      bufnr = bufnr or vim.api.nvim_get_current_buf()
      if amp_usage_by_bufnr[bufnr] then
        return amp_usage_by_bufnr[bufnr]
      end
    end
    if type(original_token_count) == "function" then
      return original_token_count(tokens, adapter, bufnr)
    end
    return " (" .. tokens .. " tokens)"
  end

  amp_extensions_registered = true
  log:debug("[amp::handler] Registered Amp extensions (slash commands, token display)")
end

---Store amp usage display data for a chat buffer
---@param bufnr number
---@param display table
---@param opts? { keep_existing?: boolean }
function M.set_usage_display(bufnr, display, opts)
  opts = opts or {}
  if opts.keep_existing and amp_usage_by_bufnr[bufnr] then
    return
  end
  amp_usage_by_bufnr[bufnr] = display
end

---Clear amp usage display data for a chat buffer
---@param bufnr number
function M.clear_usage_display(bufnr)
  amp_usage_by_bufnr[bufnr] = nil
end

return M
