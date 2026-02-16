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

return T
