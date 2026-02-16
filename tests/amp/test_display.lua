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

T["display"] = new_set()

-- format_relative_time -----------------------------------------------------------

T["display"]["format_relative_time"] = new_set()

T["display"]["format_relative_time"]["returns empty string for nil"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    return display.format_relative_time(nil)
  ]])
  h.eq("", result)
end

T["display"]["format_relative_time"]["returns original string for unparseable input"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    return display.format_relative_time("not-a-date")
  ]])
  h.eq("not-a-date", result)
end

T["display"]["format_relative_time"]["formats seconds ago"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    local now = os.time()
    local iso = os.date("!%Y-%m-%dT%H:%M:%SZ", now - 30)
    return display.format_relative_time(iso)
  ]])
  h.expect_match(result, "^%d+s ago$")
end

T["display"]["format_relative_time"]["formats minutes ago"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    local now = os.time()
    local iso = os.date("!%Y-%m-%dT%H:%M:%SZ", now - 120)
    return display.format_relative_time(iso)
  ]])
  h.expect_match(result, "^%d+m ago$")
end

T["display"]["format_relative_time"]["formats hours ago"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    local now = os.time()
    local iso = os.date("!%Y-%m-%dT%H:%M:%SZ", now - 7200)
    return display.format_relative_time(iso)
  ]])
  h.expect_match(result, "^%d+h ago$")
end

T["display"]["format_relative_time"]["formats days ago"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")
    local now = os.time()
    local iso = os.date("!%Y-%m-%dT%H:%M:%SZ", now - 172800)
    return display.format_relative_time(iso)
  ]])
  h.expect_match(result, "^%d+d ago$")
end

-- group_threads_by_handoff -------------------------------------------------------

T["display"]["group_threads_by_handoff"] = new_set()

T["display"]["group_threads_by_handoff"]["single thread with no relationships is a root"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")

    local function make_thread(id, created_ms, relationships)
      return {
        id = id,
        title = "Thread " .. id,
        last_updated = "",
        age = "",
        visibility = "",
        messages = 1,
        relationships = relationships or {},
        _workspace_path = "/tmp",
        _mtime = math.floor(created_ms / 1000),
        _created_ms = created_ms,
      }
    end

    local threads = { make_thread("t1", 1000) }
    local roots = display.group_threads_by_handoff(threads)
    return { count = #roots, id = roots[1].thread.id, children = #roots[1].children }
  ]])
  h.eq(1, result.count)
  h.eq("t1", result.id)
  h.eq(0, result.children)
end

T["display"]["group_threads_by_handoff"]["two independent threads become two roots"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")

    local function make_thread(id, created_ms, relationships)
      return {
        id = id,
        title = "Thread " .. id,
        last_updated = "",
        age = "",
        visibility = "",
        messages = 1,
        relationships = relationships or {},
        _workspace_path = "/tmp",
        _mtime = math.floor(created_ms / 1000),
        _created_ms = created_ms,
      }
    end

    local threads = { make_thread("t1", 1000), make_thread("t2", 2000) }
    local roots = display.group_threads_by_handoff(threads)
    return { count = #roots }
  ]])
  h.eq(2, result.count)
end

T["display"]["group_threads_by_handoff"]["parent-child handoff nests child under parent"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")

    local function make_thread(id, created_ms, relationships)
      return {
        id = id,
        title = "Thread " .. id,
        last_updated = "",
        age = "",
        visibility = "",
        messages = 1,
        relationships = relationships or {},
        _workspace_path = "/tmp",
        _mtime = math.floor(created_ms / 1000),
        _created_ms = created_ms,
      }
    end

    local parent = make_thread("p1", 1000)
    local child_thread = make_thread("c1", 2000, {
      { type = "handoff", role = "child", threadID = "p1" },
    })

    local roots = display.group_threads_by_handoff({ parent, child_thread })
    return {
      root_count = #roots,
      root_id = roots[1].thread.id,
      child_count = #roots[1].children,
      child_id = roots[1].children[1].thread.id,
    }
  ]])
  h.eq(1, result.root_count)
  h.eq("p1", result.root_id)
  h.eq(1, result.child_count)
  h.eq("c1", result.child_id)
end

T["display"]["group_threads_by_handoff"]["chain of three threads"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")

    local function make_thread(id, created_ms, relationships)
      return {
        id = id,
        title = "Thread " .. id,
        last_updated = "",
        age = "",
        visibility = "",
        messages = 1,
        relationships = relationships or {},
        _workspace_path = "/tmp",
        _mtime = math.floor(created_ms / 1000),
        _created_ms = created_ms,
      }
    end

    local gp = make_thread("gp", 1000)
    local p = make_thread("p", 2000, {
      { type = "handoff", role = "child", threadID = "gp" },
    })
    local c = make_thread("c", 3000, {
      { type = "handoff", role = "child", threadID = "p" },
    })

    local roots = display.group_threads_by_handoff({ gp, p, c })
    return {
      root_count = #roots,
      root_id = roots[1].thread.id,
      mid_id = roots[1].children[1].thread.id,
      leaf_id = roots[1].children[1].children[1].thread.id,
    }
  ]])
  h.eq(1, result.root_count)
  h.eq("gp", result.root_id)
  h.eq("p", result.mid_id)
  h.eq("c", result.leaf_id)
end

T["display"]["group_threads_by_handoff"]["multiple children under one parent"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")

    local function make_thread(id, created_ms, relationships)
      return {
        id = id,
        title = "Thread " .. id,
        last_updated = "",
        age = "",
        visibility = "",
        messages = 1,
        relationships = relationships or {},
        _workspace_path = "/tmp",
        _mtime = math.floor(created_ms / 1000),
        _created_ms = created_ms,
      }
    end

    local parent = make_thread("p", 1000)
    local c1 = make_thread("c1", 2000, {
      { type = "handoff", role = "child", threadID = "p" },
    })
    local c2 = make_thread("c2", 3000, {
      { type = "handoff", role = "child", threadID = "p" },
    })

    local roots = display.group_threads_by_handoff({ parent, c1, c2 })
    return {
      root_count = #roots,
      child_count = #roots[1].children,
    }
  ]])
  h.eq(1, result.root_count)
  h.eq(2, result.child_count)
end

T["display"]["group_threads_by_handoff"]["sorts roots and children by _created_ms descending"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")

    local function make_thread(id, created_ms, relationships)
      return {
        id = id,
        title = "Thread " .. id,
        last_updated = "",
        age = "",
        visibility = "",
        messages = 1,
        relationships = relationships or {},
        _workspace_path = "/tmp",
        _mtime = math.floor(created_ms / 1000),
        _created_ms = created_ms,
      }
    end

    local r1 = make_thread("old_root", 1000)
    local r2 = make_thread("new_root", 5000)
    local parent = make_thread("parent", 2000)
    local c_old = make_thread("c_old", 3000, {
      { type = "handoff", role = "child", threadID = "parent" },
    })
    local c_new = make_thread("c_new", 4000, {
      { type = "handoff", role = "child", threadID = "parent" },
    })

    local roots = display.group_threads_by_handoff({ r1, r2, parent, c_old, c_new })
    return {
      first_root = roots[1].thread.id,
      second_root = roots[2].thread.id,
      third_root = roots[3].thread.id,
      first_child = roots[2].children[1].thread.id,
      second_child = roots[2].children[2].thread.id,
    }
  ]])
  h.eq("new_root", result.first_root)
  h.eq("parent", result.second_root)
  h.eq("old_root", result.third_root)
  h.eq("c_new", result.first_child)
  h.eq("c_old", result.second_child)
end

T["display"]["group_threads_by_handoff"]["relationship to non-existent thread treated as root"] = function()
  local result = child.lua([[
    local display = require("codecompanion.amp.threads.display")

    local function make_thread(id, created_ms, relationships)
      return {
        id = id,
        title = "Thread " .. id,
        last_updated = "",
        age = "",
        visibility = "",
        messages = 1,
        relationships = relationships or {},
        _workspace_path = "/tmp",
        _mtime = math.floor(created_ms / 1000),
        _created_ms = created_ms,
      }
    end

    local orphan = make_thread("orphan", 1000, {
      { type = "handoff", role = "child", threadID = "missing_parent" },
    })

    local roots = display.group_threads_by_handoff({ orphan })
    return { root_count = #roots, root_id = roots[1].thread.id }
  ]])
  h.eq(1, result.root_count)
  h.eq("orphan", result.root_id)
end

-- =============================================================================
-- renderer subagent line art utilities
-- =============================================================================
T["display"]["subagent_line_art"] = new_set()

T["display"]["subagent_line_art"]["renderer exposes prefix_subagent"] = function()
  local result = child.lua([[
    local renderer = require("codecompanion.interactions.chat.amp.renderer")
    return type(renderer.prefix_subagent)
  ]])
  h.eq("function", result)
end

T["display"]["subagent_line_art"]["prefix_subagent uses continuation line art"] = function()
  local result = child.lua([[
    local renderer = require("codecompanion.interactions.chat.amp.renderer")
    return renderer.prefix_subagent("line1\nline2\nline3")
  ]])
  h.eq("│  line1\n│  line2\n│  line3", result)
end

T["display"]["subagent_line_art"]["prefix_subagent preserves empty lines"] = function()
  local result = child.lua([[
    local renderer = require("codecompanion.interactions.chat.amp.renderer")
    return renderer.prefix_subagent("line1\n\nline3")
  ]])
  h.eq("│  line1\n│  \n│  line3", result)
end

T["display"]["subagent_line_art"]["prefix_subagent handles single line"] = function()
  local result = child.lua([[
    local renderer = require("codecompanion.interactions.chat.amp.renderer")
    return renderer.prefix_subagent("single")
  ]])
  h.eq("│  single", result)
end

T["display"]["subagent_line_art"]["renderer exposes prefix_subagent_branch"] = function()
  local result = child.lua([[
    local renderer = require("codecompanion.interactions.chat.amp.renderer")
    return type(renderer.prefix_subagent_branch)
  ]])
  h.eq("function", result)
end

T["display"]["subagent_line_art"]["prefix_subagent_branch uses branch line art"] = function()
  local result = child.lua([[
    local renderer = require("codecompanion.interactions.chat.amp.renderer")
    return renderer.prefix_subagent_branch("Tool: Read")
  ]])
  h.eq("├─ Tool: Read", result)
end

-- =============================================================================
-- extensions.is_amp_enabled shared predicate
-- =============================================================================
T["display"]["is_amp_enabled"] = new_set()

T["display"]["is_amp_enabled"]["extensions exposes is_amp_enabled"] = function()
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    return type(extensions.is_amp_enabled)
  ]])
  h.eq("function", result)
end

T["display"]["is_amp_enabled"]["returns true for amp adapter"] = function()
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    return extensions.is_amp_enabled({ adapter = { type = "amp" } })
  ]])
  h.is_true(result)
end

T["display"]["is_amp_enabled"]["returns false for non-amp adapter"] = function()
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    return extensions.is_amp_enabled({ adapter = { type = "openai" } })
  ]])
  h.is_false(result)
end

T["display"]["is_amp_enabled"]["returns false when adapter is nil"] = function()
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    return extensions.is_amp_enabled({})
  ]])
  h.is_false(result)
end

return T
