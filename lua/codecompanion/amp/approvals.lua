--[[
===============================================================================
    File:       codecompanion/amp/approvals.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Handles Amp tool approval requests from the delegate script.

      Uses a 2-phase begin(payload) / poll(id) protocol so the delegate
      script can request approval via --remote-expr without blocking
      Neovim's RPC handler.  The approval UI is a non-blocking floating
      window that allows background UI updates while waiting for input.
===============================================================================
--]]

local M = {}

---@type fun(args: { id: integer, prompt: string, approval_key: string|nil })|nil
M.show_approval = nil

---@type table<string, boolean>
local session_approved = {}

---@type table<integer, { done: boolean, exit_code: integer }>
local pending_requests = {}
local next_request_id = 0

---Build the approval prompt string for a given tool and args.
---@param tool string
---@param args table
---@return string
local function build_prompt(tool, args)
  local cmd = args.cmd

  local function display_name(name)
    if not name:find("_") then
      return name
    end
    local s = name:gsub("_", " ")
    return s:sub(1, 1):upper() .. s:sub(2)
  end

  local friendly = display_name(tool)

  local file_tools = {
    edit_file = true,
    create_file = true,
    undo_edit = true,
    delete_file = true,
  }

  if tool == "Bash" and cmd then
    return "Amp wants to run:\n\n" .. cmd .. "\n"
  elseif file_tools[tool] and args.path then
    return "Amp wants to " .. friendly:lower() .. ":\n\n" .. args.path .. "\n"
  else
    local parts = {}
    for k, v in pairs(args) do
      local s = type(v) == "string" and v or vim.inspect(v, { newline = " ", indent = "" })
      if #s > 200 then
        s = s:sub(1, 200) .. "..."
      end
      table.insert(parts, string.format("  %s: %s", k, s))
    end
    if #parts > 0 then
      return "Amp wants to use " .. friendly .. ":\n\n" .. table.concat(parts, "\n") .. "\n"
    else
      return "Amp wants to use " .. friendly .. "\n"
    end
  end
end

---Resolve a confirm dialog choice into an exit code and update session state.
---@param choice integer 1=Allow, 2=Session, 3=Reject
---@param approval_key string|nil
---@return integer exit_code 0=allow, 2=reject
local function resolve_choice(choice, approval_key)
  if choice == 1 then
    return 0
  elseif choice == 2 then
    if approval_key then
      session_approved[approval_key] = true
    end
    return 0
  else
    return 2
  end
end

---Show a non-blocking floating window for an approval request.
---Resolves the pending request when the user presses a key.
---Can be overridden via M.show_approval for testing.
---@param args { id: integer, prompt: string, approval_key: string|nil }
local function show_approval_float(args)
  local lines = vim.split(args.prompt, "\n")
  table.insert(lines, "")
  table.insert(lines, "[A]llow  [S]ession  [R]eject")

  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  width = math.min(width + 4, math.floor(vim.o.columns * 0.8))
  local height = math.min(#lines, math.floor(vim.o.lines * 0.5))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " Amp Approval ",
    title_pos = "center",
    zindex = 100,
  })

  local function close_and_resolve(choice)
    local req = pending_requests[args.id]
    if req and not req.done then
      req.exit_code = resolve_choice(choice, args.approval_key)
      req.done = true
    end
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  local key_opts = { buffer = buf, nowait = true }
  vim.keymap.set("n", "a", function()
    close_and_resolve(1)
  end, key_opts)
  vim.keymap.set("n", "A", function()
    close_and_resolve(1)
  end, key_opts)
  vim.keymap.set("n", "s", function()
    close_and_resolve(2)
  end, key_opts)
  vim.keymap.set("n", "S", function()
    close_and_resolve(2)
  end, key_opts)
  vim.keymap.set("n", "r", function()
    close_and_resolve(3)
  end, key_opts)
  vim.keymap.set("n", "R", function()
    close_and_resolve(3)
  end, key_opts)
  vim.keymap.set("n", "<Esc>", function()
    close_and_resolve(3)
  end, key_opts)
  vim.keymap.set("n", "q", function()
    close_and_resolve(3)
  end, key_opts)

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      close_and_resolve(3)
    end,
  })
end

---Begin an asynchronous approval request.
---Opens a non-blocking floating window and returns immediately.
---@param payload { tool: string, args: table }
---@return integer id Request ID for polling, or -1 if payload is invalid
function M.begin(payload)
  if not payload or type(payload) ~= "table" then
    return -1
  end

  local tool = payload.tool or "unknown"
  local args = payload.args or {}

  local approval_key = args.cmd or args.path
  if approval_key and session_approved[approval_key] then
    next_request_id = next_request_id + 1
    local id = next_request_id
    pending_requests[id] = { done = true, exit_code = 0 }
    return id
  end

  local prompt = build_prompt(tool, args)

  next_request_id = next_request_id + 1
  local id = next_request_id
  pending_requests[id] = { done = false, exit_code = 1 }

  local show_fn = M.show_approval or show_approval_float
  vim.schedule(function()
    show_fn({ id = id, prompt = prompt, approval_key = approval_key })
  end)

  return id
end

---Poll for the result of an asynchronous approval request.
---@param id integer Request ID returned by begin()
---@return integer exit_code -1=pending, 0=allow, 1=ask operator, 2=reject
function M.poll(id)
  local req = pending_requests[id]
  if not req then
    return 1
  end
  if not req.done then
    return -1
  end
  pending_requests[id] = nil
  return req.exit_code
end

---Resolve a pending approval request programmatically.
---@param args { id: integer, choice: integer, approval_key: string|nil }
function M.resolve(args)
  local req = pending_requests[args.id]
  if req and not req.done then
    req.exit_code = resolve_choice(args.choice, args.approval_key)
    req.done = true
  end
end

---Remove all unresolved pending requests.
---Returns the number of entries cleaned up.
---@return integer count
function M.cleanup_stale()
  local count = 0
  for id, req in pairs(pending_requests) do
    if not req.done then
      pending_requests[id] = nil
      count = count + 1
    end
  end
  return count
end

---Reset all session approvals (public API for users)
function M.reset()
  session_approved = {}
end

return M
