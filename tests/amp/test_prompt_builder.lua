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

T["prompt_builder"] = new_set()

-- ============================================================================
-- Fluent API
-- ============================================================================
T["prompt_builder"]["fluent API"] = new_set()

T["prompt_builder"]["fluent API"]["handler registration methods return self"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })

    local r1 = pb:on_message_chunk(function() end)
    local r2 = pb:on_thought_chunk(function() end)
    local r3 = pb:on_tool_call(function() end)
    local r4 = pb:on_tool_update(function() end)
    local r5 = pb:on_complete(function() end)
    local r6 = pb:on_error(function() end)
    local r7 = pb:on_usage(function() end)
    local r8 = pb:with_options({ silent = true })

    return r1 == pb and r2 == pb and r3 == pb and r4 == pb
      and r5 == pb and r6 == pb and r7 == pb and r8 == pb
  ]])
  h.is_true(result)
end

T["prompt_builder"]["fluent API"]["all handlers are stored correctly"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })

    local fn1 = function() return "message_chunk" end
    local fn2 = function() return "thought_chunk" end
    local fn3 = function() return "tool_call" end
    local fn4 = function() return "tool_update" end
    local fn5 = function() return "complete" end
    local fn6 = function() return "error" end
    local fn7 = function() return "usage" end

    pb:on_message_chunk(fn1)
      :on_thought_chunk(fn2)
      :on_tool_call(fn3)
      :on_tool_update(fn4)
      :on_complete(fn5)
      :on_error(fn6)
      :on_usage(fn7)

    return {
      message_chunk = pb.handlers.on_message_chunk() == "message_chunk",
      thought_chunk = pb.handlers.on_thought_chunk() == "thought_chunk",
      tool_call = pb.handlers.on_tool_call() == "tool_call",
      tool_update = pb.handlers.on_tool_update() == "tool_update",
      complete = pb.handlers.on_complete() == "complete",
      error = pb.handlers.on_error() == "error",
      usage = pb.handlers.on_usage() == "usage",
    }
  ]])
  h.is_true(result.message_chunk)
  h.is_true(result.thought_chunk)
  h.is_true(result.tool_call)
  h.is_true(result.tool_update)
  h.is_true(result.complete)
  h.is_true(result.error)
  h.is_true(result.usage)
end

T["prompt_builder"]["fluent API"]["with_options stores options"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    pb:with_options({ silent = true, foo = "bar" })

    return pb.options
  ]])
  h.eq({ silent = true, foo = "bar" }, result)
end

-- ============================================================================
-- build_prompt
-- ============================================================================
T["prompt_builder"]["build_prompt"] = new_set()

T["prompt_builder"]["build_prompt"]["builds correct structure for string content"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hello world" })
    return pb:build_prompt()
  ]])
  h.eq({
    type = "user",
    message = {
      role = "user",
      content = { { type = "text", text = "hello world" } },
    },
  }, result)
end

T["prompt_builder"]["build_prompt"]["builds correct structure for table content with text blocks"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, {
      role = "user",
      content = {
        { type = "text", text = "first" },
        { type = "text", text = "second" },
      },
    })
    return pb:build_prompt()
  ]])
  h.eq({
    type = "user",
    message = {
      role = "user",
      content = {
        { type = "text", text = "first" },
        { type = "text", text = "second" },
      },
    },
  }, result)
end

T["prompt_builder"]["build_prompt"]["passes through image blocks in content"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, {
      role = "user",
      content = {
        { type = "text", text = "look at this" },
        { type = "image", source = { data = "base64data" } },
        { type = "image_url", url = "https://example.com/img.png" },
      },
    })
    return pb:build_prompt()
  ]])
  h.eq({
    type = "user",
    message = {
      role = "user",
      content = {
        { type = "text", text = "look at this" },
        { type = "image", source = { data = "base64data" } },
        { type = "image_url", url = "https://example.com/img.png" },
      },
    },
  }, result)
end

T["prompt_builder"]["build_prompt"]["produces empty content array for nil message"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, nil)
    return pb:build_prompt()
  ]])
  h.eq({
    type = "user",
    message = {
      role = "user",
      content = {},
    },
  }, result)
end

-- ============================================================================
-- send
-- ============================================================================
T["prompt_builder"]["send"] = new_set()

T["prompt_builder"]["send"]["sets connection._active_prompt to self"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    pb:send()
    return conn._active_prompt == pb
  ]])
  h.is_true(result)
end

T["prompt_builder"]["send"]["writes JSON-encoded prompt with trailing newline"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "test msg" })
    pb:send()

    local written = conn._written[1]
    local ends_with_newline = written:sub(-1) == "\n"
    local json_part = written:sub(1, -2)
    local decoded = vim.json.decode(json_part)

    return {
      ends_with_newline = ends_with_newline,
      decoded = decoded,
    }
  ]])
  h.is_true(result.ends_with_newline)
  h.eq({
    type = "user",
    message = {
      role = "user",
      content = { { type = "text", text = "test msg" } },
    },
  }, result.decoded)
end

T["prompt_builder"]["send"]["calls on_error handler when write_message fails"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        return false
      end,
    }
    local error_msg = nil
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    pb:on_error(function(err) error_msg = err end)
    pb:send()
    return error_msg
  ]])
  h.eq("Failed to send prompt to Amp - connection may be closed", result)
end

T["prompt_builder"]["send"]["clears _active_prompt on write failure"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        return false
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    pb:on_error(function() end)
    pb:send()
    return conn._active_prompt == nil
  ]])
  h.is_true(result)
end

-- ============================================================================
-- listen
-- ============================================================================
T["prompt_builder"]["listen"] = new_set()

T["prompt_builder"]["listen"]["sets connection._active_prompt to self"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    pb:listen()
    return conn._active_prompt == pb
  ]])
  h.is_true(result)
end

T["prompt_builder"]["listen"]["does NOT write anything to the connection"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    pb:listen()
    return #conn._written
  ]])
  h.eq(0, result)
end

T["prompt_builder"]["listen"]["returns object with cancel method"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    local req = pb:listen()
    return type(req.cancel) == "function"
  ]])
  h.is_true(result)
end

-- ============================================================================
-- cancel
-- ============================================================================
T["prompt_builder"]["cancel"] = new_set()

T["prompt_builder"]["cancel"]["calls on_complete with canceled"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local complete_reason = nil
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    pb:on_complete(function(reason) complete_reason = reason end)
    pb:send()
    pb:cancel()
    return complete_reason
  ]])
  h.eq("canceled", result)
end

T["prompt_builder"]["cancel"]["clears connection._active_prompt"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    pb:send()
    pb:cancel()
    return conn._active_prompt == nil
  ]])
  h.is_true(result)
end

T["prompt_builder"]["cancel"]["does nothing if not the active prompt"] = function()
  local result = child.lua([[
    local PromptBuilder = require("codecompanion.amp.prompt_builder")
    local conn = {
      adapter = { name = "test", formatted_name = "Test", type = "amp" },
      _active_prompt = nil,
      _state = { finalized_generation = -1 },
      methods = { encode = vim.json.encode },
      _written = {},
      write_message = function(self, data)
        table.insert(self._written, data)
        return true
      end,
    }
    local complete_called = false
    local pb = PromptBuilder.new(conn, { role = "user", content = "hi" })
    pb:on_complete(function() complete_called = true end)
    -- Do NOT send/listen, so pb is NOT the active prompt
    pb:cancel()
    return {
      complete_called = complete_called,
      active_prompt_nil = conn._active_prompt == nil,
    }
  ]])
  h.is_false(result.complete_called)
  h.is_true(result.active_prompt_nil)
end

return T
