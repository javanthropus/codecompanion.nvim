--[[
===============================================================================
    File:       codecompanion/amp/threads/display.lua
    Author:     Jeremy Bopp
-------------------------------------------------------------------------------
    Description:
      Display formatting and tree layout for Amp threads.
      Provides relative time formatting and thread tree visualization.
===============================================================================
--]]

local M = {}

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

return M
