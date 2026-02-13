--[[
===============================================================================
    File:       codecompanion/adapters/amp/init.lua
    Author:     Jeremy Bopp (based on ACP adapter implementation by Oli Morris)
-------------------------------------------------------------------------------
    Description:
      Amp adapter base class for CodeCompanion.
===============================================================================
--]]

local config = require("codecompanion.config")
local log = require("codecompanion.utils.log")
local shared = require("codecompanion.adapters.shared")

---@class CodeCompanion.AmpAdapter
---@field name string The name of the adapter
---@field type string|"amp" The type of the adapter
---@field formatted_name string The formatted name of the adapter
---@field roles table The mapping of roles in the config to the LLM's defined roles
---@field commands { default: table, [string]: table } The list of possible commands for the adapter
---@field opts? table Additional options for the adapter
---@field defaults? table Default settings for the adapter
---@field env? table Environment variables
---@field env_replaced? table Replacement of environment variables with their actual values
---@field handlers table Functions which link the output from the request to CodeCompanion
local Adapter = {}

---@return CodeCompanion.AmpAdapter
function Adapter.new(args)
  return setmetatable(args, { __index = Adapter })
end

Adapter.map_roles = shared.map_roles

---Extend an existing adapter
---@param adapter table|string|function
---@param opts? table
---@return CodeCompanion.AmpAdapter
function Adapter.extend(adapter, opts)
  local ok
  local adapter_config
  opts = opts or {}

  if type(adapter) == "string" then
    ok, adapter_config = pcall(require, "codecompanion.adapters.amp." .. adapter)
    if not ok then
      adapter_config = (config.adapters.amp and config.adapters.amp[adapter]) or config.adapters[adapter]
      if type(adapter_config) == "function" then
        adapter_config = adapter_config()
      end
    end
  elseif type(adapter) == "function" then
    adapter_config = adapter()
  else
    adapter_config = adapter
  end

  if not adapter_config then
    return log:error("[adapters::amp::extend] Adapter not found: %s", adapter)
  end

  adapter_config = vim.tbl_deep_extend("force", {}, vim.deepcopy(adapter_config), opts or {})

  return Adapter.new(adapter_config)
end

---Resolve an adapter
---@param adapter? CodeCompanion.AmpAdapter|string|function
---@param opts? table
---@return CodeCompanion.AmpAdapter
function Adapter.resolve(adapter, opts)
  adapter = adapter or config.interactions.chat.adapter
  opts = opts or {}

  if type(adapter) == "table" then
    if adapter.name and not adapter.type then
      log:trace("[adapters::amp::resolve] Table adapter: %s", adapter.name)
      return Adapter.resolve(adapter.name)
    end
    adapter = Adapter.new(adapter)
  elseif type(adapter) == "string" then
    if not config.adapters.amp or not config.adapters.amp[adapter] then
      return log:error("[adapters::amp::resolve] Adapter not found: %s", adapter)
    end
    adapter = Adapter.extend(config.adapters.amp[adapter] or adapter, opts)
  elseif type(adapter) == "function" then
    adapter = adapter()
  end

  if adapter.commands and adapter.commands.default then
    adapter.commands.selected = adapter.commands.default
  end

  return adapter
end

---Check if an adapter has already been resolved
---@param adapter CodeCompanion.AmpAdapter|string|function|nil
---@return boolean
function Adapter.resolved(adapter)
  if adapter and getmetatable(adapter) and getmetatable(adapter).__index == Adapter then
    return true
  end
  return false
end

---Make an adapter safe for serialization
---@param adapter CodeCompanion.AmpAdapter
---@return table
function Adapter.make_safe(adapter)
  return {
    name = adapter.name,
    formatted_name = adapter.formatted_name,
    type = adapter.type,
    commands = adapter.commands,
    defaults = adapter.defaults,
    opts = adapter.opts,
    handlers = adapter.handlers,
  }
end

return Adapter
