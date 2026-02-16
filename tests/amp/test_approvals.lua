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

T["request"] = new_set()
T["request"]["input validation"] = new_set()

T["request"]["input validation"]["returns 1 for nil payload"] = function()
  local result = child.lua([[
    local approvals = require("codecompanion.amp.approvals")
    return approvals.request(nil)
  ]])
  h.eq(1, result)
end

T["request"]["input validation"]["returns 1 for non-table payload"] = function()
  local result = child.lua([[
    local approvals = require("codecompanion.amp.approvals")
    return approvals.request("not a table")
  ]])
  h.eq(1, result)
end

T["request"]["confirm choices"] = new_set()

T["request"]["confirm choices"]["returns 0 when user selects Allow"] = function()
  local result = child.lua([[
    vim.fn.confirm = function() return 1 end
    local approvals = require("codecompanion.amp.approvals")
    return approvals.request({ tool = "Bash", args = { cmd = "echo hello" } })
  ]])
  h.eq(0, result)
end

T["request"]["confirm choices"]["returns 0 when user selects Allow for Session"] = function()
  local result = child.lua([[
    vim.fn.confirm = function() return 2 end
    local approvals = require("codecompanion.amp.approvals")
    return approvals.request({ tool = "Bash", args = { cmd = "echo session" } })
  ]])
  h.eq(0, result)
end

T["request"]["confirm choices"]["returns 2 when user selects Reject"] = function()
  local result = child.lua([[
    vim.fn.confirm = function() return 3 end
    local approvals = require("codecompanion.amp.approvals")
    return approvals.request({ tool = "Bash", args = { cmd = "echo reject" } })
  ]])
  h.eq(2, result)
end

T["request"]["prompt formatting"] = new_set()

T["request"]["prompt formatting"]["Bash tool shows command"] = function()
  local result = child.lua([[
    local captured_prompt
    vim.fn.confirm = function(prompt) captured_prompt = prompt; return 1 end
    local approvals = require("codecompanion.amp.approvals")
    approvals.request({ tool = "Bash", args = { cmd = "ls -la" } })
    return captured_prompt
  ]])
  h.expect_contains("Amp wants to run:", result)
  h.expect_contains("ls -la", result)
end

T["request"]["prompt formatting"]["file tool shows path"] = function()
  local result = child.lua([[
    local captured_prompt
    vim.fn.confirm = function(prompt) captured_prompt = prompt; return 1 end
    local approvals = require("codecompanion.amp.approvals")
    approvals.request({ tool = "edit_file", args = { path = "/tmp/foo.lua" } })
    return captured_prompt
  ]])
  h.expect_contains("Amp wants to edit file:", result)
  h.expect_contains("/tmp/foo.lua", result)
end

T["request"]["prompt formatting"]["generic tool shows name and args"] = function()
  local result = child.lua([[
    local captured_prompt
    vim.fn.confirm = function(prompt) captured_prompt = prompt; return 1 end
    local approvals = require("codecompanion.amp.approvals")
    approvals.request({ tool = "web_search", args = { query = "neovim lua" } })
    return captured_prompt
  ]])
  h.expect_contains("Amp wants to use Web search:", result)
  h.expect_contains("query: neovim lua", result)
end

T["request"]["prompt formatting"]["tool name with underscores becomes title case"] = function()
  local result = child.lua([[
    local captured_prompt
    vim.fn.confirm = function(prompt) captured_prompt = prompt; return 1 end
    local approvals = require("codecompanion.amp.approvals")
    approvals.request({ tool = "edit_file", args = { path = "/tmp/x.lua" } })
    return captured_prompt
  ]])
  h.expect_contains("edit file", result)
end

T["request"]["prompt formatting"]["tool name without underscores is preserved"] = function()
  local result = child.lua([[
    local captured_prompt
    vim.fn.confirm = function(prompt) captured_prompt = prompt; return 1 end
    local approvals = require("codecompanion.amp.approvals")
    approvals.request({ tool = "Bash", args = { cmd = "pwd" } })
    return captured_prompt
  ]])
  h.expect_contains("Amp wants to run:", result)
end

T["session approval"] = new_set()

T["session approval"]["auto-approves same command after Allow for Session"] = function()
  local result = child.lua([[
    local confirm_count = 0
    vim.fn.confirm = function() confirm_count = confirm_count + 1; return 2 end
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.request({ tool = "Bash", args = { cmd = "echo cached" } })
    local second = approvals.request({ tool = "Bash", args = { cmd = "echo cached" } })
    return { result = second, confirm_count = confirm_count }
  ]])
  h.eq(0, result.result)
  h.eq(1, result.confirm_count)
end

T["session approval"]["different command still requires approval"] = function()
  local result = child.lua([[
    local confirm_count = 0
    vim.fn.confirm = function() confirm_count = confirm_count + 1; return 2 end
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.request({ tool = "Bash", args = { cmd = "echo first" } })
    approvals.request({ tool = "Bash", args = { cmd = "echo second" } })
    return confirm_count
  ]])
  h.eq(2, result)
end

T["session approval"]["reset clears session approvals"] = function()
  local result = child.lua([[
    local confirm_count = 0
    vim.fn.confirm = function() confirm_count = confirm_count + 1; return 2 end
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.request({ tool = "Bash", args = { cmd = "echo reset" } })
    approvals.reset()
    approvals.request({ tool = "Bash", args = { cmd = "echo reset" } })
    return confirm_count
  ]])
  h.eq(2, result)
end

return T
