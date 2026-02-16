-- File I/O operations for Amp thread management.

local display = require("codecompanion.amp.threads.display")
local log = require("codecompanion.utils.log")

local uv = vim.uv or vim.loop

local M = {}

---@class CodeCompanion.Amp.ThreadRelationship
---@field threadID string Related thread ID
---@field type string Relationship type (e.g., "handoff", "fork")
---@field role string Role in relationship ("parent" or "child")
---@field createdAt? number Timestamp in ms
---@field comment? string Handoff comment/goal

---@class CodeCompanion.Amp.Thread
---@field id string Thread ID (e.g., "T-019c2ded-0c3f-715e-8900-e9f5cdaba3d5")
---@field title string Thread title
---@field last_updated string Human-readable time (e.g., "12s ago", "1h ago")
---@field age string Human-readable age from creation time
---@field visibility string Visibility level (e.g., "Private", "Public")
---@field messages number Number of messages in the thread
---@field relationships CodeCompanion.Amp.ThreadRelationship[] Handoff/fork relationships
---@field _created_ms number Creation timestamp in milliseconds

local _thread_cache = {}

---@return string
function M.amp_threads_dir()
  local xdg = vim.env.XDG_DATA_HOME
  if not xdg or xdg == "" then
    xdg = uv.os_homedir() .. "/.local/share"
  end
  return xdg .. "/amp/threads"
end

---@param uri string
---@return string|nil
local function file_uri_to_path(uri)
  if type(uri) ~= "string" or not vim.startswith(uri, "file://") then
    return nil
  end
  local path = uri:sub(8):gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
  return vim.fs.normalize(path)
end

---@param cwd string
---@param workspace_path string|nil
---@return boolean
local function cwd_matches_workspace(cwd, workspace_path)
  if not workspace_path then
    return false
  end
  return vim.fs.normalize(cwd) == vim.fs.normalize(workspace_path)
end

---Open, read, close, and JSON-decode a file given its path and size.
---@param path string
---@param size number
---@return table|nil
local function decode_json_file(path, size)
  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local data = uv.fs_read(fd, size, 0)
  uv.fs_close(fd)
  if not data then
    return nil
  end
  local ok, obj = pcall(vim.json.decode, data)
  if not ok or type(obj) ~= "table" then
    return nil
  end
  return obj
end

---Read and decode a thread JSON file by thread ID.
---@param thread_id string
---@return table|nil obj The decoded JSON object
---@return string path The file path (useful for write-back)
local function read_thread_json(thread_id)
  local path = M.amp_threads_dir() .. "/" .. thread_id .. ".json"
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return nil
  end
  local obj = decode_json_file(path, stat.size)
  if not obj then
    return nil
  end
  return obj, path
end

---@param args { path: string, stat: table }
---@return CodeCompanion.Amp.Thread|nil
local function read_thread_file(args)
  local path = args.path
  local stat = args.stat
  local mtime_key = stat.mtime.sec * 1000000000 + (stat.mtime.nsec or 0)
  local cached = _thread_cache[path]
  if cached and cached.mtime_key == mtime_key and cached.size == stat.size then
    return cached.thread
  end
  local obj = decode_json_file(path, stat.size)
  if not obj then
    return nil
  end
  local ws_uri = ((((obj.env or {}).initial or {}).trees or {})[1] or {}).uri
  local thread = {
    id = obj.id or path:match("(T%-[%w%-]+)%.json$") or "",
    title = obj.title or "Untitled",
    last_updated = display.format_relative_time(obj.updatedAt),
    age = "",
    visibility = "",
    messages = type(obj.messages) == "table" and #obj.messages or 0,
    relationships = type(obj.relationships) == "table" and obj.relationships or {},
    _workspace_path = file_uri_to_path(ws_uri),
    _mtime = stat.mtime.sec,
    _created_ms = tonumber(obj.created) or (stat.mtime.sec * 1000),
  }
  _thread_cache[path] = { mtime_key = mtime_key, size = stat.size, thread = thread }
  return thread
end

---Read the handoff information from a child thread's JSON file.
---Returns the handoff context (parent thread reference + bullet summary) and
---the goal text as separate strings.  Returns nil when the thread is not a
---handoff child or its JSON file cannot be read.
---@param args { thread_id: string }
---@return { context: string, goal: string, parent_thread_id: string }|nil
function M.read_handoff_info(args)
  local obj = read_thread_json(args.thread_id)
  if not obj then
    return nil
  end
  local child_rel = nil
  for _, rel in ipairs(type(obj.relationships) == "table" and obj.relationships or {}) do
    if rel.type == "handoff" and rel.role == "child" then
      child_rel = rel
      break
    end
  end
  if not child_rel then
    return nil
  end
  local raw_messages = obj.messages
  if type(raw_messages) ~= "table" or #raw_messages == 0 then
    return nil
  end
  local first_msg = raw_messages[1]
  if first_msg.role ~= "user" then
    return nil
  end
  local full_text = nil
  local content = first_msg.content
  if type(content) == "table" then
    for _, block in ipairs(content) do
      if type(block) == "table" and block.type == "text" and type(block.text) == "string" then
        full_text = block.text
        break
      end
    end
  elseif type(content) == "string" then
    full_text = content
  end
  if not full_text then
    return nil
  end
  local goal = child_rel.comment or ""
  local context_text = full_text
  if goal ~= "" then
    local goal_start = full_text:find(goal, 1, true)
    if goal_start then
      context_text = vim.trim(full_text:sub(1, goal_start - 1))
    end
  end
  return {
    context = context_text,
    goal = goal,
    parent_thread_id = child_rel.threadID,
  }
end

---Resolve any blocked-on-user tool results in a thread by rewriting them as error results.
---This allows Amp to resume the thread — the model will see the tool errored and retry it.
---@param args { thread_id: string }
---@return boolean modified True if the thread file was changed
function M.resolve_blocked_tool_calls(args)
  local obj, path = read_thread_json(args.thread_id)
  if not obj then
    return false
  end
  local raw_messages = obj.messages
  if type(raw_messages) ~= "table" then
    return false
  end
  local modified = false
  for _, msg in ipairs(raw_messages) do
    if msg.role == "user" and type(msg.content) == "table" then
      for _, block in ipairs(msg.content) do
        if type(block) == "table" and block.type == "tool_result" then
          local run = block.run
          if type(run) == "table" and run.status == "blocked-on-user" then
            block.content = "Tool execution was interrupted because the approval request timed out. Please retry."
            block.is_error = true
            block.run = { status = "error", error = { message = "Approval timed out" } }
            modified = true
          end
        end
      end
    end
  end
  if not modified then
    return false
  end
  local encode_ok, encoded = pcall(vim.json.encode, obj)
  if not encode_ok then
    log:error("[amp::threads::resolve_blocked_tool_calls] Failed to encode modified thread")
    return false
  end
  local tmp_path = path .. ".amptmp"
  local wfd = uv.fs_open(tmp_path, "w", 438)
  if not wfd then
    log:error("[amp::threads::resolve_blocked_tool_calls] Failed to open temp file for writing")
    return false
  end
  uv.fs_write(wfd, encoded)
  uv.fs_close(wfd)
  local rename_ok, rename_err = os.rename(tmp_path, path)
  if not rename_ok then
    log:error("[amp::threads::resolve_blocked_tool_calls] Failed to rename temp file: %s", rename_err)
    os.remove(tmp_path)
    return false
  end
  _thread_cache[path] = nil
  log:info("[amp::threads::resolve_blocked_tool_calls] Resolved blocked tool calls in thread %s", args.thread_id)
  return true
end

---List threads from Amp's local thread storage
---@param opts? { workspace_only?: boolean, cwd?: string, limit?: number, callback?: fun(threads: CodeCompanion.Amp.Thread[], err?: string) }
---@return CodeCompanion.Amp.Thread[]|nil
function M.list_local(opts)
  opts = opts or {}
  local cwd = opts.cwd or uv.cwd()
  local limit = opts.limit or 50
  local dir = M.amp_threads_dir()
  local function do_list()
    local handle = uv.fs_scandir(dir)
    if not handle then
      log:warn("[amp::threads::list_local] Cannot open threads dir: %s", dir)
      return {}
    end
    local files = {}
    while true do
      local name, typ = uv.fs_scandir_next(handle)
      if not name then
        break
      end
      if (typ == "file" or typ == nil) and name:match("^T%-.+%.json$") and not name:match("%.amptmp$") then
        local fpath = dir .. "/" .. name
        local st = uv.fs_stat(fpath)
        if st and st.type == "file" then
          table.insert(files, { path = fpath, stat = st })
        end
      end
    end
    table.sort(files, function(a, b)
      return a.stat.mtime.sec > b.stat.mtime.sec
    end)
    local out = {}
    local max_scan = limit * 10
    for i, f in ipairs(files) do
      if i > max_scan or #out >= limit then
        break
      end
      local t = read_thread_file(f)
      if t then
        if not opts.workspace_only or cwd_matches_workspace(cwd, t._workspace_path) then
          table.insert(out, t)
        end
      end
    end
    return out
  end

  if opts.callback then
    vim.schedule(function()
      local ok, result = pcall(do_list)
      if not ok then
        opts.callback({}, tostring(result))
      else
        opts.callback(result, nil)
      end
    end)
    return nil
  else
    return do_list()
  end
end

---Read the agent mode from a thread's JSON file.
---@param args { thread_id: string }
---@return string|nil mode The agentMode value (e.g., "smart", "rush", "deep", "free")
function M.read_agent_mode(args)
  local obj = read_thread_json(args.thread_id)
  if not obj then
    return nil
  end
  local mode = obj.agentMode
  if type(mode) == "string" and mode ~= "" then
    return mode
  end
  return nil
end

return M
