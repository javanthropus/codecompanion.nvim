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

        function make_mock_connection()
          return {
            session_id = nil,
            _state = { tools = {}, generation = 1, finalized_generation = -1 },
            _active_prompt = nil,
            _handlers = {},
            methods = { decode = vim.json.decode },
            _fire_request_finished = function(self, status)
              self._request_finished_status = status
            end,
            _finalize_prompt = function(self, args)
              self._finalize_prompt_args = args
            end,
            trigger_handoff = function(self)
              self._handoff_triggered = true
            end,
          }
        end

        function make_mock_prompt()
          return {
            handlers = {
              on_message_chunk = function(content, meta)
                _G._captured_message_chunks = _G._captured_message_chunks or {}
                table.insert(_G._captured_message_chunks, content)
                _G._captured_message_metas = _G._captured_message_metas or {}
                table.insert(_G._captured_message_metas, meta)
              end,
              on_thought_chunk = function(content, meta)
                _G._captured_thought_chunks = _G._captured_thought_chunks or {}
                table.insert(_G._captured_thought_chunks, content)
                _G._captured_thought_metas = _G._captured_thought_metas or {}
                table.insert(_G._captured_thought_metas, meta)
              end,
              on_tool_call = function(call)
                _G._captured_tool_calls = _G._captured_tool_calls or {}
                table.insert(_G._captured_tool_calls, call)
              end,
              on_tool_update = function(update)
                _G._captured_tool_updates = _G._captured_tool_updates or {}
                table.insert(_G._captured_tool_updates, update)
              end,
              on_usage = function(usage)
                _G._captured_usage = usage
              end,
              on_complete = function(reason)
                _G._captured_complete_reason = reason
              end,
            },
            options = {},
            _fire_streaming = function() end,
          }
        end
      ]])
    end,
    post_once = child.stop,
  },
})

-- ============================================================================
-- dispatch routing
-- ============================================================================
T["dispatch"] = new_set()

T["dispatch"]["routes system/init messages to handle_init"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    dispatcher.dispatch(conn, { type = "system", subtype = "init", session_id = "sess-123", tools = { "tool1" } })
    return conn.session_id
  ]])
  h.eq("sess-123", result)
end

T["dispatch"]["routes assistant messages to handle_assistant_message"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.dispatch(conn, {
      type = "assistant",
      message = { content = { { type = "text", text = "hello" } } },
    })
    return _G._captured_message_chunks
  ]])
  h.eq({ "hello" }, result)
end

T["dispatch"]["routes user messages to handle_user_message"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.dispatch(conn, {
      type = "user",
      message = {
        content = { { type = "tool_result", tool_use_id = "t1", content = "output", is_error = false } },
      },
    })
    return _G._captured_tool_updates ~= nil
  ]])
  h.is_true(result)
end

T["dispatch"]["routes result messages to handle_result"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.dispatch(conn, { type = "result", is_error = false, subtype = "done" })
    return conn._finalize_prompt_args ~= nil
  ]])
  h.is_true(result)
end

T["dispatch"]["ignores unknown message types"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    local ok = pcall(dispatcher.dispatch, conn, { type = "unknown_type" })
    return ok
  ]])
  h.is_true(result)
end

-- ============================================================================
-- handle_init
-- ============================================================================
T["handle_init"] = new_set()

T["handle_init"]["sets session_id on connection"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    dispatcher.handle_init(conn, { session_id = "abc-456", tools = {} })
    return conn.session_id
  ]])
  h.eq("abc-456", result)
end

T["handle_init"]["sets tools list on connection._state.tools"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    dispatcher.handle_init(conn, { session_id = "s1", tools = { "read", "write", "exec" } })
    return conn._state.tools
  ]])
  h.eq({ "read", "write", "exec" }, result)
end

T["handle_init"]["fires on_init handler"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    local init_fired = false
    conn._handlers.on_init = function()
      init_fired = true
    end
    dispatcher.handle_init(conn, { session_id = "s1", tools = {} })
    return init_fired
  ]])
  h.is_true(result)
end

-- ============================================================================
-- handle_assistant_message
-- ============================================================================
T["handle_assistant_message"] = new_set()

T["handle_assistant_message"]["does nothing when no active prompt"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    local ok = pcall(dispatcher.handle_assistant_message, conn, {
      message = { content = { { type = "text", text = "hello" } } },
    })
    return ok
  ]])
  h.is_true(result)
end

T["handle_assistant_message"]["fires on_message_chunk for text blocks"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      message = { content = { { type = "text", text = "chunk1" }, { type = "text", text = "chunk2" } } },
    })
    return _G._captured_message_chunks
  ]])
  h.eq({ "chunk1", "chunk2" }, result)
end

T["handle_assistant_message"]["fires on_thought_chunk for thinking blocks"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      message = { content = { { type = "thinking", thinking = "let me think..." } } },
    })
    return _G._captured_thought_chunks
  ]])
  h.eq({ "let me think..." }, result)
end

T["handle_assistant_message"]["fires on_tool_call for tool_use blocks with correct shape"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      message = {
        content = {
          {
            type = "tool_use",
            id = "call-1",
            name = "read_file",
            input = { path = "/tmp/test.lua" },
          },
        },
      },
    })
    return _G._captured_tool_calls[1]
  ]])
  h.eq({
    toolCallId = "call-1",
    name = "read_file",
    input = { path = "/tmp/test.lua" },
    status = "in_progress",
  }, result)
end

T["handle_assistant_message"]["fires on_usage when usage data present"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      message = { content = {}, usage = { input_tokens = 100, output_tokens = 50 } },
    })
    return _G._captured_usage
  ]])
  h.eq({ input_tokens = 100, output_tokens = 50 }, result)
end

T["handle_assistant_message"]["fires on_complete and clears active prompt on stop_reason=end_turn"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      message = { content = {}, stop_reason = "end_turn" },
    })
    return {
      complete_reason = _G._captured_complete_reason,
      active_prompt_cleared = conn._active_prompt == nil,
      request_finished_status = conn._request_finished_status,
    }
  ]])
  h.eq("end_turn", result.complete_reason)
  h.is_true(result.active_prompt_cleared)
  h.eq("success", result.request_finished_status)
end

T["handle_assistant_message"]["triggers handoff on stop_reason=max_tokens"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      message = { content = {}, stop_reason = "max_tokens" },
    })
    return conn._handoff_triggered
  ]])
  h.is_true(result)
end

T["handle_assistant_message"]["surfaces permission_denials as message chunks"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      message = { content = {}, permission_denials = { "write access denied", "exec denied" } },
    })
    return _G._captured_message_chunks
  ]])
  h.eq({
    "\n[Permission denied: write access denied]\n",
    "\n[Permission denied: exec denied]\n",
  }, result)
end

-- ============================================================================
-- handle_user_message
-- ============================================================================
T["handle_user_message"] = new_set()

T["handle_user_message"]["does nothing when no active prompt"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    local ok = pcall(dispatcher.handle_user_message, conn, {
      message = { content = { { type = "tool_result", tool_use_id = "t1", content = "x" } } },
    })
    return ok
  ]])
  h.is_true(result)
end

T["handle_user_message"]["fires on_tool_update for tool_result blocks"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_user_message(conn, {
      message = {
        content = { { type = "tool_result", tool_use_id = "t1", content = "file contents", is_error = false } },
      },
    })
    return _G._captured_tool_updates[1]
  ]])
  h.eq({
    toolCallId = "t1",
    content = "file contents",
    is_error = false,
    status = "completed",
  }, result)
end

T["handle_user_message"]["JSON-decodes string content starting with {"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_user_message(conn, {
      message = {
        content = {
          { type = "tool_result", tool_use_id = "t2", content = '{"key":"value","num":42}', is_error = false },
        },
      },
    })
    return _G._captured_tool_updates[1].content
  ]])
  h.eq({ key = "value", num = 42 }, result)
end

T["handle_user_message"]["passes non-JSON string content as-is"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_user_message(conn, {
      message = {
        content = {
          { type = "tool_result", tool_use_id = "t3", content = "plain text output", is_error = false },
        },
      },
    })
    return _G._captured_tool_updates[1].content
  ]])
  h.eq("plain text output", result)
end

-- ============================================================================
-- handle_result
-- ============================================================================
T["handle_result"] = new_set()

T["handle_result"]["does nothing when no active prompt"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    local ok = pcall(dispatcher.handle_result, conn, { is_error = false, subtype = "done" })
    return { ok = ok, finalized = conn._finalize_prompt_args ~= nil }
  ]])
  h.is_true(result.ok)
  h.is_false(result.finalized)
end

T["handle_result"]["calls _finalize_prompt with error status when is_error=true"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_result(conn, { is_error = true, error = "something went wrong" })
    return conn._finalize_prompt_args
  ]])
  h.eq({
    status = "error",
    message = "something went wrong",
    request_status = "error",
  }, result)
end

T["handle_result"]["calls _finalize_prompt with complete status when is_error=false"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_result(conn, { is_error = false, subtype = "done" })
    return conn._finalize_prompt_args
  ]])
  h.eq({
    status = "complete",
    message = "done",
    request_status = "success",
  }, result)
end

-- ============================================================================
-- parent_tool_use_id propagation
-- ============================================================================
T["parent_tool_use_id"] = new_set()

T["parent_tool_use_id"]["passes parent_tool_use_id in message chunk meta"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      type = "assistant",
      parent_tool_use_id = "toolu_parent_123",
      message = { content = { { type = "text", text = "subagent output" } } },
    })
    return _G._captured_message_metas[1]
  ]])
  h.eq({ parent_tool_use_id = "toolu_parent_123" }, result)
end

T["parent_tool_use_id"]["passes nil parent_tool_use_id when absent"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      type = "assistant",
      message = { content = { { type = "text", text = "main output" } } },
    })
    local meta = _G._captured_message_metas[1]
    return meta.parent_tool_use_id == nil
  ]])
  h.is_true(result)
end

T["parent_tool_use_id"]["passes parent_tool_use_id in thought chunk meta"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      type = "assistant",
      parent_tool_use_id = "toolu_parent_456",
      message = { content = { { type = "thinking", thinking = "subagent thinking" } } },
    })
    return _G._captured_thought_metas[1]
  ]])
  h.eq({ parent_tool_use_id = "toolu_parent_456" }, result)
end

T["parent_tool_use_id"]["includes parent_tool_use_id in tool_call payload"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      type = "assistant",
      parent_tool_use_id = "toolu_parent_789",
      message = {
        content = {
          { type = "tool_use", id = "call-sub-1", name = "Bash", input = { cmd = "ls" } },
        },
      },
    })
    return _G._captured_tool_calls[1].parent_tool_use_id
  ]])
  h.eq("toolu_parent_789", result)
end

T["parent_tool_use_id"]["includes parent_tool_use_id in tool_update payload"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_user_message(conn, {
      type = "user",
      parent_tool_use_id = "toolu_parent_abc",
      message = {
        content = {
          { type = "tool_result", tool_use_id = "call-sub-1", content = "result", is_error = false },
        },
      },
    })
    return _G._captured_tool_updates[1].parent_tool_use_id
  ]])
  h.eq("toolu_parent_abc", result)
end

T["parent_tool_use_id"]["normalizes vim.NIL parent_tool_use_id to nil"] = function()
  local result = child.lua([[
    local dispatcher = require("codecompanion.amp.dispatcher")
    local conn = make_mock_connection()
    conn._active_prompt = make_mock_prompt()
    dispatcher.handle_assistant_message(conn, {
      type = "assistant",
      parent_tool_use_id = vim.NIL,
      message = { content = { { type = "text", text = "test" } } },
    })
    local meta = _G._captured_message_metas[1]
    return meta.parent_tool_use_id == nil
  ]])
  h.is_true(result)
end

return T
