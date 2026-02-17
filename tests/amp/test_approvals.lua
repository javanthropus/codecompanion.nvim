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

T["begin/poll"] = new_set()

T["begin/poll"]["input validation"] = new_set()

T["begin/poll"]["input validation"]["begin returns -1 for nil payload"] = function()
  local result = child.lua([[
    local approvals = require("codecompanion.amp.approvals")
    return approvals.begin(nil)
  ]])
  h.eq(-1, result)
end

T["begin/poll"]["input validation"]["begin returns -1 for non-table payload"] = function()
  local result = child.lua([[
    local approvals = require("codecompanion.amp.approvals")
    return approvals.begin("not a table")
  ]])
  h.eq(-1, result)
end

T["begin/poll"]["begin returns a numeric request id"] = function()
  local result = child.lua([[
    local approvals = require("codecompanion.amp.approvals")
    local id = approvals.begin({ tool = "Bash", args = { cmd = "echo test" } })
    return type(id) == "number" and id > 0
  ]])
  h.is_true(result)
end

T["begin/poll"]["begin returns incrementing ids"] = function()
  local result = child.lua([[
    local approvals = require("codecompanion.amp.approvals")
    local id1 = approvals.begin({ tool = "Bash", args = { cmd = "echo 1" } })
    local id2 = approvals.begin({ tool = "Bash", args = { cmd = "echo 2" } })
    return id2 > id1
  ]])
  h.is_true(result)
end

T["begin/poll"]["poll returns -1 before the scheduled callback runs"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) end  -- swallow; never run the callback
    local approvals = require("codecompanion.amp.approvals")
    local id = approvals.begin({ tool = "Bash", args = { cmd = "echo pending" } })
    local status = approvals.poll(id)
    vim.schedule = original_schedule
    return status
  ]])
  h.eq(-1, result)
end

T["begin/poll"]["poll returns 1 for unknown request id"] = function()
  local result = child.lua([[
    local approvals = require("codecompanion.amp.approvals")
    return approvals.poll(99999)
  ]])
  h.eq(1, result)
end

T["begin/poll"]["choices"] = new_set()

T["begin/poll"]["choices"]["returns 0 when user selects Allow"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      approvals.resolve({ id = args.id, choice = 1, approval_key = args.approval_key })
    end
    local id = approvals.begin({ tool = "Bash", args = { cmd = "echo allow" } })
    local status = approvals.poll(id)
    vim.schedule = original_schedule
    approvals.show_approval = nil
    return status
  ]])
  h.eq(0, result)
end

T["begin/poll"]["choices"]["returns 0 when user selects Allow for Session"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      approvals.resolve({ id = args.id, choice = 2, approval_key = args.approval_key })
    end
    local id = approvals.begin({ tool = "Bash", args = { cmd = "echo session" } })
    local status = approvals.poll(id)
    vim.schedule = original_schedule
    approvals.show_approval = nil
    return status
  ]])
  h.eq(0, result)
end

T["begin/poll"]["choices"]["returns 2 when user selects Reject"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      approvals.resolve({ id = args.id, choice = 3, approval_key = args.approval_key })
    end
    local id = approvals.begin({ tool = "Bash", args = { cmd = "echo reject" } })
    local status = approvals.poll(id)
    vim.schedule = original_schedule
    approvals.show_approval = nil
    return status
  ]])
  h.eq(2, result)
end

T["begin/poll"]["prompt formatting"] = new_set()

T["begin/poll"]["prompt formatting"]["Bash tool shows command"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local captured_prompt
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      captured_prompt = args.prompt
      approvals.resolve({ id = args.id, choice = 1, approval_key = args.approval_key })
    end
    approvals.begin({ tool = "Bash", args = { cmd = "ls -la" } })
    vim.schedule = original_schedule
    approvals.show_approval = nil
    return captured_prompt
  ]])
  h.expect_contains("Amp wants to run:", result)
  h.expect_contains("ls -la", result)
end

T["begin/poll"]["prompt formatting"]["file tool shows path"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local captured_prompt
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      captured_prompt = args.prompt
      approvals.resolve({ id = args.id, choice = 1, approval_key = args.approval_key })
    end
    approvals.begin({ tool = "edit_file", args = { path = "/tmp/foo.lua" } })
    vim.schedule = original_schedule
    approvals.show_approval = nil
    return captured_prompt
  ]])
  h.expect_contains("Amp wants to edit file:", result)
  h.expect_contains("/tmp/foo.lua", result)
end

T["begin/poll"]["prompt formatting"]["generic tool shows name and args"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local captured_prompt
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      captured_prompt = args.prompt
      approvals.resolve({ id = args.id, choice = 1, approval_key = args.approval_key })
    end
    approvals.begin({ tool = "web_search", args = { query = "neovim lua" } })
    vim.schedule = original_schedule
    approvals.show_approval = nil
    return captured_prompt
  ]])
  h.expect_contains("Amp wants to use Web search:", result)
  h.expect_contains("query: neovim lua", result)
end

T["begin/poll"]["prompt formatting"]["tool name with underscores becomes title case"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local captured_prompt
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      captured_prompt = args.prompt
      approvals.resolve({ id = args.id, choice = 1, approval_key = args.approval_key })
    end
    approvals.begin({ tool = "edit_file", args = { path = "/tmp/x.lua" } })
    vim.schedule = original_schedule
    approvals.show_approval = nil
    return captured_prompt
  ]])
  h.expect_contains("edit file", result)
end

T["begin/poll"]["prompt formatting"]["tool name without underscores is preserved"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local captured_prompt
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      captured_prompt = args.prompt
      approvals.resolve({ id = args.id, choice = 1, approval_key = args.approval_key })
    end
    approvals.begin({ tool = "Bash", args = { cmd = "pwd" } })
    vim.schedule = original_schedule
    approvals.show_approval = nil
    return captured_prompt
  ]])
  h.expect_contains("Amp wants to run:", result)
end

T["begin/poll"]["scheduling"] = new_set()

T["begin/poll"]["scheduling"]["begin schedules the approval UI on the main loop"] = function()
  local result = child.lua([[
    local scheduled_fn
    local original_schedule = vim.schedule
    vim.schedule = function(fn) scheduled_fn = fn end
    local approvals = require("codecompanion.amp.approvals")
    approvals.show_approval = function(args)
      approvals.resolve({ id = args.id, choice = 1, approval_key = args.approval_key })
    end
    local id = approvals.begin({ tool = "Bash", args = { cmd = "echo deferred" } })
    local pending_before = approvals.poll(id)

    -- Now run the scheduled function
    scheduled_fn()
    local resolved_after = approvals.poll(id)

    vim.schedule = original_schedule
    approvals.show_approval = nil
    return { pending_before = pending_before, resolved_after = resolved_after }
  ]])
  h.eq(-1, result.pending_before)
  h.eq(0, result.resolved_after)
end

T["session approval"] = new_set()

T["session approval"]["auto-approves same command after Allow for Session"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local show_count = 0
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      show_count = show_count + 1
      approvals.resolve({ id = args.id, choice = 2, approval_key = args.approval_key })
    end

    local id1 = approvals.begin({ tool = "Bash", args = { cmd = "echo cached" } })
    approvals.poll(id1)

    local id2 = approvals.begin({ tool = "Bash", args = { cmd = "echo cached" } })
    local status = approvals.poll(id2)

    vim.schedule = original_schedule
    approvals.show_approval = nil
    return { status = status, show_count = show_count }
  ]])
  h.eq(0, result.status)
  h.eq(1, result.show_count)
end

T["session approval"]["different command still requires approval"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local show_count = 0
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      show_count = show_count + 1
      approvals.resolve({ id = args.id, choice = 2, approval_key = args.approval_key })
    end

    approvals.begin({ tool = "Bash", args = { cmd = "echo first" } })
    approvals.begin({ tool = "Bash", args = { cmd = "echo second" } })

    vim.schedule = original_schedule
    approvals.show_approval = nil
    return show_count
  ]])
  h.eq(2, result)
end

T["session approval"]["reset clears session approvals"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local show_count = 0
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      show_count = show_count + 1
      approvals.resolve({ id = args.id, choice = 2, approval_key = args.approval_key })
    end

    approvals.begin({ tool = "Bash", args = { cmd = "echo reset" } })
    approvals.reset()
    approvals.begin({ tool = "Bash", args = { cmd = "echo reset" } })

    vim.schedule = original_schedule
    approvals.show_approval = nil
    return show_count
  ]])
  h.eq(2, result)
end

T["resolve"] = new_set()

T["resolve"]["resolves a pending request"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) end
    local approvals = require("codecompanion.amp.approvals")
    local id = approvals.begin({ tool = "Bash", args = { cmd = "echo test" } })
    approvals.resolve({ id = id, choice = 1 })
    local status = approvals.poll(id)
    vim.schedule = original_schedule
    return status
  ]])
  h.eq(0, result)
end

T["resolve"]["does not re-resolve an already resolved request"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) end
    local approvals = require("codecompanion.amp.approvals")
    local id = approvals.begin({ tool = "Bash", args = { cmd = "echo test" } })
    approvals.resolve({ id = id, choice = 1 })
    approvals.resolve({ id = id, choice = 3 })
    local status = approvals.poll(id)
    vim.schedule = original_schedule
    return status
  ]])
  h.eq(0, result)
end

T["cleanup"] = new_set()

T["cleanup"]["cleans up stale pending requests"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) end
    local approvals = require("codecompanion.amp.approvals")

    -- Create some pending requests that will never be resolved
    local id1 = approvals.begin({ tool = "Bash", args = { cmd = "echo stale1" } })
    local id2 = approvals.begin({ tool = "Bash", args = { cmd = "echo stale2" } })

    local count = approvals.cleanup_stale()

    -- Polling cleaned-up requests should return 1 (unknown)
    local s1 = approvals.poll(id1)
    local s2 = approvals.poll(id2)

    vim.schedule = original_schedule
    return { count = count, s1 = s1, s2 = s2 }
  ]])
  h.eq(2, result.count)
  h.eq(1, result.s1)
  h.eq(1, result.s2)
end

T["cleanup"]["does not clean up resolved requests that have not been polled"] = function()
  local result = child.lua([[
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local approvals = require("codecompanion.amp.approvals")
    approvals.reset()
    approvals.show_approval = function(args)
      approvals.resolve({ id = args.id, choice = 1, approval_key = args.approval_key })
    end

    local id = approvals.begin({ tool = "Bash", args = { cmd = "echo done" } })
    local count = approvals.cleanup_stale()
    local status = approvals.poll(id)

    vim.schedule = original_schedule
    approvals.show_approval = nil
    return { count = count, status = status }
  ]])
  h.eq(0, result.count)
  h.eq(0, result.status)
end

return T
