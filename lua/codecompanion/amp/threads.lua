--[[
===============================================================================
    File:       codecompanion/amp/threads.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Thread management for Amp CLI integration.
      Provides listing, continuation, and handoff functionality.
===============================================================================
--]]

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
local function amp_threads_dir()
  local xdg = vim.env.XDG_DATA_HOME
  if not xdg or xdg == "" then
    xdg = uv.os_homedir() .. "/.local/share"
  end
  return xdg .. "/amp/threads"
end

---@param uri string
---@return string|nil
local function file_uri_to_path(uri)
  if type(uri) ~= "string" then
    return nil
  end
  if not vim.startswith(uri, "file://") then
    return nil
  end
  local path = uri:sub(8)
  path = path:gsub("%%(%x%x)", function(hex)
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

  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local data = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  if not data then
    return nil
  end

  local ok, obj = pcall(vim.json.decode, data)
  if not ok or type(obj) ~= "table" then
    return nil
  end

  local trees = (((obj.env or {}).initial or {}).trees or {})
  local ws_uri = (trees[1] or {}).uri
  local ws_path = file_uri_to_path(ws_uri)

  local msg_count = 0
  if type(obj.messages) == "table" then
    msg_count = #obj.messages
  end

  local created_ms = tonumber(obj.created) or (stat.mtime.sec * 1000)

  local thread = {
    id = obj.id or path:match("(T%-[%w%-]+)%.json$") or "",
    title = obj.title or "Untitled",
    last_updated = M.format_relative_time(obj.updatedAt),
    age = "",
    visibility = "",
    messages = msg_count,
    relationships = type(obj.relationships) == "table" and obj.relationships or {},
    _workspace_path = ws_path,
    _mtime = stat.mtime.sec,
    _created_ms = created_ms,
  }

  _thread_cache[path] = { mtime_key = mtime_key, size = stat.size, thread = thread }
  return thread
end

---Compute the UTC offset in seconds so we can convert os.time() output
---(which treats its table argument as local time) to a true UTC epoch.
---@return number
local function utc_offset()
  local now = os.time()
  local utc = os.date("!*t", now)
  local local_t = os.date("*t", now)
  utc.isdst = local_t.isdst
  return os.difftime(now, os.time(utc))
end

local _utc_offset = utc_offset()

---Format ISO timestamp as relative time
---@param iso_time string|nil ISO 8601 timestamp (assumed UTC)
---@return string
function M.format_relative_time(iso_time)
  if not iso_time then
    return ""
  end

  -- Parse ISO 8601 format: 2026-02-05T15:35:14.263Z
  local year, month, day, hour, min, sec = iso_time:match("(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not year then
    return iso_time
  end

  -- os.time treats its argument as local time, so adjust by the UTC offset
  local timestamp = os.time({
    year = tonumber(year),
    month = tonumber(month),
    day = tonumber(day),
    hour = tonumber(hour),
    min = tonumber(min),
    sec = tonumber(sec),
  }) + _utc_offset

  local now = os.time()
  local diff = now - timestamp

  if diff < 60 then
    return string.format("%ds ago", diff)
  elseif diff < 3600 then
    return string.format("%dm ago", math.floor(diff / 60))
  elseif diff < 86400 then
    return string.format("%dh ago", math.floor(diff / 3600))
  else
    return string.format("%dd ago", math.floor(diff / 86400))
  end
end

---Format millisecond Unix timestamp as relative time
---@param ms number|nil Unix timestamp in milliseconds (epoch)
---@return string
function M.format_relative_time_ms(ms)
  if not ms then
    return ""
  end

  local now = os.time()
  local diff = now - math.floor(ms / 1000)
  if diff < 0 then
    diff = 0
  end

  if diff < 60 then
    return string.format("%ds", diff)
  elseif diff < 3600 then
    return string.format("%dm", math.floor(diff / 60))
  elseif diff < 86400 then
    return string.format("%dh", math.floor(diff / 3600))
  else
    return string.format("%dd", math.floor(diff / 86400))
  end
end

---@class CodeCompanion.Amp.ThreadNode
---@field thread CodeCompanion.Amp.Thread
---@field children CodeCompanion.Amp.ThreadNode[]

---Group a flat list of threads into trees based on handoff relationships.
---Threads without relationships or whose parent is not in the list become roots.
---@param threads CodeCompanion.Amp.Thread[]
---@return CodeCompanion.Amp.ThreadNode[]
function M.group_threads_by_handoff(threads)
  local nodes_by_id = {}
  for _, t in ipairs(threads) do
    nodes_by_id[t.id] = { thread = t, children = {} }
  end

  local has_parent = {}
  for _, t in ipairs(threads) do
    for _, rel in ipairs(t.relationships) do
      if rel.type == "handoff" and rel.role == "child" and nodes_by_id[rel.threadID] then
        if not has_parent[t.id] then
          has_parent[t.id] = true
          table.insert(nodes_by_id[rel.threadID].children, nodes_by_id[t.id])
        end
      end
    end
  end

  local sort_by_created
  sort_by_created = function(node_list)
    table.sort(node_list, function(a, b)
      return (a.thread._created_ms or 0) > (b.thread._created_ms or 0)
    end)
    for _, node in ipairs(node_list) do
      sort_by_created(node.children)
    end
  end

  local roots = {}
  for _, t in ipairs(threads) do
    if not has_parent[t.id] then
      table.insert(roots, nodes_by_id[t.id])
    end
  end

  sort_by_created(roots)

  return roots
end

---@class CodeCompanion.Amp.ThreadEntry
---@field thread CodeCompanion.Amp.Thread
---@field display string Formatted display string with tree lines and age

---Flatten thread trees into a display list with ASCII tree lines.
---@param args { roots: CodeCompanion.Amp.ThreadNode[], current_thread_id?: string }
---@return CodeCompanion.Amp.ThreadEntry[]
function M.flatten_thread_trees(args)
  local roots = args.roots
  local current_thread_id = args.current_thread_id
  local entries = {}
  local visiting = {}

  local function walk(node, prefix, is_last, depth)
    if visiting[node.thread.id] then
      return
    end
    visiting[node.thread.id] = true

    local marker = (node.thread.id == current_thread_id) and "* " or ""
    local branch = ""
    if depth > 0 then
      branch = is_last and "└─ " or "├─ "
    end

    local age = M.format_relative_time_ms(node.thread._mtime * 1000)
    local display = string.format(
      "%s%s%s%s (%d msgs) %s",
      marker,
      prefix,
      branch,
      node.thread.title:sub(1, 50),
      node.thread.messages,
      age
    )
    table.insert(entries, { thread = node.thread, display = display })

    local child_prefix = prefix
    if depth > 0 then
      child_prefix = prefix .. (is_last and "   " or "│  ")
    end

    for i, child in ipairs(node.children) do
      local last = (i == #node.children)
      walk(child, child_prefix, last, depth + 1)
    end

    visiting[node.thread.id] = nil
  end

  for _, root in ipairs(roots) do
    walk(root, "", true, 0)
  end

  return entries
end

---List threads from Amp's local thread storage
---@param opts? { workspace_only?: boolean, cwd?: string, limit?: number, callback?: fun(threads: CodeCompanion.Amp.Thread[], err?: string) }
---@return CodeCompanion.Amp.Thread[]|nil
function M.list_local(opts)
  opts = opts or {}
  local cwd = opts.cwd or uv.cwd()
  local limit = opts.limit or 50
  local dir = amp_threads_dir()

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
        local path = dir .. "/" .. name
        local st = uv.fs_stat(path)
        if st and st.type == "file" then
          table.insert(files, { path = path, stat = st })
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

---Read the handoff information from a child thread's JSON file.
---Returns the handoff context (parent thread reference + bullet summary) and
---the goal text as separate strings.  Returns nil when the thread is not a
---handoff child or its JSON file cannot be read.
---@param args { thread_id: string }
---@return { context: string, goal: string, parent_thread_id: string }|nil
function M.read_handoff_info(args)
  local dir = amp_threads_dir()
  local path = dir .. "/" .. args.thread_id .. ".json"

  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return nil
  end

  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local data = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  if not data then
    return nil
  end

  local ok, obj = pcall(vim.json.decode, data)
  if not ok or type(obj) ~= "table" then
    return nil
  end

  -- Find the child handoff relationship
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

  -- Extract the first user message text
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

  -- The goal (relationship comment) is the last paragraph.
  -- Split the text to separate context from goal.
  local goal = child_rel.comment or ""
  local context_text = full_text

  if goal ~= "" then
    -- Find the goal at the end and remove it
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

---Build a map from toolUseID to tool_result run data across all messages.
---@param raw_messages table[] The raw messages array from the thread JSON
---@return table<string, table> Map of tool_use id → { status, result, error }
local function build_tool_result_map(raw_messages)
  local results = {}
  for _, msg in ipairs(raw_messages) do
    if msg.role == "user" and type(msg.content) == "table" then
      for _, block in ipairs(msg.content) do
        if type(block) == "table" and block.type == "tool_result" and block.toolUseID then
          results[block.toolUseID] = block.run or {}
        end
      end
    end
  end
  return results
end

---@class CodeCompanion.Amp.DisplayMessage
---@field role string "user" or "llm"
---@field content string Text content for the message
---@field type string "text", "reasoning", or "tool"
---@field tool_name? string Tool name (for type="tool")
---@field tool_input? table Tool input arguments (for type="tool")
---@field tool_result_content? any Tool result content (for type="tool")
---@field tool_is_error? boolean Whether the tool errored (for type="tool")

---Read a thread's messages from its local JSON file and convert to a sequence
---of display messages suitable for replay via the chat builder.
---Each entry has a type field indicating how it should be rendered:
---  "text" — standard user or assistant text
---  "reasoning" — thinking block (rendered with ### Reasoning header)
---  "tool" — tool_use summary with result content
---@param args { thread_id: string }
---@return CodeCompanion.Amp.DisplayMessage[]|nil
function M.read_display_messages(args)
  local dir = amp_threads_dir()
  local path = dir .. "/" .. args.thread_id .. ".json"

  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    log:debug("[amp::threads::read_display_messages] Thread file not found: %s", path)
    return nil
  end

  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local data = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  if not data then
    return nil
  end

  local ok, obj = pcall(vim.json.decode, data)
  if not ok or type(obj) ~= "table" then
    return nil
  end

  local raw_messages = obj.messages
  if type(raw_messages) ~= "table" or #raw_messages == 0 then
    return nil
  end

  local tool_results = build_tool_result_map(raw_messages)

  local last_usage = nil
  for i = #raw_messages, 1, -1 do
    local msg = raw_messages[i]
    if msg.role == "assistant" and type(msg.usage) == "table" then
      last_usage = msg.usage
      break
    end
  end

  local display_messages = {}
  for _, msg in ipairs(raw_messages) do
    local role = msg.role
    if role == "assistant" then
      local content_blocks = msg.content
      if type(content_blocks) == "table" then
        for _, block in ipairs(content_blocks) do
          if type(block) == "table" then
            if block.type == "thinking" and type(block.thinking) == "string" and block.thinking ~= "" then
              table.insert(display_messages, {
                role = "llm",
                content = block.thinking,
                type = "reasoning",
              })
            elseif block.type == "text" and type(block.text) == "string" and block.text ~= "" then
              table.insert(display_messages, {
                role = "llm",
                content = block.text,
                type = "text",
              })
            elseif block.type == "tool_use" then
              local tool_id = block.id or ""
              local run = tool_results[tool_id] or {}
              local is_error = run.status == "error"
              local result_content = nil
              if is_error and run.error then
                result_content = type(run.error) == "table" and run.error.message or tostring(run.error)
              elseif run.result then
                result_content = run.result
              end
              table.insert(display_messages, {
                role = "llm",
                content = "",
                type = "tool",
                tool_name = block.name or "unknown",
                tool_input = block.input or {},
                tool_result_content = result_content,
                tool_is_error = is_error,
              })
            end
          end
        end
      elseif type(content_blocks) == "string" and content_blocks ~= "" then
        table.insert(display_messages, {
          role = "llm",
          content = content_blocks,
          type = "text",
        })
      end
    elseif role == "user" then
      local content_blocks = msg.content
      if type(content_blocks) == "table" then
        local texts = {}
        for _, block in ipairs(content_blocks) do
          if type(block) == "table" and block.type == "text" and type(block.text) == "string" and block.text ~= "" then
            table.insert(texts, block.text)
          end
        end
        if #texts > 0 then
          table.insert(display_messages, {
            role = "user",
            content = table.concat(texts, "\n\n"),
            type = "text",
          })
        end
      elseif type(content_blocks) == "string" and content_blocks ~= "" then
        table.insert(display_messages, {
          role = "user",
          content = content_blocks,
          type = "text",
        })
      end
    end
  end

  if #display_messages == 0 then
    return nil
  end

  return display_messages, last_usage
end

---Resolve any blocked-on-user tool results in a thread by rewriting them
---as error results. This allows Amp to resume the thread in stream-json
---mode — the model will see the tool errored and retry it, going through
---the delegate approval flow.
---@param args { thread_id: string }
---@return boolean modified True if the thread file was changed
function M.resolve_blocked_tool_calls(args)
  local dir = amp_threads_dir()
  local path = dir .. "/" .. args.thread_id .. ".json"

  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return false
  end

  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return false
  end
  local data = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  if not data then
    return false
  end

  local ok, obj = pcall(vim.json.decode, data)
  if not ok or type(obj) ~= "table" then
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
            block.run = {
              status = "error",
              error = { message = "Approval timed out" },
            }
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

  local wfd = uv.fs_open(path, "w", 438)
  if not wfd then
    log:error("[amp::threads::resolve_blocked_tool_calls] Failed to open thread file for writing")
    return false
  end
  uv.fs_write(wfd, encoded)
  uv.fs_close(wfd)

  -- Invalidate any cached data for this path
  _thread_cache[path] = nil

  log:info("[amp::threads::resolve_blocked_tool_calls] Resolved blocked tool calls in thread %s", args.thread_id)
  return true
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
