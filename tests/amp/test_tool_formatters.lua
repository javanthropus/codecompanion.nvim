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

-- =============================================================================
-- helpers: friendly_name
-- =============================================================================
T["helpers"] = new_set()
T["helpers"]["friendly_name"] = new_set()

T["helpers"]["friendly_name"]["title-cases words split on underscores and wraps in bold"] = function()
  local result = child.lua([[
    local helpers = require("codecompanion.amp.tool_formatters.helpers")
    return helpers.friendly_name("web_search")
  ]])
  h.eq("**Web Search**", result)
end

T["helpers"]["friendly_name"]["wraps single-word names in bold"] = function()
  local result = child.lua([[
    local helpers = require("codecompanion.amp.tool_formatters.helpers")
    return helpers.friendly_name("Read")
  ]])
  h.eq("**Read**", result)
end

T["helpers"]["friendly_name"]["handles multi-underscore names"] = function()
  local result = child.lua([[
    local helpers = require("codecompanion.amp.tool_formatters.helpers")
    return helpers.friendly_name("read_web_page")
  ]])
  h.eq("**Read Web Page**", result)
end

T["helpers"]["friendly_name"]["uses $ for Bash with no bold"] = function()
  local result = child.lua([[
    local helpers = require("codecompanion.amp.tool_formatters.helpers")
    return helpers.friendly_name("Bash")
  ]])
  h.eq("$", result)
end

-- =============================================================================
-- default formatter: format_description
-- =============================================================================
T["default"] = new_set()
T["default"]["format_description"] = new_set()

T["default"]["format_description"]["returns friendly name for unknown tool with no input"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    return fmt.format_description({ name = "web_search" })
  ]])
  h.eq("**Web Search**", result)
end

T["default"]["format_description"]["extracts summary from input for unknown tools"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    return fmt.format_description({
      name = "web_search",
      input = { objective = "Find documentation for vim.json.encode" },
    })
  ]])
  h.eq("**Web Search** Find documentation for vim.json.encode", result)
end

T["default"]["format_description"]["prefers earlier candidate fields over later ones"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    return fmt.format_description({
      name = "web_search",
      input = { objective = "Find docs", url = "https://example.com" },
    })
  ]])
  h.eq("**Web Search** Find docs", result)
end

T["default"]["format_description"]["uses url when no higher-priority field exists"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    return fmt.format_description({
      name = "read_web_page",
      input = { url = "https://example.com/docs" },
    })
  ]])
  h.eq("**Read Web Page** https://example.com/docs", result)
end

T["default"]["format_description"]["truncates long input summaries to 100 chars"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    local long_text = string.rep("a", 150)
    return fmt.format_description({
      name = "web_search",
      input = { objective = long_text },
    })
  ]])
  h.eq("**Web Search** " .. string.rep("a", 100) .. "...", result)
end

T["default"]["format_description"]["uses first line of multiline input summary"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    return fmt.format_description({
      name = "web_search",
      input = { objective = "First line\nSecond line\nThird line" },
    })
  ]])
  h.eq("**Web Search** First line", result)
end

T["default"]["format_description"]["falls back to friendly name when input has no recognized fields"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    return fmt.format_description({
      name = "some_tool",
      input = { foo = "bar", baz = 42 },
    })
  ]])
  h.eq("**Some Tool**", result)
end

-- =============================================================================
-- default formatter: format_message
-- =============================================================================
T["default"]["format_message"] = new_set()

T["default"]["format_message"]["returns description with no content"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    local content, is_multiline = fmt.format_message({ name = "web_search" })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Web Search**", result.content)
  h.eq(false, result.is_multiline)
end

T["default"]["format_message"]["ignores table content for unknown tools"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    local content, is_multiline = fmt.format_message({
      name = "web_search",
      input = { objective = "Find Neovim docs" },
      content = { results = { { title = "Example", url = "https://example.com" } } },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Web Search** Find Neovim docs", result.content)
  h.eq(false, result.is_multiline)
end

T["default"]["format_message"]["ignores string content for unknown tools"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    local content, is_multiline = fmt.format_message({
      name = "some_tool",
      input = { url = "https://example.com" },
      content = "line one\nline two\nline three",
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Some Tool** https://example.com", result.content)
  h.eq(false, result.is_multiline)
end

T["default"]["format_message"]["shows input summary when content is present but ignored"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    local content, is_multiline = fmt.format_message({
      name = "web_search",
      input = { query = "neovim lua api" },
      content = { some = "data" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Web Search** neovim lua api", result.content)
  h.eq(false, result.is_multiline)
end

T["default"]["format_message"]["falls back to friendly name when no input summary available"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.default")
    local content, is_multiline = fmt.format_message({
      name = "some_tool",
      input = { foo = "bar" },
      content = { some = "data" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Some Tool**", result.content)
  h.eq(false, result.is_multiline)
end

-- =============================================================================
-- read formatter
-- =============================================================================
T["read"] = new_set()
T["read"]["format_description"] = new_set()

T["read"]["format_description"]["shows path in backticks"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.read")
    return fmt.format_description({ name = "Read", input = { path = "/home/user/project/src/main.lua" } })
  ]])
  h.eq("**Read** `.../project/src/main.lua`", result)
end

T["read"]["format_description"]["falls back to name only with no path"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.read")
    return fmt.format_description({ name = "Read", input = {} })
  ]])
  h.eq("**Read**", result)
end

T["read"]["format_message"] = new_set()

T["read"]["format_message"]["shows path in backticks"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.read")
    local content, is_multiline = fmt.format_message({
      name = "Read",
      input = { path = "/home/user/project/src/main.lua" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Read** `.../project/src/main.lua`", result.content)
  h.eq(false, result.is_multiline)
end

-- =============================================================================
-- task formatter
-- =============================================================================
T["task"] = new_set()
T["task"]["format_description"] = new_set()

T["task"]["format_description"]["shows description"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.task")
    return fmt.format_description({ name = "Task", input = { description = "Run the linter" } })
  ]])
  h.eq("**Task** Run the linter", result)
end

T["task"]["format_description"]["falls back to prompt when no description"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.task")
    return fmt.format_description({ name = "Task", input = { prompt = "Check all test files" } })
  ]])
  h.eq("**Task** Check all test files", result)
end

T["task"]["format_description"]["falls back to name only with no input"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.task")
    return fmt.format_description({ name = "Task", input = {} })
  ]])
  h.eq("**Task**", result)
end

T["task"]["format_message"] = new_set()

T["task"]["format_message"]["shows description"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.task")
    local content, is_multiline = fmt.format_message({
      name = "Task",
      input = { description = "Run tests" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Task** Run tests", result.content)
  h.eq(false, result.is_multiline)
end

-- =============================================================================
-- bash formatter
-- =============================================================================
T["bash"] = new_set()
T["bash"]["format_description"] = new_set()

T["bash"]["format_description"]["uses $ for name"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.bash")
    return fmt.format_description({ name = "Bash" })
  ]])
  h.eq("$", result)
end

T["bash"]["format_description"]["includes command after $"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.bash")
    return fmt.format_description({ name = "Bash", input = { cmd = 'echo "hello world" | wc -c' } })
  ]])
  h.eq('$ echo "hello world" | wc -c', result)
end

T["bash"]["format_message"] = new_set()

T["bash"]["format_message"]["returns only output when completed with output"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.bash")
    local content, is_multiline = fmt.format_message({
      name = "Bash",
      input = { cmd = "ls -la" },
      content = { output = "total 0\nfile1.txt\n", exitCode = 0 },
      status = "completed",
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.is_true(result.is_multiline)
  h.expect_match(result.content, "total 0")
  -- Command should NOT be in the fenced output
  h.is_true(result.content:find("ls %-la") == nil)
end

T["bash"]["format_message"]["returns description when completed with no output"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.bash")
    local content, is_multiline = fmt.format_message({
      name = "Bash",
      input = { cmd = "touch /tmp/test" },
      content = { output = "", exitCode = 0 },
      status = "completed",
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("$ touch /tmp/test", result.content)
  h.eq(false, result.is_multiline)
end

T["bash"]["format_message"]["returns description when in progress"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.bash")
    local content, is_multiline = fmt.format_message({
      name = "Bash",
      input = { cmd = "make build" },
      status = "in_progress",
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("$ make build", result.content)
  h.eq(false, result.is_multiline)
end

-- =============================================================================
-- edit formatter
-- =============================================================================
T["edit"] = new_set()
T["edit"]["format_description"] = new_set()

T["edit"]["format_description"]["uses bold name with path"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.edit")
    return fmt.format_description({ name = "edit_file", input = { path = "/home/user/src/main.lua" } })
  ]])
  h.eq("**Edit File** `.../user/src/main.lua`", result)
end

-- =============================================================================
-- create_file formatter
-- =============================================================================
T["create_file"] = new_set()
T["create_file"]["format_description"] = new_set()

T["create_file"]["format_description"]["uses bold name with path"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.create_file")
    return fmt.format_description({ name = "create_file", input = { path = "/home/user/src/main.lua" } })
  ]])
  h.eq("**Create File** `.../user/src/main.lua`", result)
end

T["create_file"]["format_message"] = new_set()

T["create_file"]["format_message"]["shows content in fenced block with language"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.create_file")
    local content, is_multiline = fmt.format_message({
      name = "create_file",
      status = "in_progress",
      input = { path = "/home/user/src/main.lua", content = "local M = {}\nreturn M\n" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("````lua\nlocal M = {}\nreturn M\n````\n", result.content)
  h.eq(true, result.is_multiline)
end

T["create_file"]["format_message"]["shows content without language when no extension"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.create_file")
    local content, is_multiline = fmt.format_message({
      name = "create_file",
      status = "in_progress",
      input = { path = "/home/user/Makefile", content = "all:\n\techo hello\n" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("````\nall:\n\techo hello\n````\n", result.content)
  h.eq(true, result.is_multiline)
end

T["create_file"]["format_message"]["falls back to path display when no content"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.create_file")
    local content, is_multiline = fmt.format_message({
      name = "create_file",
      status = "in_progress",
      input = { path = "/home/user/src/main.lua" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Create File** `.../user/src/main.lua`", result.content)
  h.eq(false, result.is_multiline)
end

-- =============================================================================
-- grep formatter
-- =============================================================================
T["grep"] = new_set()
T["grep"]["format_description"] = new_set()

T["grep"]["format_description"]["uses bold name with pattern"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.grep")
    return fmt.format_description({ name = "Grep", input = { pattern = "TODO" } })
  ]])
  h.eq("**Grep** `TODO`", result)
end

T["grep"]["format_description"]["includes path when provided"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.grep")
    return fmt.format_description({ name = "Grep", input = { pattern = "TODO", path = "/home/user/project/src" } })
  ]])
  h.eq("**Grep** `TODO` in `.../user/project/src`", result)
end

T["grep"]["format_description"]["falls back to name only with no pattern"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.grep")
    return fmt.format_description({ name = "Grep", input = {} })
  ]])
  h.eq("**Grep**", result)
end

T["grep"]["format_message"] = new_set()

T["grep"]["format_message"]["returns description with path when in progress"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.grep")
    local content, is_multiline = fmt.format_message({
      name = "Grep",
      status = "in_progress",
      input = { pattern = "require", path = "/home/user/project/lua" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Grep** `require` in `.../user/project/lua`", result.content)
  h.eq(false, result.is_multiline)
end

-- =============================================================================
-- glob formatter
-- =============================================================================
T["glob"] = new_set()
T["glob"]["format_description"] = new_set()

T["glob"]["format_description"]["shows file pattern"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.glob")
    return fmt.format_description({ name = "glob", input = { filePattern = "**/*.lua" } })
  ]])
  h.eq("**Glob** `**/*.lua`", result)
end

T["glob"]["format_description"]["falls back to name only with no pattern"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.glob")
    return fmt.format_description({ name = "glob", input = {} })
  ]])
  h.eq("**Glob**", result)
end

T["glob"]["format_message"] = new_set()

T["glob"]["format_message"]["returns description when in progress"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.glob")
    local content, is_multiline = fmt.format_message({
      name = "glob",
      status = "in_progress",
      input = { filePattern = "src/**/*.ts" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**Glob** `src/**/*.ts`", result.content)
  h.eq(false, result.is_multiline)
end

-- =============================================================================
-- mcp formatter
-- =============================================================================
T["mcp"] = new_set()
T["mcp"]["format_description"] = new_set()

T["mcp"]["format_description"]["shows server and tool name with JSON input"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.mcp")
    return fmt.format_description({ name = "mcp__mcp_atlassian__jira_search", input = { jql = "assignee = currentUser()" } })
  ]])
  h.eq('**MCP mcp_atlassian: Jira Search** {"jql":"assignee = currentUser()"}', result)
end

T["mcp"]["format_description"]["shows full tool name when pattern has no server separator"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.mcp")
    return fmt.format_description({ name = "mcp__solo_tool" })
  ]])
  h.eq("**MCP Mcp Solo Tool**", result)
end

T["mcp"]["format_description"]["shows full JSON input with multiple fields"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.mcp")
    return fmt.format_description({ name = "mcp__server__search", input = { query = "test", limit = 10 } })
  ]])
  h.expect_match(result, "^%*%*MCP server: Search%*%*")
  h.expect_match(result, '"query":"test"')
  h.expect_match(result, '"limit":10')
end

T["mcp"]["format_description"]["truncates long JSON input"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.mcp")
    local long_query = string.rep("x", 100)
    return fmt.format_description({ name = "mcp__server__search", input = { query = long_query } })
  ]])
  h.expect_match(result, "^%*%*MCP server: Search%*%*")
  h.expect_match(result, "%.%.%.$")
end

T["mcp"]["format_description"]["shows only name for empty input"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.mcp")
    return fmt.format_description({ name = "mcp__server__tool", input = {} })
  ]])
  h.eq("**MCP server: Tool**", result)
end

T["mcp"]["format_message"] = new_set()

T["mcp"]["format_message"]["shows result text blocks in fenced block"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.mcp")
    local content, is_multiline = fmt.format_message({
      name = "mcp__server__tool",
      status = "completed",
      content = { { type = "text", text = "line 1\nline 2" } },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("````\nline 1\nline 2\n````\n", result.content)
  h.eq(true, result.is_multiline)
end

T["mcp"]["format_message"]["shows plain string result in fenced block"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.mcp")
    local content, is_multiline = fmt.format_message({
      name = "mcp__server__tool",
      status = "completed",
      content = "plain result",
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("````\nplain result\n````\n", result.content)
  h.eq(true, result.is_multiline)
end

T["mcp"]["format_message"]["falls back to description when in progress"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.mcp")
    local content, is_multiline = fmt.format_message({
      name = "mcp__mcp_atlassian__jira_search",
      status = "in_progress",
      input = { jql = "project = TEST" },
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq('**MCP mcp_atlassian: Jira Search** {"jql":"project = TEST"}', result.content)
  h.eq(false, result.is_multiline)
end

T["mcp"]["format_message"]["falls back to description when result is empty"] = function()
  local result = child.lua([[
    local fmt = require("codecompanion.amp.tool_formatters.mcp")
    local content, is_multiline = fmt.format_message({
      name = "mcp__server__tool",
      status = "completed",
      content = {},
    })
    return { content = content, is_multiline = is_multiline }
  ]])
  h.eq("**MCP server: Tool**", result.content)
  h.eq(false, result.is_multiline)
end

-- =============================================================================
-- formatter registry dispatch
-- =============================================================================
T["registry"] = new_set()

T["registry"]["dispatches unknown tools to default formatter"] = function()
  local result = child.lua([[
    local fmts = require("codecompanion.amp.tool_formatters")
    return fmts.format_description({ name = "web_search", input = { objective = "test query" } })
  ]])
  h.eq("**Web Search** test query", result)
end

T["registry"]["dispatches known tools to their specific formatter"] = function()
  local result = child.lua([[
    local fmts = require("codecompanion.amp.tool_formatters")
    return fmts.format_description({ name = "Grep", input = { pattern = "TODO" } })
  ]])
  h.eq("**Grep** `TODO`", result)
end

T["registry"]["dispatches mcp tools to mcp formatter"] = function()
  local result = child.lua([[
    local fmts = require("codecompanion.amp.tool_formatters")
    return fmts.format_description({ name = "mcp__mcp_atlassian__jira_search", input = { jql = "project = TEST" } })
  ]])
  h.eq('**MCP mcp_atlassian: Jira Search** {"jql":"project = TEST"}', result)
end

return T
