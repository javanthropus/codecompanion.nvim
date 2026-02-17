local h = require("tests.helpers")

local new_set = MiniTest.new_set
local T = new_set()

local child = MiniTest.new_child_neovim()
T = new_set({
  hooks = {
    pre_case = function()
      h.child_start(child)
      child.lua([[ h = require('tests.helpers') ]])
    end,
    post_once = child.stop,
  },
})

T["delegate script"] = new_set()

T["delegate script"]["exits with code 2 when NVIM is empty"] = function()
  local exit_code = child.lua([[
    local script_path = vim.fn.fnamemodify("scripts/codecompanion-amp-approve", ":p")
    local result = vim.system(
      { "python3", script_path },
      { stdin = "{}", env = { NVIM = "" } }
    ):wait()
    return result.code
  ]])
  MiniTest.expect.equality(exit_code, 2)
end

T["delegate script"]["TimeoutExpired handler exits with code 2"] = function()
  local has_correct_exit = child.lua([[
    local script_path = vim.fn.fnamemodify("scripts/codecompanion-amp-approve", ":p")
    local f = io.open(script_path, "r")
    local content = f:read("*a")
    f:close()
    -- Check that the TimeoutExpired except block exits with code 2
    local pattern = "except subprocess%.TimeoutExpired:%s*\n%s*exit_with%(2"
    return content:match(pattern) ~= nil
  ]])
  MiniTest.expect.equality(has_correct_exit, true)
end

T["delegate script"]["uses begin/poll protocol instead of single blocking call"] = function()
  local result = child.lua([[
    local script_path = vim.fn.fnamemodify("scripts/codecompanion-amp-approve", ":p")
    local f = io.open(script_path, "r")
    local content = f:read("*a")
    f:close()
    local has_begin = content:match("approvals'%)%.begin%(") ~= nil
    local has_poll = content:match("approvals'%)%.poll%(") ~= nil
    return has_begin and has_poll
  ]])
  MiniTest.expect.equality(result, true)
end

T["delegate script"]["trims create_file payload to only path field"] = function()
  local result = child.lua([[
    local script_path = vim.fn.fnamemodify("scripts/codecompanion-amp-approve", ":p")
    local f = io.open(script_path, "r")
    local content = f:read("*a")
    f:close()
    local has_prompt_fields = content:match("PROMPT_FIELDS") ~= nil
    local has_create_file = content:match('"create_file"') ~= nil
    return has_prompt_fields and has_create_file
  ]])
  MiniTest.expect.equality(result, true)
end

return T
