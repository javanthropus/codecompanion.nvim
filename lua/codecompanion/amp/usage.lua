--[[
===============================================================================
    File:       codecompanion/amp/usage.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Token usage normalization and display formatting for Amp integration.
      Handles both snake_case (live stream) and camelCase (thread JSON) fields.
===============================================================================
--]]

local M = {}

---Format context window size for display
---@param max number Maximum tokens
---@return string Formatted size (e.g., "168K", "1.0M")
function M.format_context_size(max)
  if max >= 1000000 then
    return string.format("%.1fM", max / 1000000)
  elseif max >= 1000 then
    return string.format("%dK", math.floor(max / 1000))
  else
    return tostring(max)
  end
end

---Normalize usage data field names to snake_case.
---Amp's live stream uses snake_case (input_tokens) while thread JSON files
---use camelCase (inputTokens). This function accepts either format.
---@param usage table Raw usage data
---@return table Normalized usage with snake_case keys
function M.normalize(usage)
  if not usage then
    return {}
  end
  return {
    input_tokens = usage.input_tokens or usage.inputTokens or 0,
    output_tokens = usage.output_tokens or usage.outputTokens or 0,
    max_tokens = usage.max_tokens or usage.maxInputTokens or 0,
    cache_creation_input_tokens = usage.cache_creation_input_tokens or usage.cacheCreationInputTokens or 0,
    cache_read_input_tokens = usage.cache_read_input_tokens or usage.cacheReadInputTokens or 0,
  }
end

---Compute total context token count from normalized usage data.
---@param normalized_usage table Normalized usage (output of M.normalize)
---@return number Total context tokens (input + cache_creation + cache_read)
function M.compute_total_context(normalized_usage)
  return normalized_usage.input_tokens
    + normalized_usage.cache_creation_input_tokens
    + normalized_usage.cache_read_input_tokens
end

---Format token usage for display as virtual text segments with context warnings.
---Returns a table of {text, hl_group} pairs suitable for nvim_buf_set_extmark virt_text.
---@param usage table Amp usage data (raw, will be normalized)
---@param opts? { mode?: string, show_mode?: boolean }
---@return table[] Virtual text segments
function M.format_display(usage, opts)
  opts = opts or {}

  local segments
  if not usage then
    segments = { { "", "CodeCompanionChatTokens" } }
  else
    local u = M.normalize(usage)
    local total_context = M.compute_total_context(u)

    local percentage = 0
    if u.max_tokens > 0 then
      percentage = math.floor((total_context / u.max_tokens) * 100)
    end

    segments = {
      { string.format(" (%d%% of %s)", percentage, M.format_context_size(u.max_tokens)), "CodeCompanionChatTokens" },
    }

    if percentage >= 90 then
      table.insert(segments, { " ⚠ context limit", "DiagnosticError" })
    elseif percentage >= 80 then
      table.insert(segments, { " ⚠ context limit", "DiagnosticWarn" })
    end
  end

  if opts.show_mode ~= false and opts.mode then
    table.insert(segments, { " [" .. opts.mode .. "]", "CodeCompanionChatHeaderMode" })
  end

  return segments
end

return M
