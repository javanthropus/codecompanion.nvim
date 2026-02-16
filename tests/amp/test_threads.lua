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

T["threads"] = new_set()
T["threads"]["format_relative_time_ms"] = new_set()

T["threads"]["format_relative_time_ms"]["returns empty string for nil"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    return threads.format_relative_time_ms(nil)
  ]])
  h.eq("", result)
end

T["threads"]["format_relative_time_ms"]["formats seconds"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    local now_ms = os.time() * 1000
    return threads.format_relative_time_ms(now_ms - 30000)
  ]])
  h.expect_match(result, "^%d+s$")
end

T["threads"]["format_relative_time_ms"]["formats minutes"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    local now_ms = os.time() * 1000
    return threads.format_relative_time_ms(now_ms - 300000)
  ]])
  h.expect_match(result, "^%d+m$")
end

T["threads"]["format_relative_time_ms"]["formats hours"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    local now_ms = os.time() * 1000
    return threads.format_relative_time_ms(now_ms - 7200000)
  ]])
  h.expect_match(result, "^%d+h$")
end

T["threads"]["format_relative_time_ms"]["formats days"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    local now_ms = os.time() * 1000
    return threads.format_relative_time_ms(now_ms - 172800000)
  ]])
  h.expect_match(result, "^%d+d$")
end

T["threads"]["format_relative_time_ms"]["clamps future timestamps to 0s"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    local now_ms = os.time() * 1000
    return threads.format_relative_time_ms(now_ms + 60000)
  ]])
  h.eq("0s", result)
end

T["threads"]["format_relative_time_ms"]["epoch timestamp not affected by timezone"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    local now = os.time()
    local age_120s = threads.format_relative_time_ms((now - 120) * 1000)
    return age_120s
  ]])
  h.eq("2m", result)
end

T["threads"]["flatten_thread_trees"] = new_set()

T["threads"]["flatten_thread_trees"]["computes age at display time from _mtime"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    local now = os.time()

    local thread = {
      id = "T-test-001",
      title = "Test thread",
      age = "",
      last_updated = "",
      visibility = "",
      messages = 5,
      relationships = {},
      _workspace_path = "/tmp",
      _mtime = now - 120,
      _created_ms = (now - 120) * 1000,
    }

    local roots = { { thread = thread, children = {} } }
    local entries = threads.flatten_thread_trees({ roots = roots })
    return {
      display = entries[1].display,
      has_age = entries[1].display:find("%d+m") ~= nil,
    }
  ]])

  h.is_true(result.has_age)
end

T["threads"]["flatten_thread_trees"]["age reflects current time not cache time"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    local now = os.time()

    local thread = {
      id = "T-test-002",
      title = "Cached thread",
      age = "6h",
      last_updated = "",
      visibility = "",
      messages = 3,
      relationships = {},
      _workspace_path = "/tmp",
      _mtime = now - 45,
      _created_ms = (now - 45) * 1000,
    }

    local roots = { { thread = thread, children = {} } }
    local entries = threads.flatten_thread_trees({ roots = roots })

    return {
      display = entries[1].display,
      shows_seconds = entries[1].display:find("%d+s") ~= nil,
      shows_stale_hours = entries[1].display:find("6h") ~= nil,
    }
  ]])

  h.is_true(result.shows_seconds)
  h.is_false(result.shows_stale_hours)
end

T["threads"]["flatten_thread_trees"]["marks current thread with asterisk"] = function()
  local result = child.lua([[
    local threads = require("codecompanion.amp.threads")
    local now = os.time()

    local thread = {
      id = "T-test-003",
      title = "Current thread",
      age = "",
      last_updated = "",
      visibility = "",
      messages = 1,
      relationships = {},
      _workspace_path = "/tmp",
      _mtime = now,
      _created_ms = now * 1000,
    }

    local roots = { { thread = thread, children = {} } }
    local entries = threads.flatten_thread_trees({ roots = roots, current_thread_id = "T-test-003" })
    return entries[1].display:sub(1, 2) == "* "
  ]])

  h.is_true(result)
end

-- =============================================================================
-- amp_threads_dir shared via file_io
-- =============================================================================
T["threads"]["amp_threads_dir"] = new_set()

T["threads"]["amp_threads_dir"]["file_io exposes amp_threads_dir"] = function()
  local result = child.lua([[
    local file_io = require("codecompanion.amp.threads.file_io")
    return type(file_io.amp_threads_dir)
  ]])
  h.eq("function", result)
end

T["threads"]["amp_threads_dir"]["returns path ending with amp/threads"] = function()
  local result = child.lua([[
    local file_io = require("codecompanion.amp.threads.file_io")
    return file_io.amp_threads_dir()
  ]])
  h.expect_match(result, "amp/threads$")
end

T["threads"]["amp_threads_dir"]["respects XDG_DATA_HOME"] = function()
  local result = child.lua([[
    local file_io = require("codecompanion.amp.threads.file_io")
    local orig = vim.env.XDG_DATA_HOME
    vim.env.XDG_DATA_HOME = "/custom/data"
    local dir = file_io.amp_threads_dir()
    vim.env.XDG_DATA_HOME = orig
    return dir
  ]])
  h.eq("/custom/data/amp/threads", result)
end

-- =============================================================================
-- format_relative_time_diff shared between format_relative_time and format_relative_time_ms
-- =============================================================================
T["threads"]["format_relative_time_diff"] = new_set()

T["threads"]["format_relative_time_diff"]["display exposes format_relative_time_diff"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    return type(display.format_relative_time_diff)
  ]])
  h.eq("function", result)
end

T["threads"]["format_relative_time_diff"]["formats seconds"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    return display.format_relative_time_diff(30)
  ]])
  h.eq("30s", result)
end

T["threads"]["format_relative_time_diff"]["formats minutes"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    return display.format_relative_time_diff(120)
  ]])
  h.eq("2m", result)
end

T["threads"]["format_relative_time_diff"]["formats hours"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    return display.format_relative_time_diff(7200)
  ]])
  h.eq("2h", result)
end

T["threads"]["format_relative_time_diff"]["formats days"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    return display.format_relative_time_diff(172800)
  ]])
  h.eq("2d", result)
end

T["threads"]["format_relative_time_diff"]["clamps negative to 0s"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    return display.format_relative_time_diff(-10)
  ]])
  h.eq("0s", result)
end

T["threads"]["format_relative_time_diff"]["format_relative_time uses format_relative_time_diff"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    local now = os.time()
    local iso = os.date("!%Y-%m-%dT%H:%M:%SZ", now - 120)
    local from_iso = display.format_relative_time(iso)
    local from_diff = display.format_relative_time_diff(120) .. " ago"
    return { from_iso = from_iso, from_diff = from_diff }
  ]])
  h.eq(result.from_diff, result.from_iso)
end

T["threads"]["format_relative_time_diff"]["format_relative_time_ms uses format_relative_time_diff"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    local now = os.time()
    local ms = (now - 120) * 1000
    local from_ms = display.format_relative_time_ms(ms)
    local from_diff = display.format_relative_time_diff(120)
    return { from_ms = from_ms, from_diff = from_diff }
  ]])
  h.eq(result.from_diff, result.from_ms)
end

-- =============================================================================
-- resolve_blocked_tool_calls
-- =============================================================================
T["threads"]["resolve_blocked_tool_calls"] = new_set()

T["threads"]["resolve_blocked_tool_calls"]["rewrites blocked tool result to error"] = function()
  local result = child.lua([[
    local file_io = require("codecompanion.amp.threads.file_io")

    local tmpdir = vim.fn.tempname()
    vim.fn.mkdir(tmpdir .. "/amp/threads", "p")
    vim.env.XDG_DATA_HOME = tmpdir

    local thread_json = vim.json.encode({
      id = "T-test-blocked",
      title = "Test thread",
      messages = {
        { role = "assistant", content = { { type = "tool_use", id = "tool_1", name = "Bash", input = { cmd = "ls" } } } },
        { role = "user", content = { { type = "tool_result", tool_use_id = "tool_1", content = "blocked", is_error = false, run = { status = "blocked-on-user" } } } },
      },
    })

    local path = tmpdir .. "/amp/threads/T-test-blocked.json"
    local fd = vim.uv.fs_open(path, "w", 438)
    vim.uv.fs_write(fd, thread_json)
    vim.uv.fs_close(fd)

    local modified = file_io.resolve_blocked_tool_calls({ thread_id = "T-test-blocked" })

    local stat = vim.uv.fs_stat(path)
    local rfd = vim.uv.fs_open(path, "r", 438)
    local data = vim.uv.fs_read(rfd, stat.size, 0)
    vim.uv.fs_close(rfd)

    local ok, obj = pcall(vim.json.decode, data)

    return {
      modified = modified,
      valid_json = ok,
      is_error = obj.messages[2].content[1].is_error,
      status = obj.messages[2].content[1].run.status,
    }
  ]])

  h.eq(true, result.modified)
  h.eq(true, result.valid_json)
  h.eq(true, result.is_error)
  h.eq("error", result.status)
end

T["threads"]["resolve_blocked_tool_calls"]["no amptmp file remains after write"] = function()
  local result = child.lua([[
    local file_io = require("codecompanion.amp.threads.file_io")

    local tmpdir = vim.fn.tempname()
    vim.fn.mkdir(tmpdir .. "/amp/threads", "p")
    vim.env.XDG_DATA_HOME = tmpdir

    local thread_json = vim.json.encode({
      id = "T-test-blocked2",
      title = "Test thread 2",
      messages = {
        { role = "assistant", content = { { type = "tool_use", id = "tool_2", name = "Bash", input = { cmd = "ls" } } } },
        { role = "user", content = { { type = "tool_result", tool_use_id = "tool_2", content = "blocked", is_error = false, run = { status = "blocked-on-user" } } } },
      },
    })

    local path = tmpdir .. "/amp/threads/T-test-blocked2.json"
    local fd = vim.uv.fs_open(path, "w", 438)
    vim.uv.fs_write(fd, thread_json)
    vim.uv.fs_close(fd)

    file_io.resolve_blocked_tool_calls({ thread_id = "T-test-blocked2" })

    local tmp_path = path .. ".amptmp"
    local tmp_stat = vim.uv.fs_stat(tmp_path)
    return tmp_stat == nil
  ]])

  h.is_true(result)
end

return T
