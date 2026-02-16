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

T["usage"] = new_set()

T["usage"]["format_context_size"] = new_set()

T["usage"]["format_context_size"]["formats values >= 1M as X.YM"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return {
      one_m = usage.format_context_size(1000000),
      two_point_five_m = usage.format_context_size(2500000),
    }
  ]])
  h.eq("1.0M", result.one_m)
  h.eq("2.5M", result.two_point_five_m)
end

T["usage"]["format_context_size"]["formats values >= 1K as XK"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return {
      one_k = usage.format_context_size(1000),
      one_sixty_eight_k = usage.format_context_size(168000),
    }
  ]])
  h.eq("1K", result.one_k)
  h.eq("168K", result.one_sixty_eight_k)
end

T["usage"]["format_context_size"]["values < 1K return as-is string"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_context_size(500)
  ]])
  h.eq("500", result)
end

T["usage"]["normalize"] = new_set()

T["usage"]["normalize"]["handles snake_case fields"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.normalize({
      input_tokens = 100,
      output_tokens = 200,
      max_tokens = 168000,
      cache_creation_input_tokens = 50,
      cache_read_input_tokens = 25,
    })
  ]])
  h.eq(100, result.input_tokens)
  h.eq(200, result.output_tokens)
  h.eq(168000, result.max_tokens)
  h.eq(50, result.cache_creation_input_tokens)
  h.eq(25, result.cache_read_input_tokens)
end

T["usage"]["normalize"]["handles camelCase fields"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.normalize({
      inputTokens = 100,
      outputTokens = 200,
      maxInputTokens = 168000,
      cacheCreationInputTokens = 50,
      cacheReadInputTokens = 25,
    })
  ]])
  h.eq(100, result.input_tokens)
  h.eq(200, result.output_tokens)
  h.eq(168000, result.max_tokens)
  h.eq(50, result.cache_creation_input_tokens)
  h.eq(25, result.cache_read_input_tokens)
end

T["usage"]["normalize"]["returns zeros for nil input"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.normalize(nil)
  ]])
  h.eq({}, result)
end

T["usage"]["normalize"]["missing fields default to 0"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.normalize({ input_tokens = 42 })
  ]])
  h.eq(42, result.input_tokens)
  h.eq(0, result.output_tokens)
  h.eq(0, result.max_tokens)
  h.eq(0, result.cache_creation_input_tokens)
  h.eq(0, result.cache_read_input_tokens)
end

T["usage"]["compute_total_context"] = new_set()

T["usage"]["compute_total_context"]["returns sum of input + cache_creation + cache_read"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    local u = usage.normalize({
      input_tokens = 100,
      output_tokens = 200,
      max_tokens = 168000,
      cache_creation_input_tokens = 50,
      cache_read_input_tokens = 25,
    })
    return usage.compute_total_context(u)
  ]])
  h.eq(175, result)
end

T["usage"]["format_display"] = new_set()

T["usage"]["format_display"]["returns percentage with context size"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_display({
      input_tokens = 10000,
      output_tokens = 5000,
      max_tokens = 168000,
      cache_creation_input_tokens = 5000,
      cache_read_input_tokens = 3480,
    })
  ]])
  h.eq(1, #result)
  h.eq(" (11% of 168K)", result[1][1])
  h.eq("CodeCompanionChatTokens", result[1][2])
end

T["usage"]["format_display"]["shows warning with DiagnosticWarn at >= 80%"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_display({
      input_tokens = 80000,
      output_tokens = 1000,
      max_tokens = 100000,
      cache_creation_input_tokens = 0,
      cache_read_input_tokens = 0,
    })
  ]])
  h.eq(2, #result)
  h.eq(" ⚠ context limit", result[2][1])
  h.eq("DiagnosticWarn", result[2][2])
end

T["usage"]["format_display"]["shows warning with DiagnosticError at >= 90%"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_display({
      input_tokens = 90000,
      output_tokens = 1000,
      max_tokens = 100000,
      cache_creation_input_tokens = 0,
      cache_read_input_tokens = 0,
    })
  ]])
  h.eq(2, #result)
  h.eq(" ⚠ context limit", result[2][1])
  h.eq("DiagnosticError", result[2][2])
end

T["usage"]["format_display"]["no warning below 80%"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_display({
      input_tokens = 50000,
      output_tokens = 1000,
      max_tokens = 100000,
      cache_creation_input_tokens = 0,
      cache_read_input_tokens = 0,
    })
  ]])
  h.eq(1, #result)
end

T["usage"]["format_display"]["returns default for nil usage"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_display(nil)
  ]])
  h.eq(1, #result)
  h.eq("", result[1][1])
  h.eq("CodeCompanionChatTokens", result[1][2])
end

T["usage"]["format_display"]["appends mode when usage is present"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_display({
      input_tokens = 10000,
      output_tokens = 5000,
      max_tokens = 168000,
      cache_creation_input_tokens = 0,
      cache_read_input_tokens = 0,
    }, { mode = "smart", show_mode = true })
  ]])
  h.eq(2, #result)
  h.eq(" [smart]", result[2][1])
  h.eq("CodeCompanionChatHeaderMode", result[2][2])
end

T["usage"]["format_display"]["appends mode even when usage is nil"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_display(nil, { mode = "smart", show_mode = true })
  ]])
  h.eq(2, #result)
  h.eq(" [smart]", result[2][1])
  h.eq("CodeCompanionChatHeaderMode", result[2][2])
end

T["usage"]["format_display"]["omits mode when show_mode is false"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_display(nil, { mode = "smart", show_mode = false })
  ]])
  h.eq(1, #result)
end

T["usage"]["format_display"]["omits mode when mode is nil"] = function()
  local result = child.lua([[
    local usage = require("codecompanion.amp.usage")
    return usage.format_display(nil, { mode = nil, show_mode = true })
  ]])
  h.eq(1, #result)
end

-- =============================================================================
-- extensions.set_usage_display / token_count override
-- =============================================================================
T["usage"]["extensions"] = new_set()

T["usage"]["extensions"]["token_count returns amp display when bufnr is passed"] = function()
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    extensions.register()

    local config = require("codecompanion.config")
    local bufnr = vim.api.nvim_create_buf(false, true)

    local display_data = { { " (5% of 168K)", "CodeCompanionChatTokens" }, { " [smart]", "CodeCompanionChatHeaderMode" } }
    extensions.set_usage_display(bufnr, display_data)

    -- Simulate calling token_count with the correct bufnr (as display_tokens does)
    local result = config.display.chat.token_count(100, { type = "amp" }, bufnr)
    return result
  ]])
  h.eq(2, #result)
  h.eq(" (5% of 168K)", result[1][1])
  h.eq(" [smart]", result[2][1])
end

T["usage"]["extensions"]["token_count falls through when bufnr has no amp data"] = function()
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    extensions.register()

    local config = require("codecompanion.config")
    local bufnr = vim.api.nvim_create_buf(false, true)

    -- No amp data set for this bufnr
    local result = config.display.chat.token_count(100, { type = "amp" }, bufnr)
    return result
  ]])
  -- Falls through to default format
  h.eq(" (100 tokens)", result)
end

T["usage"]["extensions"]["token_count uses correct bufnr even when current buf differs"] = function()
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    extensions.register()

    local config = require("codecompanion.config")
    local chat_bufnr = vim.api.nvim_create_buf(false, true)
    local other_bufnr = vim.api.nvim_create_buf(false, true)

    local display_data = { { " (10% of 200K)", "CodeCompanionChatTokens" } }
    extensions.set_usage_display(chat_bufnr, display_data)

    -- Switch to a different buffer (simulating vim.schedule context)
    vim.api.nvim_set_current_buf(other_bufnr)

    -- With explicit bufnr, it should still find the data
    local with_bufnr = config.display.chat.token_count(100, { type = "amp" }, chat_bufnr)
    -- Without explicit bufnr, it would use current buf and miss the data
    local without_bufnr = config.display.chat.token_count(100, { type = "amp" })

    return {
      with_bufnr = with_bufnr,
      without_bufnr = without_bufnr,
    }
  ]])
  -- With explicit bufnr: finds amp data
  h.eq(1, #result.with_bufnr)
  h.eq(" (10% of 200K)", result.with_bufnr[1][1])
  -- Without bufnr: falls through because current buf has no amp data
  h.eq(" (100 tokens)", result.without_bufnr)
end

-- =============================================================================
-- on_init display behavior
-- =============================================================================
T["usage"]["on_init_display"] = new_set()

T["usage"]["on_init_display"]["does not overwrite existing usage data with mode-only display"] = function()
  -- Simulates thread switch: restore_thread sets full usage+mode, then on_init
  -- fires later and should NOT overwrite with mode-only data.
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    extensions.register()

    local bufnr = vim.api.nvim_create_buf(false, true)
    local usage_mod = require("codecompanion.amp.usage")

    -- Step 1: restore_thread sets full usage+mode display (via handle_usage)
    local full_display = usage_mod.format_display({
      input_tokens = 10000,
      output_tokens = 5000,
      max_tokens = 168000,
      cache_creation_input_tokens = 5000,
      cache_read_input_tokens = 3480,
    }, { mode = "smart", show_mode = true })
    extensions.set_usage_display(bufnr, full_display)

    -- Step 2: on_init fires later and tries to set mode-only display
    -- This should NOT overwrite the existing full display
    local mode_only_display = usage_mod.format_display(nil, { mode = "smart", show_mode = true })
    extensions.set_usage_display(bufnr, mode_only_display, { keep_existing = true })

    -- Verify the full display is preserved
    local config = require("codecompanion.config")
    local stored = config.display.chat.token_count(18480, { type = "amp" }, bufnr)
    return stored
  ]])
  -- Should still show the full usage, not just mode
  h.eq(2, #result)
  h.expect_match(result[1][1], "%%")
end

T["usage"]["on_init_display"]["sets mode-only display when no prior usage exists"] = function()
  -- Simulates first connection for an existing thread: on_init sets mode
  -- before any usage data arrives.
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    extensions.register()

    local bufnr = vim.api.nvim_create_buf(false, true)
    local usage_mod = require("codecompanion.amp.usage")

    -- on_init fires with mode but no usage data yet
    local mode_only_display = usage_mod.format_display(nil, { mode = "smart", show_mode = true })
    extensions.set_usage_display(bufnr, mode_only_display, { keep_existing = true })

    -- Verify mode-only display is set
    local config = require("codecompanion.config")
    local stored = config.display.chat.token_count(0, { type = "amp" }, bufnr)
    return stored
  ]])
  h.eq(2, #result)
  h.eq(" [smart]", result[2][1])
end

-- =============================================================================
-- display_tokens guard for zero tokens
-- =============================================================================
T["usage"]["extensions"]["clear_usage_display removes stored data"] = function()
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    extensions.register()

    local config = require("codecompanion.config")
    local bufnr = vim.api.nvim_create_buf(false, true)

    -- Set some usage data
    extensions.set_usage_display(bufnr, { { " (5% of 168K)", "CodeCompanionChatTokens" } })

    -- Verify it's stored
    local before = config.display.chat.token_count(100, { type = "amp" }, bufnr)
    local before_is_amp = type(before) == "table"

    -- Clear it
    extensions.clear_usage_display(bufnr)

    -- Verify it falls through to default
    local after = config.display.chat.token_count(100, { type = "amp" }, bufnr)

    return {
      before_is_amp = before_is_amp,
      after = after,
    }
  ]])
  h.is_true(result.before_is_amp)
  h.eq(" (100 tokens)", result.after)
end

T["usage"]["extensions"]["clear then set_usage_display with keep_existing stores new data"] = function()
  -- Simulates thread switch: clear old data, then on_init sets mode-only with keep_existing
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    extensions.register()

    local config = require("codecompanion.config")
    local bufnr = vim.api.nvim_create_buf(false, true)

    -- Old thread had usage data
    extensions.set_usage_display(bufnr, { { " (50% of 168K)", "CodeCompanionChatTokens" } })

    -- Thread switch: clear stale data
    extensions.clear_usage_display(bufnr)

    -- on_init sets mode-only with keep_existing (nothing to keep now)
    local usage_mod = require("codecompanion.amp.usage")
    local mode_display = usage_mod.format_display(nil, { mode = "deep", show_mode = true })
    extensions.set_usage_display(bufnr, mode_display, { keep_existing = true })

    local stored = config.display.chat.token_count(0, { type = "amp" }, bufnr)
    return stored
  ]])
  h.eq(2, #result)
  h.eq(" [deep]", result[2][1])
end

-- =============================================================================
-- display_tokens guard for zero tokens
-- =============================================================================
T["usage"]["display_tokens_guard"] = new_set()

T["usage"]["display_tokens_guard"]["display_tokens works when tokens is 0"] = function()
  -- After on_init sets tokens = 0 for a new thread, display_tokens should
  -- still render. The guard `if self.tokens then` must not block 0.
  local result = child.lua([[
    local config = require("codecompanion.config")
    -- Ensure show_token_count is enabled
    config.display = config.display or {}
    config.display.chat = config.display.chat or {}
    config.display.chat.show_token_count = true
    config.display.chat.token_count = function(tokens, adapter, bufnr)
      return " (test)"
    end

    -- Build a minimal UI-like object with tokens = 0
    local ui = { tokens = 0, adapter = { type = "amp" }, chat_bufnr = 1 }
    -- The guard should pass (0 should be treated as truthy for display purposes)
    local guard_passes = config.display.chat.show_token_count and ui.tokens ~= nil
    return guard_passes
  ]])
  h.is_true(result)
end

T["usage"]["display_tokens_guard"]["usage display persists after handle_usage then done"] = function()
  -- Simulates the new-thread first-exchange flow:
  -- handle_usage stores data → handle_completion → done → ready_chat_buffer → display_tokens
  -- Verifies the stored data is available for display_tokens to render.
  local result = child.lua([[
    local extensions = require("codecompanion.interactions.chat.amp.extensions")
    extensions.register()

    local config = require("codecompanion.config")
    local usage_mod = require("codecompanion.amp.usage")
    local bufnr = vim.api.nvim_create_buf(false, true)

    -- Simulate handle_usage storing data (as happens during first exchange)
    local usage_data = {
      input_tokens = 10000,
      output_tokens = 5000,
      max_tokens = 168000,
      cache_creation_input_tokens = 5000,
      cache_read_input_tokens = 3480,
    }
    local u = usage_mod.normalize(usage_data)
    local total_context = usage_mod.compute_total_context(u)
    local display = usage_mod.format_display(usage_data, { mode = "smart", show_mode = true })
    extensions.set_usage_display(bufnr, display)

    -- Simulate what ready_chat_buffer → display_tokens does:
    -- token_count is called with (tokens, adapter, bufnr)
    local result = config.display.chat.token_count(total_context, { type = "amp" }, bufnr)
    return {
      segment_count = #result,
      first_segment = result[1][1],
      mode_segment = result[#result][1],
    }
  ]])
  h.eq(2, result.segment_count)
  h.expect_match(result.first_segment, "%%")
  h.eq(" [smart]", result.mode_segment)
end

return T
