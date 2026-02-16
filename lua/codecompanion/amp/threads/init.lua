--[[
===============================================================================
    File:       codecompanion/amp/threads/init.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Thread management for Amp CLI integration.
      Provides listing, continuation, and handoff functionality.
      Re-exports the public API from display and file_io sub-modules.
===============================================================================
--]]

local display = require("codecompanion.amp.threads.display")
local file_io = require("codecompanion.amp.threads.file_io")
local messages = require("codecompanion.amp.threads.messages")
local log = require("codecompanion.utils.log")

local M = {}

M.format_relative_time = display.format_relative_time
M.format_relative_time_ms = display.format_relative_time_ms
M.group_threads_by_handoff = display.group_threads_by_handoff
M.flatten_thread_trees = display.flatten_thread_trees

M.list_local = file_io.list_local
M.read_handoff_info = file_io.read_handoff_info
M.read_display_messages = messages.read_display_messages
M.read_agent_mode = file_io.read_agent_mode
M.resolve_blocked_tool_calls = file_io.resolve_blocked_tool_calls

---Create a handoff from an existing thread
---@param args { thread_id: string, goal: string, callback?: fun(new_thread_id: string|nil, err?: string) }
---@return string|nil new_thread_id Synchronous return if no callback provided
function M.handoff(args)
  local cmd = { "amp", "threads", "handoff", args.thread_id, "--goal", args.goal, "--print" }

  log:debug("[amp::threads::handoff] Creating handoff from %s with goal: %s", args.thread_id, args.goal)

  if args.callback then
    -- Async version
    vim.system(cmd, { text = true }, function(obj)
      vim.schedule(function()
        if obj.code ~= 0 then
          log:error("[amp::threads::handoff] Failed: %s", obj.stderr)
          args.callback(nil, obj.stderr or "Failed to create handoff")
          return
        end
        local new_thread_id = vim.trim(obj.stdout or "")
        log:debug("[amp::threads::handoff] Created new thread: %s", new_thread_id)
        args.callback(new_thread_id, nil)
      end)
    end)
    return nil
  else
    -- Sync version
    local obj = vim.system(cmd, { text = true }):wait()
    if obj.code ~= 0 then
      log:error("[amp::threads::handoff] Failed: %s", obj.stderr)
      return nil
    end
    local new_thread_id = vim.trim(obj.stdout or "")
    log:debug("[amp::threads::handoff] Created new thread: %s", new_thread_id)
    return new_thread_id
  end
end

---Build command for continuing a thread
---@param thread_id string
---@param base_args string[] Base command arguments (e.g., {"--stream-json", "--stream-json-input"})
---@return string[]
function M.build_continue_command(thread_id, base_args)
  local cmd = { "amp", "threads", "continue", thread_id, "--execute" }
  for _, arg in ipairs(base_args) do
    if arg ~= "amp" and arg ~= "--execute" then
      table.insert(cmd, arg)
    end
  end
  return cmd
end

return M
