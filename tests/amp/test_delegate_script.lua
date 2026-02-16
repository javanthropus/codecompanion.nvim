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
    -- Check that the TimeoutExpired except block uses sys.exit(2)
    local pattern = "except subprocess%.TimeoutExpired:%s*\n%s*sys%.exit%(2%)"
    return content:match(pattern) ~= nil
  ]])
  MiniTest.expect.equality(has_correct_exit, true)
end

return T
