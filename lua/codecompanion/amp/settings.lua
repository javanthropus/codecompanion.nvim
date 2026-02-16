--[[
===============================================================================
    File:       codecompanion/amp/settings.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Manages temporary Amp settings files for CodeCompanion sessions.
      Handles copying user settings, injecting permission rules for safe
      tools, and configuring delegate approval for dangerous operations.
===============================================================================
--]]

local log = require("codecompanion.utils.log")

local api = vim.api

local M = {}

---Find the directory containing the delegate approval script
---@return string|nil
function M.find_approve_script_dir()
  local paths = api.nvim_get_runtime_file("scripts/codecompanion-amp-approve", false)
  if paths and #paths > 0 then
    return vim.fn.fnamemodify(paths[1], ":h")
  end
  return nil
end

---Fetch builtin permissions from the Amp CLI.
---@param args { amp_cmd: string }
---@return table[] permissions List of builtin permission rules, empty on error
function M.fetch_builtin_permissions(args)
  local result = vim.system({ args.amp_cmd, "permissions", "list", "--builtin", "--json" }, { text = true }):wait()
  if result.code ~= 0 then
    log:warn("[amp::fetch_builtin_permissions] Failed to fetch builtin permissions (exit %d)", result.code)
    return {}
  end

  local ok, parsed = pcall(vim.json.decode, result.stdout or "")
  if not ok or type(parsed) ~= "table" then
    log:warn("[amp::fetch_builtin_permissions] Failed to parse builtin permissions")
    return {}
  end

  return parsed
end

---Create a temporary settings file for the Amp session with delegate approval.
---Copies the user's existing settings, appends Amp's builtin permission rules,
---and adds a delegate catch-all. Order: User > Builtin > Catch-all.
---@param args { amp_cmd: string }
---@return string|nil path Path to the temp settings file, nil on error
function M.create_session_settings(args)
  local user_settings_path = vim.fn.expand("~/.config/amp/settings.json")
  local settings = {}

  local user_file = io.open(user_settings_path, "r")
  if user_file then
    local content = user_file:read("*a")
    user_file:close()
    if content and content ~= "" then
      local ok, parsed = pcall(vim.json.decode, content)
      if ok and type(parsed) == "table" then
        settings = parsed
      else
        log:warn("[amp::create_session_settings] Failed to parse user settings, starting fresh")
      end
    end
  end

  -- User permissions come first (from user settings file)
  local permissions = settings["amp.permissions"] or {}

  -- Builtin permissions come next
  local builtin = M.fetch_builtin_permissions({ amp_cmd = args.amp_cmd })
  for _, rule in ipairs(builtin) do
    table.insert(permissions, rule)
  end

  -- Catch-all delegate comes last
  table.insert(permissions, {
    tool = "*",
    action = "delegate",
    to = "codecompanion-amp-approve",
  })
  settings["amp.permissions"] = permissions

  local tmpfile = vim.fn.tempname() .. "-amp-settings.json"
  local f = io.open(tmpfile, "w")
  if not f then
    log:error("[amp::create_session_settings] Failed to create temp settings file: %s", tmpfile)
    return nil
  end

  local ok, encoded = pcall(vim.json.encode, settings)
  if not ok then
    f:close()
    os.remove(tmpfile)
    log:error("[amp::create_session_settings] Failed to encode settings")
    return nil
  end

  f:write(encoded)
  f:close()

  return tmpfile
end

---Clean up a temporary settings file
---@param path string|nil
function M.cleanup(path)
  if path then
    pcall(os.remove, path)
  end
end

return M
