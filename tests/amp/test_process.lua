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

-- ============================================================================
-- connect_with_retry
-- ============================================================================
T["connect_with_retry"] = new_set()

T["connect_with_retry"]["returns true when connection succeeds on first attempt"] = function()
  local result = child.lua([[
    local process = require("codecompanion.amp.process")
    local call_count = 0
    local conn = {
      connect_and_initialize = function(self)
        call_count = call_count + 1
        return self
      end,
    }
    local success = process.connect_with_retry({ connection = conn })
    return { success = success, call_count = call_count }
  ]])
  h.eq(true, result.success)
  h.eq(1, result.call_count)
end

T["connect_with_retry"]["returns true when first attempt fails but second succeeds"] = function()
  local result = child.lua([[
    local process = require("codecompanion.amp.process")
    local call_count = 0
    local fail_count = 1
    local conn = {
      connect_and_initialize = function(self)
        call_count = call_count + 1
        if call_count <= fail_count then
          return nil
        end
        return self
      end,
    }
    local success = process.connect_with_retry({ connection = conn, delay_ms = 10 })
    return { success = success, call_count = call_count }
  ]])
  h.eq(true, result.success)
  h.eq(2, result.call_count)
end

T["connect_with_retry"]["returns false after all attempts exhausted"] = function()
  local result = child.lua([[
    local process = require("codecompanion.amp.process")
    local call_count = 0
    local conn = {
      connect_and_initialize = function(self)
        call_count = call_count + 1
        return nil
      end,
    }
    local success = process.connect_with_retry({ connection = conn, delay_ms = 10 })
    return { success = success, call_count = call_count }
  ]])
  h.eq(false, result.success)
  h.eq(2, result.call_count)
end

-- ============================================================================
-- start_amp_process
-- ============================================================================
T["start_amp_process"] = new_set()

T["start_amp_process"]["returns false and notifies user on ENOENT"] = function()
  local result = child.lua([[
    local notifications = {}
    package.loaded["codecompanion.utils"] = setmetatable({
      notify = function(msg, level)
        table.insert(notifications, { msg = msg, level = level })
      end,
      fire = function() end,
    }, { __index = require("codecompanion.utils") })

    local process = require("codecompanion.amp.process")

    local conn = {
      adapter = {
        commands = { default = { "nonexistent_binary_xyz" } },
        env = {},
      },
      adapter_modified = {
        command = { "nonexistent_binary_xyz" },
        opts = {},
      },
      continue_thread_id = nil,
      methods = {
        job = function()
          error("ENOENT: no such file or directory: nonexistent_binary_xyz")
        end,
        schedule = function(fn) fn() end,
        schedule_wrap = function(fn) return fn end,
        decode = vim.json.decode,
        encode = vim.json.encode,
      },
      _state = { handle = nil, stdout_buffer = "", tools = {}, generation = 0, finalized_generation = -1 },
      _handlers = {},
      _active_prompt = nil,
      _initialized = false,
    }

    local success = process.start_amp_process(conn, {})
    return { success = success, notifications = notifications }
  ]])
  h.eq(false, result.success)
  h.eq(1, #result.notifications)
  h.eq(vim.log.levels.ERROR, result.notifications[1].level)
  h.is_true(result.notifications[1].msg:find("not found") ~= nil)
end

T["start_amp_process"]["returns false and notifies user on generic spawn error"] = function()
  local result = child.lua([[
    local notifications = {}
    package.loaded["codecompanion.utils"] = setmetatable({
      notify = function(msg, level)
        table.insert(notifications, { msg = msg, level = level })
      end,
      fire = function() end,
    }, { __index = require("codecompanion.utils") })

    local process = require("codecompanion.amp.process")

    local conn = {
      adapter = {
        commands = { default = { "amp" } },
        env = {},
      },
      adapter_modified = {
        command = { "amp" },
        opts = {},
      },
      continue_thread_id = nil,
      methods = {
        job = function()
          error("EPERM: operation not permitted")
        end,
        schedule = function(fn) fn() end,
        schedule_wrap = function(fn) return fn end,
        decode = vim.json.decode,
        encode = vim.json.encode,
      },
      _state = { handle = nil, stdout_buffer = "", tools = {}, generation = 0, finalized_generation = -1 },
      _handlers = {},
      _active_prompt = nil,
      _initialized = false,
    }

    local success = process.start_amp_process(conn, {})
    return { success = success, notifications = notifications }
  ]])
  h.eq(false, result.success)
  h.eq(1, #result.notifications)
  h.eq(vim.log.levels.ERROR, result.notifications[1].level)
  h.is_true(result.notifications[1].msg:find("Failed to start Amp") ~= nil)
end

-- ============================================================================
-- trigger_handoff
-- ============================================================================
T["trigger_handoff"] = new_set()

T["trigger_handoff"]["notifies user on handoff CLI failure"] = function()
  local result = child.lua([[
    -- Mock threads before process is required so the local upvalue captures our mock
    package.loaded["codecompanion.amp.threads"] = {
      handoff = function(args)
        if args.callback then
          args.callback(nil, "network error")
        end
      end,
    }

    -- Clear cached process module so it picks up the mocked threads
    package.loaded["codecompanion.amp.process"] = nil
    local process = require("codecompanion.amp.process")

    -- Capture notifications
    local notifications = {}
    local utils = require("codecompanion.utils")
    local original_notify = utils.notify
    utils.notify = function(msg, level)
      table.insert(notifications, { msg = msg, level = level })
    end

    local error_calls = {}
    local conn = {
      session_id = "T-test-123",
      _active_prompt = {
        handlers = {
          on_message_chunk = function() end,
          on_error = function(err)
            table.insert(error_calls, err)
          end,
        },
        options = {},
      },
      _last_user_message = "test message",
      _state = { generation = 1, finalized_generation = -1 },
      _handlers = {},
      _fire_request_finished = function() end,
      is_connected = function() return true end,
    }

    process.trigger_handoff(conn)

    utils.notify = original_notify

    return {
      has_notification = #notifications > 0,
      notification_msg = notifications[1] and notifications[1].msg or "",
      error_called = #error_calls > 0,
    }
  ]])
  h.is_true(result.has_notification)
  h.is_true(result.error_called)
  -- The notification should tell the user they can continue
  h.expect_contains("continue", result.notification_msg)
end

return T
