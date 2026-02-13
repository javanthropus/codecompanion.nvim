--[[
===============================================================================
    File:       codecompanion/amp/approvals.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Handles Amp tool approval requests from the delegate script.
      Called via nvim --remote-expr from the codecompanion-amp-approve script.
===============================================================================
--]]

local M = {}

---@type table<string, boolean>
local session_approved = {}

---Handle an approval request from the Amp delegate script.
---Called synchronously via --remote-expr. Must return an integer.
---@param payload { tool: string, args: table }
---@return integer exit_code 0=allow, 1=ask operator, 2=reject
function M.request(payload)
  if not payload or type(payload) ~= "table" then
    return 1
  end

  local tool = payload.tool or "unknown"
  local args = payload.args or {}
  local cmd = args.cmd

  local approval_key = cmd or args.path
  if approval_key and session_approved[approval_key] then
    return 0
  end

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

  local prompt
  if tool == "Bash" and cmd then
    prompt = "Amp wants to run:\n\n" .. cmd .. "\n"
  elseif file_tools[tool] and args.path then
    prompt = "Amp wants to " .. friendly:lower() .. ":\n\n" .. args.path .. "\n"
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
      prompt = "Amp wants to use " .. friendly .. ":\n\n" .. table.concat(parts, "\n") .. "\n"
    else
      prompt = "Amp wants to use " .. friendly .. "\n"
    end
  end

  local choice = vim.fn.confirm(prompt, "&Allow\nAllow for &Session\n&Reject", 3, "Question")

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

---Reset all session approvals (public API for users)
function M.reset()
  session_approved = {}
end

return M
