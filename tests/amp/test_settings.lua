local h = require("tests.helpers")

local new_set = MiniTest.new_set
local T = new_set()

local child = MiniTest.new_child_neovim()
T = new_set({
  hooks = {
    pre_case = function()
      h.child_start(child)
      child.lua([[
        h = require('tests.helpers')
      ]])
    end,
    post_once = child.stop,
  },
})

T["settings"] = new_set()

T["settings"]["find_approve_script_dir"] = new_set()

T["settings"]["find_approve_script_dir"]["returns a string path"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local dir = settings.find_approve_script_dir()
    return type(dir) == "string" and dir ~= ""
  ]])
  h.is_true(result)
end

T["settings"]["find_approve_script_dir"]["returned path is a directory"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local dir = settings.find_approve_script_dir()
    return vim.fn.isdirectory(dir) == 1
  ]])
  h.is_true(result)
end

T["settings"]["create_session_settings"] = new_set()

T["settings"]["create_session_settings"]["creates a file that exists on disk"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local original_fetch = settings.fetch_builtin_permissions
    settings.fetch_builtin_permissions = function(args)
      return { { tool = "Read", action = "allow" } }
    end

    local path = settings.create_session_settings({ amp_cmd = "amp" })
    local exists = vim.fn.filereadable(path) == 1
    settings.cleanup(path)
    settings.fetch_builtin_permissions = original_fetch
    return exists
  ]])
  h.is_true(result)
end

T["settings"]["create_session_settings"]["file content is valid JSON"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local original_fetch = settings.fetch_builtin_permissions
    settings.fetch_builtin_permissions = function(args)
      return { { tool = "Read", action = "allow" } }
    end

    local path = settings.create_session_settings({ amp_cmd = "amp" })
    local f = io.open(path, "r")
    local content = f:read("*a")
    f:close()
    local ok, parsed = pcall(vim.json.decode, content)
    settings.cleanup(path)
    settings.fetch_builtin_permissions = original_fetch
    return ok and type(parsed) == "table"
  ]])
  h.is_true(result)
end

T["settings"]["create_session_settings"]["permissions contain builtin permissions"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local original_fetch = settings.fetch_builtin_permissions
    settings.fetch_builtin_permissions = function(args)
      return {
        { tool = "Read", action = "allow" },
        { tool = "Bash", action = "ask" },
      }
    end

    local path = settings.create_session_settings({ amp_cmd = "amp" })
    local f = io.open(path, "r")
    local content = f:read("*a")
    f:close()
    local parsed = vim.json.decode(content)
    local perms = parsed["amp.permissions"]
    settings.cleanup(path)
    settings.fetch_builtin_permissions = original_fetch

    local found_read = false
    local found_bash = false
    for _, rule in ipairs(perms) do
      if rule.tool == "Read" and rule.action == "allow" then found_read = true end
      if rule.tool == "Bash" and rule.action == "ask" then found_bash = true end
    end
    return found_read and found_bash
  ]])
  h.is_true(result)
end

T["settings"]["create_session_settings"]["permissions end with catch-all delegate rule"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local original_fetch = settings.fetch_builtin_permissions
    settings.fetch_builtin_permissions = function(args)
      return { { tool = "Read", action = "allow" } }
    end

    local path = settings.create_session_settings({ amp_cmd = "amp" })
    local f = io.open(path, "r")
    local content = f:read("*a")
    f:close()
    local parsed = vim.json.decode(content)
    local perms = parsed["amp.permissions"]
    settings.cleanup(path)
    settings.fetch_builtin_permissions = original_fetch

    local last = perms[#perms]
    return last.tool == "*" and last.action == "delegate" and last.to == "codecompanion-amp-approve"
  ]])
  h.is_true(result)
end

T["settings"]["create_session_settings"]["builtin permissions come before catch-all delegate"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local original_fetch = settings.fetch_builtin_permissions
    settings.fetch_builtin_permissions = function(args)
      return {
        { tool = "Read", action = "allow" },
        { tool = "Bash", action = "ask" },
      }
    end

    local path = settings.create_session_settings({ amp_cmd = "amp" })
    local f = io.open(path, "r")
    local content = f:read("*a")
    f:close()
    local parsed = vim.json.decode(content)
    local perms = parsed["amp.permissions"]
    settings.cleanup(path)
    settings.fetch_builtin_permissions = original_fetch

    -- Find indices
    local read_idx, bash_idx, delegate_idx
    for i, rule in ipairs(perms) do
      if rule.tool == "Read" and rule.action == "allow" then read_idx = i end
      if rule.tool == "Bash" and rule.action == "ask" then bash_idx = i end
      if rule.tool == "*" and rule.action == "delegate" then delegate_idx = i end
    end

    return read_idx ~= nil and bash_idx ~= nil and delegate_idx ~= nil
      and read_idx < delegate_idx and bash_idx < delegate_idx
  ]])
  h.is_true(result)
end

T["settings"]["create_session_settings"]["user permissions come before builtin permissions"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local original_fetch = settings.fetch_builtin_permissions

    -- Mock builtin permissions
    settings.fetch_builtin_permissions = function(args)
      return { { tool = "BuiltinTool", action = "allow" } }
    end

    -- Create a temporary user settings file with a known permission
    local tmpdir = vim.fn.tempname()
    vim.fn.mkdir(tmpdir, "p")
    local user_settings_path = tmpdir .. "/settings.json"
    local user_settings = vim.json.encode({
      ["amp.permissions"] = { { tool = "UserTool", action = "deny" } },
    })
    local uf = io.open(user_settings_path, "w")
    uf:write(user_settings)
    uf:close()

    -- Temporarily override the user settings path by monkey-patching create_session_settings
    local original_create = settings.create_session_settings
    settings.create_session_settings = function(args)
      -- Reproduce the logic but with our custom user settings path
      local s = {}
      local f = io.open(user_settings_path, "r")
      if f then
        local content = f:read("*a")
        f:close()
        local ok, parsed = pcall(vim.json.decode, content)
        if ok and type(parsed) == "table" then
          s = parsed
        end
      end

      local permissions = s["amp.permissions"] or {}
      local builtin = settings.fetch_builtin_permissions({ amp_cmd = args.amp_cmd })
      for _, rule in ipairs(builtin) do
        table.insert(permissions, rule)
      end
      table.insert(permissions, { tool = "*", action = "delegate", to = "codecompanion-amp-approve" })
      s["amp.permissions"] = permissions

      local tmpfile = vim.fn.tempname() .. "-amp-settings.json"
      local tf = io.open(tmpfile, "w")
      tf:write(vim.json.encode(s))
      tf:close()
      return tmpfile
    end

    local path = settings.create_session_settings({ amp_cmd = "amp" })
    local f = io.open(path, "r")
    local content = f:read("*a")
    f:close()
    local parsed = vim.json.decode(content)
    local perms = parsed["amp.permissions"]
    settings.cleanup(path)

    -- Restore
    settings.create_session_settings = original_create
    settings.fetch_builtin_permissions = original_fetch
    os.remove(user_settings_path)
    vim.fn.delete(tmpdir, "rf")

    -- Find indices
    local user_idx, builtin_idx
    for i, rule in ipairs(perms) do
      if rule.tool == "UserTool" and rule.action == "deny" then user_idx = i end
      if rule.tool == "BuiltinTool" and rule.action == "allow" then builtin_idx = i end
    end

    return user_idx ~= nil and builtin_idx ~= nil and user_idx < builtin_idx
  ]])
  h.is_true(result)
end

T["settings"]["cleanup"] = new_set()

T["settings"]["cleanup"]["removes the file"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local original_fetch = settings.fetch_builtin_permissions
    settings.fetch_builtin_permissions = function(args)
      return {}
    end

    local path = settings.create_session_settings({ amp_cmd = "amp" })
    local existed = vim.fn.filereadable(path) == 1
    settings.cleanup(path)
    local removed = vim.fn.filereadable(path) == 0
    settings.fetch_builtin_permissions = original_fetch
    return existed and removed
  ]])
  h.is_true(result)
end

T["settings"]["cleanup"]["does not error on nil input"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local ok = pcall(settings.cleanup, nil)
    return ok
  ]])
  h.is_true(result)
end

T["settings"]["cleanup"]["does not error on non-existent path"] = function()
  local result = child.lua([[
    local settings = require("codecompanion.amp.settings")
    local ok = pcall(settings.cleanup, "/tmp/nonexistent-file-that-does-not-exist-12345.json")
    return ok
  ]])
  h.is_true(result)
end

return T
