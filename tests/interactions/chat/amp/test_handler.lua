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

-- Actual Amp CLI tool_result content samples captured from `amp --stream-json`
--
-- edit_file result: content is a JSON string '{"diff":"```diff\n...\n```","lineRange":[1,1]}'
-- Since it starts with "{", handle_user_message JSON-decodes it into a table
-- with keys: diff (string), lineRange (table)
--
-- undo_edit result: content is a plain string "```diff\n...\n```"
-- Since it does NOT start with "{", it stays as a plain string

T["AmpHandler"] = new_set()
T["AmpHandler"]["tool display"] = new_set()

T["AmpHandler"]["tool display"]["edit_file result content is decoded into table with diff key"] = function()
  local result = child.lua([[
    -- This is the raw JSON string from Amp's stream-json for an edit_file tool_result
    local raw = '{"diff":"```diff\\nIndex: /tmp/test.txt\\n===================================================================\\n--- /tmp/test.txt\\toriginal\\n+++ /tmp/test.txt\\tmodified\\n@@ -1,1 +1,1 @@\\n-Hello world\\n+Goodbye world\\n```","lineRange":[1,1]}'

    -- handle_user_message checks: starts with "{"? → decode
    local starts_with_brace = raw:sub(1, 1) == "{"
    local decoded = vim.json.decode(raw)

    return {
      starts_with_brace = starts_with_brace,
      content_type = type(decoded),
      has_diff = type(decoded.diff) == "string",
      diff_has_backticks = decoded.diff:find("```") ~= nil,
      diff_has_newlines = decoded.diff:find("\n") ~= nil,
    }
  ]])

  h.is_true(result.starts_with_brace)
  h.eq("table", result.content_type)
  h.is_true(result.has_diff)
  h.is_true(result.diff_has_backticks)
  h.is_true(result.diff_has_newlines)
end

T["AmpHandler"]["tool display"]["undo_edit result content is a plain string"] = function()
  local result = child.lua([[
    -- This is the raw content from Amp's stream-json for an undo_edit tool_result
    local raw = "```diff\nIndex: /tmp/test.txt\n===================================================================\n--- /tmp/test.txt\toriginal\n+++ /tmp/test.txt\tmodified\n@@ -1,1 +1,1 @@\n-Goodbye world\n+Hello world\n```"

    -- handle_user_message checks: starts with "{"? → no, stays as string
    local starts_with_brace = raw:sub(1, 1) == "{"

    return {
      starts_with_brace = starts_with_brace,
      content_type = type(raw),
      has_backticks = raw:find("```") ~= nil,
      has_newlines = raw:find("\n") ~= nil,
    }
  ]])

  h.eq(false, result.starts_with_brace)
  h.eq("string", result.content_type)
  h.is_true(result.has_backticks)
  h.is_true(result.has_newlines)
end

T["AmpHandler"]["tool display"]["process_tool_call renders edit_file diff as multiline"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_edit_123",
      name = "edit_file",
      input = { path = "/tmp/test.txt", old_str = "Hello", new_str = "Goodbye" },
      status = "in_progress",
    })

    local decoded_content = {
      diff = "```diff\nIndex: /tmp/test.txt\n===================================================================\n--- /tmp/test.txt\toriginal\n+++ /tmp/test.txt\tmodified\n@@ -1,1 +1,1 @@\n-Hello world\n+Goodbye world\n```",
      lineRange = { 1, 1 },
    }
    handler:handle_tool_update({
      toolCallId = "toolu_edit_123",
      content = decoded_content,
      status = "completed",
    })

    local initial_msg = buffer_messages[1]
    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    return {
      total_messages = #buffer_messages,
      initial_type = initial_msg and initial_msg.opts.type,
      initial_has_pending = initial_msg and initial_msg.data.content:find("Edit File") ~= nil,
      buf_has_index = buf_text:find("Index:") ~= nil,
      buf_has_diff_markers = buf_text:find("%-Hello world") ~= nil,
      buf_has_backticks = buf_text:find("```") ~= nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.eq("tool_message", result.initial_type)
  h.is_true(result.initial_has_pending)
  h.is_true(result.buf_has_index)
  h.is_true(result.buf_has_diff_markers)
  h.is_true(result.buf_has_backticks)
end

T["AmpHandler"]["tool display"]["process_tool_call renders undo_edit diff as multiline"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_undo_456",
      name = "undo_edit",
      input = { path = "/tmp/test.txt" },
      status = "in_progress",
    })

    local content = "```diff\nIndex: /tmp/test.txt\n===================================================================\n--- /tmp/test.txt\toriginal\n+++ /tmp/test.txt\tmodified\n@@ -1,1 +1,1 @@\n-Goodbye world\n+Hello world\n```"

    handler:handle_tool_update({
      toolCallId = "toolu_undo_456",
      content = content,
      status = "completed",
    })

    local initial_msg = buffer_messages[1]
    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    return {
      total_messages = #buffer_messages,
      initial_type = initial_msg and initial_msg.opts.type,
      buf_has_backticks = buf_text:find("```") ~= nil,
      buf_has_diff_markers = buf_text:find("%-Goodbye world") ~= nil,
      buf_has_index = buf_text:find("Index:") ~= nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.eq("tool_message", result.initial_type)
  h.is_true(result.buf_has_backticks)
  h.is_true(result.buf_has_diff_markers)
  h.is_true(result.buf_has_index)
end

T["AmpHandler"]["tool display"]["process_tool_call shows only summary for unknown tools"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_ws_123",
      name = "web_search",
      input = { objective = "Find Neovim docs" },
      status = "in_progress",
    })

    handler:handle_tool_update({
      toolCallId = "toolu_ws_123",
      content = { results = { { title = "Neovim", url = "https://neovim.io" } } },
      status = "completed",
    })

    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    local has_summary = false
    for _, line in ipairs(all_lines) do
      if line:find("Web Search") and line:find("Find Neovim docs") then
        has_summary = true
        break
      end
    end

    return {
      total_messages = #buffer_messages,
      initial_type = buffer_messages[1] and buffer_messages[1].opts.type,
      has_summary = has_summary,
      buf_has_json_fence = buf_text:find("````json") ~= nil,
      buf_has_result_content = buf_text:find("neovim%.io") ~= nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.eq("tool_message", result.initial_type)
  h.is_true(result.has_summary)
  -- Tool result content should NOT be rendered
  h.eq(false, result.buf_has_json_fence)
  h.eq(false, result.buf_has_result_content)
end

T["AmpHandler"]["tool display"]["tool call content is not included in handler output"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    chat.add_buf_message = function(self, data, opts)
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_message_chunk("Hello from LLM")

    handler:handle_tool_call({
      toolCallId = "toolu_edit_123",
      name = "edit_file",
      input = { path = "/tmp/test.txt" },
      status = "in_progress",
    })
    handler:handle_tool_update({
      toolCallId = "toolu_edit_123",
      content = { diff = "```diff\n-old\n+new\n```", lineRange = { 1, 1 } },
      status = "completed",
    })

    handler:handle_message_chunk(" and more text")

    return {
      output_count = #handler.output,
      output_contents = handler.output,
    }
  ]])

  h.eq(2, result.output_count)
  h.eq("Hello from LLM", result.output_contents[1])
  h.eq(" and more text", result.output_contents[2])
end

T["AmpHandler"]["tool display"]["only last user message is sent to Amp"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    -- Simulate what create_and_send_prompt does: extract last user message
    -- from the full message history, then pass only that to session_prompt
    local full_history = {
      { role = "system", content = "You are a helpful assistant." },
      { role = "user", content = "Edit file test.txt to say hello" },
      { role = "assistant", content = "Done, I edited the file." },
      { role = "user", content = "What is 1 + 1?" },
    }

    -- Find last user message (as handler's last_user_message() does)
    local last_msg
    for i = #full_history, 1, -1 do
      if full_history[i].role == "user" then
        last_msg = full_history[i]
        break
      end
    end

    local PromptBuilder = require("codecompanion.amp.prompt_builder")

    -- Mock a minimal connection object
    local mock_connection = { _active_prompt = nil }
    local builder = PromptBuilder.new(mock_connection, last_msg)
    local prompt = builder:build_prompt()

    local texts = {}
    for _, block in ipairs(prompt.message.content) do
      if block.type == "text" then
        table.insert(texts, block.text)
      end
    end

    return {
      content_count = #prompt.message.content,
      texts = texts,
      prompt_type = prompt.type,
      message_role = prompt.message.role,
    }
  ]])

  h.eq("user", result.prompt_type)
  h.eq("user", result.message_role)
  h.eq(1, result.content_count)
  h.eq({ "What is 1 + 1?" }, result.texts)
end

T["AmpHandler"]["tool display"]["non-edit tool update renders inline via update_buf_line"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_read_789",
      name = "Read",
      input = { path = "/tmp/test.txt" },
      status = "in_progress",
    })

    handler:handle_tool_update({
      toolCallId = "toolu_read_789",
      content = "file contents here",
      status = "completed",
    })

    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    return {
      total_messages = #buffer_messages,
      buf_has_read = buf_text:find("Read") ~= nil,
      buf_has_path = buf_text:find("test.txt") ~= nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.is_true(result.buf_has_read)
  h.is_true(result.buf_has_path)
end

T["AmpHandler"]["tool display"]["process_tool_call renders Bash output as multiline"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_bash_001",
      name = "Bash",
      input = { cmd = "ls -la /tmp" },
      status = "in_progress",
    })

    handler:handle_tool_update({
      toolCallId = "toolu_bash_001",
      content = { output = "total 0\ndrwxrwxrwt 2 root root 40 Jan 1 00:00 .\n", exitCode = 0 },
      status = "completed",
    })

    local initial_msg = buffer_messages[1]
    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    return {
      total_messages = #buffer_messages,
      initial_type = initial_msg and initial_msg.opts.type,
      initial_has_bash = initial_msg and initial_msg.data.content:find("%$") ~= nil,
      buf_has_total = buf_text:find("total 0") ~= nil,
      buf_has_backticks = buf_text:find("````") ~= nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.eq("tool_message", result.initial_type)
  h.is_true(result.initial_has_bash)
  h.is_true(result.buf_has_total)
  h.is_true(result.buf_has_backticks)
end

T["AmpHandler"]["tool display"]["process_tool_call renders Bash with empty output as summary line"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_bash_002",
      name = "Bash",
      input = { cmd = "touch /tmp/test" },
      status = "in_progress",
    })

    handler:handle_tool_update({
      toolCallId = "toolu_bash_002",
      content = { output = "", exitCode = 0 },
      status = "completed",
    })

    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    return {
      total_messages = #buffer_messages,
      buf_has_dollar = buf_text:find("%$") ~= nil,
      buf_has_cmd = buf_text:find("touch /tmp/test") ~= nil,
      buf_has_no_fences = buf_text:find("````") == nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.is_true(result.buf_has_dollar)
  h.is_true(result.buf_has_cmd)
  h.is_true(result.buf_has_no_fences)
end

T["AmpHandler"]["tool display"]["process_tool_call renders Grep results as multiline"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_grep_001",
      name = "Grep",
      input = { pattern = "format_tool_summary", path = "lua/" },
      status = "in_progress",
    })

    handler:handle_tool_update({
      toolCallId = "toolu_grep_001",
      content = {
        "lua/handler.lua:361:local function format_tool_summary(tool_call)",
        "lua/handler.lua:461:local summary = format_tool_summary(tool_call)",
      },
      status = "completed",
    })

    local initial_msg = buffer_messages[1]
    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    return {
      total_messages = #buffer_messages,
      initial_type = initial_msg and initial_msg.opts.type,
      initial_has_grep = initial_msg and initial_msg.data.content:find("Grep") ~= nil,
      buf_has_backticks = buf_text:find("````") ~= nil,
      buf_has_match = buf_text:find("format_tool_summary") ~= nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.eq("tool_message", result.initial_type)
  h.is_true(result.initial_has_grep)
  h.is_true(result.buf_has_backticks)
  h.is_true(result.buf_has_match)
end

T["AmpHandler"]["tool display"]["Bash output is truncated when exceeding max lines"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            opts = { tool_output_max_lines = 5, tool_output_tail_lines = 3 },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        opts = { tool_output_max_lines = 5, tool_output_tail_lines = 3 },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    local lines = {}
    for i = 1, 10 do
      table.insert(lines, "line " .. i)
    end
    local output = table.concat(lines, "\n") .. "\n"

    handler:handle_tool_call({
      toolCallId = "toolu_bash_trunc",
      name = "Bash",
      input = { cmd = "some_command" },
      status = "in_progress",
    })
    handler:handle_tool_update({
      toolCallId = "toolu_bash_trunc",
      content = { output = output, exitCode = 0 },
      status = "completed",
    })

    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    return {
      total_messages = #buffer_messages,
      has_truncation_notice = buf_text:find("5 lines truncated") ~= nil,
      has_line_1 = buf_text:find("line 1") ~= nil,
      has_line_5 = buf_text:find("line 5") ~= nil,
      has_line_6 = buf_text:find("line 6") == nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.is_true(result.has_truncation_notice)
  h.is_true(result.has_line_1)
  h.is_true(result.has_line_5)
  h.is_true(result.has_line_6)
end

T["AmpHandler"]["tool display"]["Grep output is truncated when exceeding max lines"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            opts = { tool_output_max_lines = 3, tool_output_tail_lines = 2 },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        opts = { tool_output_max_lines = 3, tool_output_tail_lines = 2 },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    local matches = {}
    for i = 1, 8 do
      table.insert(matches, "file.lua:" .. i .. ":match " .. i)
    end

    handler:handle_tool_call({
      toolCallId = "toolu_grep_trunc",
      name = "Grep",
      input = { pattern = "match", path = "lua/" },
      status = "in_progress",
    })
    handler:handle_tool_update({
      toolCallId = "toolu_grep_trunc",
      content = matches,
      status = "completed",
    })

    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    return {
      total_messages = #buffer_messages,
      has_truncation_notice = buf_text:find("5 lines truncated") ~= nil,
      has_match_1 = buf_text:find("match 1") ~= nil,
      has_match_3 = buf_text:find("match 3") ~= nil,
      has_match_4 = buf_text:find("match 4") == nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.is_true(result.has_truncation_notice)
  h.is_true(result.has_match_1)
  h.is_true(result.has_match_3)
  h.is_true(result.has_match_4)
end

T["AmpHandler"]["tool display"]["short Bash output is not truncated"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            opts = { tool_output_max_lines = 200, tool_output_tail_lines = 15 },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        opts = { tool_output_max_lines = 200, tool_output_tail_lines = 15 },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_bash_short",
      name = "Bash",
      input = { cmd = "echo hi" },
      status = "in_progress",
    })
    handler:handle_tool_update({
      toolCallId = "toolu_bash_short",
      content = { output = "hi\n", exitCode = 0 },
      status = "completed",
    })

    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local buf_text = table.concat(all_lines, "\n")

    return {
      total_messages = #buffer_messages,
      has_truncation_notice = buf_text:find("truncated") ~= nil,
      has_hi = buf_text:find("hi") ~= nil,
    }
  ]])

  h.eq(1, result.total_messages)
  h.eq(false, result.has_truncation_notice)
  h.is_true(result.has_hi)
end

T["AmpHandler"]["tool display"]["Bash tool call content is not included in handler output"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    chat.add_buf_message = function(self, data, opts)
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_message_chunk("Before bash")

    handler:handle_tool_call({
      toolCallId = "toolu_bash_003",
      name = "Bash",
      input = { cmd = "echo hi" },
      status = "in_progress",
    })
    handler:handle_tool_update({
      toolCallId = "toolu_bash_003",
      content = { output = "hi\n", exitCode = 0 },
      status = "completed",
    })

    handler:handle_message_chunk(" after bash")

    return {
      output_count = #handler.output,
      output_contents = handler.output,
    }
  ]])

  h.eq(2, result.output_count)
  h.eq("Before bash", result.output_contents[1])
  h.eq(" after bash", result.output_contents[2])
end

T["AmpHandler"]["tool display"]["concurrent tool edits insert content at their own anchor positions"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_edit_A",
      name = "edit_file",
      input = { path = "/tmp/a.txt", old_str = "old", new_str = "new" },
      status = "in_progress",
    })

    handler:handle_tool_call({
      toolCallId = "toolu_edit_B",
      name = "edit_file",
      input = { path = "/tmp/b.txt", old_str = "foo", new_str = "bar" },
      status = "in_progress",
    })

    handler:handle_tool_update({
      toolCallId = "toolu_edit_A",
      content = { diff = "```diff\n-old\n+new\n```", lineRange = { 1, 1 } },
      status = "completed",
    })

    handler:handle_tool_update({
      toolCallId = "toolu_edit_B",
      content = { diff = "```diff\n-foo\n+bar\n```", lineRange = { 1, 1 } },
      status = "completed",
    })

    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)

    local a_summary_line = nil
    local b_summary_line = nil
    local a_diff_found_below = false
    local b_diff_found_below = false
    for i, line in ipairs(all_lines) do
      if line:find("a%.txt") then
        a_summary_line = i
      end
      if line:find("b%.txt") then
        b_summary_line = i
      end
      if a_summary_line and not a_diff_found_below and line:find("%-old") then
        a_diff_found_below = i > a_summary_line
      end
      if b_summary_line and not b_diff_found_below and line:find("%-foo") then
        b_diff_found_below = i > b_summary_line
      end
    end

    return {
      total_messages = #buffer_messages,
      a_summary_found = a_summary_line ~= nil,
      b_summary_found = b_summary_line ~= nil,
      a_diff_below_summary = a_diff_found_below,
      b_diff_below_summary = b_diff_found_below,
      a_before_b = (a_summary_line or 0) < (b_summary_line or 0),
    }
  ]])

  h.eq(2, result.total_messages)
  h.is_true(result.a_summary_found)
  h.is_true(result.b_summary_found)
  h.is_true(result.a_diff_below_summary)
  h.is_true(result.b_diff_below_summary)
  h.is_true(result.a_before_b)
end

T["AmpHandler"]["tool display"]["no status extmark on multiline tool body"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    local buffer_messages = {}
    chat.add_buf_message = function(self, data, opts)
      table.insert(buffer_messages, { data = data, opts = opts })
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_edit_ns",
      name = "edit_file",
      input = { path = "/tmp/test.txt", old_str = "a", new_str = "b" },
      status = "in_progress",
    })
    handler:handle_tool_update({
      toolCallId = "toolu_edit_ns",
      content = { diff = "```diff\n-a\n+b\n```", lineRange = { 1, 1 } },
      status = "completed",
    })

    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)

    local ns_icons = vim.api.nvim_create_namespace("CodeCompanion-tool_icons")
    local summary_line = nil
    local summary_has_icon = false
    local content_lines_with_icon = 0
    for i, line in ipairs(all_lines) do
      if line:find("test%.txt") or line:find("edit_file") then
        summary_line = i
        local row = i - 1
        local extmarks = vim.api.nvim_buf_get_extmarks(chat.bufnr, ns_icons, { row, 0 }, { row, -1 }, {})
        summary_has_icon = #extmarks > 0
        break
      end
    end

    if summary_line then
      for i = summary_line + 1, #all_lines do
        local row = i - 1
        local extmarks = vim.api.nvim_buf_get_extmarks(chat.bufnr, ns_icons, { row, 0 }, { row, -1 }, {})
        if #extmarks > 0 then
          content_lines_with_icon = content_lines_with_icon + 1
        end
      end
    end

    return {
      summary_has_icon = summary_has_icon,
      content_lines_with_icon = content_lines_with_icon,
      has_diff_content = vim.tbl_contains(all_lines, "-a") or false,
    }
  ]])

  h.is_true(result.summary_has_icon)
  h.eq(0, result.content_lines_with_icon)
  h.is_true(result.has_diff_content)
end

T["AmpHandler"]["tool display"]["icon extmark is updated in-place across tool updates"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    chat.add_buf_message = function(self, data, opts)
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    -- Initial tool call creates the extmark
    handler:handle_tool_call({
      toolCallId = "toolu_read_reuse",
      name = "Read",
      input = { path = "/tmp/file.txt" },
      status = "in_progress",
    })

    local ns_icons = vim.api.nvim_create_namespace("CodeCompanion-tool_icons")
    local extmarks_after_call = vim.api.nvim_buf_get_extmarks(chat.bufnr, ns_icons, 0, -1, {})
    local initial_id = extmarks_after_call[1] and extmarks_after_call[1][1]

    -- Update the tool call (still in progress) — should reuse the same extmark id
    handler:handle_tool_update({
      toolCallId = "toolu_read_reuse",
      content = "file contents here",
      status = "in_progress",
    })

    local extmarks_after_update = vim.api.nvim_buf_get_extmarks(chat.bufnr, ns_icons, 0, -1, {})
    local updated_id = extmarks_after_update[1] and extmarks_after_update[1][1]

    return {
      initial_id = initial_id,
      updated_id = updated_id,
      ids_match = initial_id == updated_id,
      total_extmarks_after_update = #extmarks_after_update,
    }
  ]])

  h.is_true(result.initial_id ~= nil)
  h.is_true(result.ids_match)
  h.eq(1, result.total_extmarks_after_update)
end

T["AmpHandler"]["tool display"]["Icons.apply updates extmark in-place when id is provided"] = function()
  local result = child.lua([[
    local Icons = require("codecompanion.interactions.chat.ui.icons")
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "line 1", "line 2" })

    -- Create an initial extmark
    local id1 = Icons.apply(bufnr, 0, "in_progress", { virt_text_pos = "inline", priority = 120 })

    -- Update the same extmark by passing its id
    local id2 = Icons.apply(bufnr, 0, "completed", { virt_text_pos = "inline", priority = 120, id = id1 })

    local ns_icons = vim.api.nvim_create_namespace("CodeCompanion-tool_icons")
    local all_extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns_icons, 0, -1, { details = true })

    return {
      id1 = id1,
      id2 = id2,
      ids_match = id1 == id2,
      total_extmarks = #all_extmarks,
      final_hl = all_extmarks[1] and all_extmarks[1][4] and all_extmarks[1][4].virt_text[1][2],
    }
  ]])

  h.is_true(result.id1 ~= nil)
  h.is_true(result.ids_match)
  h.eq(1, result.total_extmarks)
  h.eq("CodeCompanionChatToolSuccessIcon", result.final_hl)
end

T["AmpHandler"]["tool display"]["Icons.apply creates new extmark when no id is provided"] = function()
  local result = child.lua([[
    local Icons = require("codecompanion.interactions.chat.ui.icons")
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "line 1", "line 2" })

    local id1 = Icons.apply(bufnr, 0, "in_progress", { virt_text_pos = "inline", priority = 120 })
    local id2 = Icons.apply(bufnr, 0, "completed", { virt_text_pos = "inline", priority = 120 })

    local ns_icons = vim.api.nvim_create_namespace("CodeCompanion-tool_icons")
    local all_extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns_icons, 0, -1, {})

    return {
      ids_differ = id1 ~= id2,
      total_extmarks = #all_extmarks,
    }
  ]])

  h.is_true(result.ids_differ)
  h.eq(2, result.total_extmarks)
end

T["AmpHandler"]["tool display"]["concurrent tools have exactly one icon extmark each"] = function()
  local result = child.lua([[
    local chat = h.setup_chat_buffer({
      adapters = {
        amp = {
          test_amp = {
            name = "test_amp",
            type = "amp",
            roles = { llm = "assistant", user = "user" },
            commands = { default = { "echo" } },
            handlers = {
              setup = function() return true end,
              form_messages = function(a, m) return m end,
            },
          },
        },
      },
    }, {
      name = "test_amp",
      config = {
        name = "test_amp",
        type = "amp",
        roles = { llm = "assistant", user = "user" },
        commands = { default = { "echo" } },
        handlers = {
          setup = function() return true end,
          form_messages = function(a, m) return m end,
        },
      },
    })

    local AmpHandler = require("codecompanion.interactions.chat.amp.handler")
    local handler = AmpHandler.new(chat)

    chat.add_buf_message = function(self, data, opts)
      vim.bo[chat.bufnr].modifiable = true
      local line_count = vim.api.nvim_buf_line_count(chat.bufnr)
      vim.api.nvim_buf_set_lines(chat.bufnr, line_count, line_count, false, { data.content or "" })
      vim.bo[chat.bufnr].modifiable = false
      return line_count + 1
    end

    handler:handle_tool_call({
      toolCallId = "toolu_edit_A",
      name = "edit_file",
      input = { path = "/tmp/a.txt", old_str = "old", new_str = "new" },
      status = "in_progress",
    })
    handler:handle_tool_call({
      toolCallId = "toolu_edit_B",
      name = "edit_file",
      input = { path = "/tmp/b.txt", old_str = "foo", new_str = "bar" },
      status = "in_progress",
    })

    handler:handle_tool_update({
      toolCallId = "toolu_edit_A",
      content = { diff = "```diff\n-old\n+new\n```", lineRange = { 1, 1 } },
      status = "completed",
    })
    handler:handle_tool_update({
      toolCallId = "toolu_edit_B",
      content = { diff = "```diff\n-foo\n+bar\n```", lineRange = { 1, 1 } },
      status = "completed",
    })

    local all_lines = vim.api.nvim_buf_get_lines(chat.bufnr, 0, -1, false)
    local ns_icons = vim.api.nvim_create_namespace("CodeCompanion-tool_icons")

    local a_summary_row = nil
    local b_summary_row = nil
    for i, line in ipairs(all_lines) do
      if line:find("a%.txt") then
        a_summary_row = i - 1
      end
      if line:find("b%.txt") then
        b_summary_row = i - 1
      end
    end

    local a_icon_count = 0
    local b_icon_count = 0
    local stray_icon_count = 0

    local all_extmarks = vim.api.nvim_buf_get_extmarks(chat.bufnr, ns_icons, 0, -1, {})
    for _, extmark in ipairs(all_extmarks) do
      local row = extmark[2]
      if row == a_summary_row then
        a_icon_count = a_icon_count + 1
      elseif row == b_summary_row then
        b_icon_count = b_icon_count + 1
      else
        stray_icon_count = stray_icon_count + 1
      end
    end

    return {
      a_summary_found = a_summary_row ~= nil,
      b_summary_found = b_summary_row ~= nil,
      a_icon_count = a_icon_count,
      b_icon_count = b_icon_count,
      stray_icon_count = stray_icon_count,
      total_extmarks = #all_extmarks,
      all_lines = all_lines,
    }
  ]])

  h.is_true(result.a_summary_found)
  h.is_true(result.b_summary_found)
  h.eq(1, result.a_icon_count)
  h.eq(1, result.b_icon_count)
  h.eq(0, result.stray_icon_count)
  h.eq(2, result.total_extmarks)
end

return T
