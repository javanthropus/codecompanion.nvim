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

-- ============================================================================
-- build_command
-- ============================================================================
T["build_command"] = new_set()

T["build_command"]["returns base command when no mode set"] = function()
  local result = child.lua([[
    local process = require("codecompanion.amp.process")
    local conn = {
      adapter_modified = {
        command = { "amp", "--execute", "--stream-json" },
        opts = {},
      },
      continue_thread_id = nil,
    }
    return process.build_command(conn)
  ]])
  h.eq({ "amp", "--execute", "--stream-json" }, result)
end

T["build_command"]["appends --mode flag when mode is configured"] = function()
  local result = child.lua([[
    local process = require("codecompanion.amp.process")
    local conn = {
      adapter_modified = {
        command = { "amp", "--execute", "--stream-json" },
        opts = { mode = "rush" },
      },
      continue_thread_id = nil,
    }
    local cmd = process.build_command(conn)
    return { cmd = cmd, mode = conn.mode }
  ]])
  h.eq({ "amp", "--execute", "--stream-json", "--mode", "rush" }, result.cmd)
  h.eq("rush", result.mode)
end

T["build_command"]["appends --mode to continue command"] = function()
  local result = child.lua([[
    local process = require("codecompanion.amp.process")
    local conn = {
      adapter_modified = {
        command = { "amp", "--execute", "--stream-json", "--stream-json-input" },
        opts = { mode = "deep" },
      },
      continue_thread_id = "T-abc123",
    }
    local cmd = process.build_command(conn)
    return cmd
  ]])
  -- Should contain "threads", "continue", thread id, and --mode deep
  local has_mode = false
  local has_continue = false
  for i, v in ipairs(result) do
    if v == "--mode" and result[i + 1] == "deep" then
      has_mode = true
    end
    if v == "continue" then
      has_continue = true
    end
  end
  h.is_true(has_mode)
  h.is_true(has_continue)
end

T["build_command"]["does not append --mode or set connection.mode when not configured"] = function()
  local result = child.lua([[
    local process = require("codecompanion.amp.process")
    local conn = {
      adapter_modified = {
        command = { "amp", "--execute" },
        opts = {},
      },
      continue_thread_id = nil,
      mode = nil,
    }
    local cmd = process.build_command(conn)
    local has_mode_flag = false
    for _, v in ipairs(cmd) do
      if v == "--mode" then has_mode_flag = true end
    end
    return { mode_is_nil = conn.mode == nil, has_flag = has_mode_flag }
  ]])
  h.is_true(result.mode_is_nil)
  h.is_false(result.has_flag)
end

return T
