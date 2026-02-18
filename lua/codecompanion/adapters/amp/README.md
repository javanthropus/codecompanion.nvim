# Amp Adapter for CodeCompanion.nvim

The Amp adapter integrates [Amp](https://ampcode.com) CLI with CodeCompanion.nvim, providing access to Amp's agentic coding capabilities.

## Features

- **Multi-turn conversations**: Single Amp process per conversation with context preservation
- **Thread management**: List and switch between Amp threads via `/thread` command
- **Thread history restoration**: When switching threads, previous messages, tool calls, and diffs are replayed into the chat buffer
- **Automatic handoff**: When context limit is reached, automatically creates a new thread with context
- **Tool result output**: Bash output, Grep matches, and edit diffs are rendered inline with truncation and folding
- **Command approval**: Tool calls requiring approval trigger a non-blocking floating window (Allow / Session / Reject)
- **Token usage display**: Shows context usage as "X% of Y" after each response, with agent mode indicator
- **Agent mode**: Set and display the Amp agent mode (`smart`, `rush`, `deep`, `free`)

## Configuration

### Basic Setup

```lua
require("codecompanion").setup({
  adapters = {
    amp = {
      amp = "amp",
    },
  },
  interactions = {
    chat = {
      adapter = "amp",
    },
  },
})
```

### Adapter Options

The Amp adapter accepts the following options via `opts`:

| Option | Default | Description |
|--------|---------|-------------|
| `vision` | `true` | Enable image/vision support |
| `allow_resume_other_user_threads` | `false` | Allow resuming threads created in different contexts (e.g., CLI vs plugin) |
| `approve_commands` | `true` | Show a non-blocking floating window for tool calls that require approval |
| `tool_output_max_lines` | `200` | Maximum lines to display from tool output (Bash, Grep, etc.) |
| `tool_output_tail_lines` | `15` | Number of trailing lines visible outside the fold |
| `mode` | `nil` | Agent mode: `"smart"`, `"rush"`, `"deep"`, or `"free"` (`nil` = Amp default) |
| `show_mode` | `true` | Display the current agent mode in the token count area |

```lua
require("codecompanion").setup({
  adapters = {
    amp = {
      amp = function()
        return require("codecompanion.adapters.amp").extend("amp", {
          opts = {
            approve_commands = true,
            tool_output_max_lines = 200,
            tool_output_tail_lines = 15,
            mode = nil,       -- "smart", "rush", "deep", "free", or nil for Amp default
            show_mode = true, -- show agent mode in token count area
          },
        })
      end,
    },
  },
})
```

### Command Variants

The adapter provides two command variants:

- **`default`** — Runs Amp with delegate approval for tool calls. When Amp needs to execute a tool that requires permission, a non-blocking floating window appears with three choices: Allow, Session, or Reject. "Session" remembers the exact command or file path so it won't prompt again. To clear all session approvals, call:

    ```lua
    require("codecompanion.amp.approvals").reset()
    ```

- **`dangerously_allow_all`** — Bypasses all permission checks. Use with caution.

To use the dangerous variant:

```lua
require("codecompanion").setup({
  adapters = {
    amp = {
      amp = function()
        return require("codecompanion.adapters.amp").extend("amp", {
          commands = {
            selected = {
              "amp", "--execute", "--stream-json",
              "--stream-json-input", "--stream-json-thinking",
              "--dangerously-allow-all",
            },
          },
        })
      end,
    },
  },
})
```

### Token Usage Display

By default, Amp shows context usage as "X% of Y" (e.g., "(11% of 168K)") after each response.

#### Disable Token Display

```lua
require("codecompanion").setup({
  display = {
    chat = {
      show_token_count = false,
    },
  },
})
```

#### Custom Token Display

You can customize the display by providing your own `token_count` function. The Amp handler stores detailed usage data that you can access:

```lua
require("codecompanion").setup({
  display = {
    chat = {
      show_token_count = true,
      token_count = function(tokens, adapter, bufnr)
        if adapter and adapter.type == "amp" then
          -- Access detailed Amp usage data
          local chat = require("codecompanion").buf_get_chat(bufnr)
          if chat and chat.ui and chat.ui.amp_usage then
            local usage = chat.ui.amp_usage
            -- Available fields:
            --   usage.input_tokens
            --   usage.output_tokens
            --   usage.max_tokens
            --   usage.cache_creation_input_tokens
            --   usage.cache_read_input_tokens
            --   usage.service_tier

            -- Example: Show input/output breakdown
            return string.format(" (in: %d, out: %d)",
              usage.input_tokens or 0,
              usage.output_tokens or 0)
          end
        end
        -- Default for other adapters
        return " (" .. tokens .. " tokens)"
      end,
    },
  },
})
```

#### Example: Detailed Token Display

```lua
token_count = function(tokens, adapter, bufnr)
  if adapter and adapter.type == "amp" then
    local chat = require("codecompanion").buf_get_chat(bufnr)
    if chat and chat.ui and chat.ui.amp_usage then
      local u = chat.ui.amp_usage
      local total = (u.input_tokens or 0) +
                    (u.cache_creation_input_tokens or 0) +
                    (u.cache_read_input_tokens or 0)
      local pct = u.max_tokens and math.floor(total / u.max_tokens * 100) or 0
      local max_k = u.max_tokens and math.floor(u.max_tokens / 1000) or 0
      return string.format(" (%d%% of %dK | out: %d)",
        pct, max_k, u.output_tokens or 0)
    end
  end
  return " (" .. tokens .. " tokens)"
end,
```

## Slash Commands

The following slash commands are automatically available when using the Amp adapter. They are only shown and enabled in chat buffers connected to Amp.

### `/thread` - Project Threads

Lists threads associated with the current project (workspace directory) and allows switching between them. Threads are displayed in a tree structure grouped by handoff relationships, sorted from newest to oldest, with age shown at the end of each line. The current thread is marked with `*`.

1. Type `/thread` in the chat buffer
2. A picker appears with project threads displayed as a tree:

    ```
    * Fix auth middleware (12 msgs) 5m
    ├─ Add JWT validation (8 msgs) 3m
    │  └─ Update token refresh logic (5 msgs) 1m
    └─ Add rate limiting (3 msgs) 2m
    Refactor database layer (6 msgs) 1d
    ```

3. Select a thread to switch to
4. Confirm the switch (this disconnects from the current thread)

### `/thread-all` - All Threads

Same as `/thread` but lists threads across all projects, not just the current workspace. Use this when you need to find or switch to a thread from a different project.

### `/thread-new` - New Thread

Starts a fresh Amp thread with no prior context. Use this when you want a clean slate rather than continuing an existing conversation.

1. Type `/thread-new` in the chat buffer
2. Confirm that you want to start a new thread (this disconnects from the current thread)

### `/handoff` - Thread Handoff

Creates a new thread that inherits context from the current thread. Use this to manually split a long conversation into a focused continuation, or when you want to branch off on a subtask. Amp also performs automatic handoffs when the context limit is reached.

1. Type `/handoff` in the chat buffer
2. Enter a goal describing what the new thread should focus on
3. A new thread is created and you are automatically switched to it

The handoff relationship is tracked and displayed as a tree in `/thread` and `/thread-all` listings.

## Tool Result Output Handling

When Amp executes tools, the results are rendered inline in the chat buffer. Each tool call is displayed as a summary line with a status icon (`⏳` in progress, `✓` completed, `✗` error) followed by the tool name and relevant details.

### Supported Tool Formats

- **Bash**: Shows the command being run. On completion, the command output is displayed in a fenced code block. Output is truncated to `tool_output_max_lines` (default: 200) with a notice showing how many lines were omitted.
- **Grep**: Shows the search pattern. On completion, matching lines are displayed in a fenced code block, also subject to `tool_output_max_lines` truncation.
- **edit_file / undo_edit**: Shows the file path. On completion, the diff is rendered inline.
- **create_file**: Shows the file path.
- **Other tools**: Shows the tool name and a truncated preview of the result content.

### Folds

When a completed tool produces multiline output (diffs, Bash output, Grep results), the leading lines are automatically folded so only the last `tool_output_tail_lines` (default: 15) remain visible. This keeps the chat buffer readable while preserving full output that can be expanded with Neovim's fold commands (`zo` to open, `zc` to close).

Fold behavior is controlled by two adapter options:

- `tool_output_max_lines` — Truncates output before display. Lines beyond this limit are replaced with a `... (N lines truncated)` notice.
- `tool_output_tail_lines` — Determines how many trailing lines remain visible outside the fold. Set to `0` to fold all output.

## Thread Switching

When you switch to a different thread via `/thread`, `/thread-all`, or `/thread-new`, the chat buffer is cleared and the selected thread's history is restored. The restoration process replays all messages from the thread's local JSON file:

- **User messages** are rendered as normal user chat entries
- **Assistant text** is rendered as LLM responses
- **Reasoning/thinking blocks** are rendered as reasoning messages
- **Tool calls** are rendered with their results — diffs, Bash output, and Grep matches are displayed and folded the same way as during live operation

After restoration, the cursor scrolls to the end of the buffer so you can continue the conversation from where it left off.

## Thread Resumption

To resume an existing thread programmatically:

```lua
local Connection = require("codecompanion.amp")
local connection = Connection.new({
  adapter = adapter,
  continue_thread_id = "T-xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx",
})
connection:connect_and_initialize()
```

## API

### Connection Methods

- `connection:get_thread_id()` — Get current thread ID
- `connection:switch_thread(thread_id, callback)` — Switch to a different thread
- `connection:is_connected()` — Check if the connection is alive
- `connection:disconnect()` — Disconnect from the Amp process
- `connection:connect_and_initialize()` — Start or restart the connection

### Thread Utilities

Thread listing and handoff are available via `require("codecompanion.amp.threads")`:

- `threads.list_local(opts)` — List threads from local storage. Options: `workspace_only` (boolean), `limit` (number), `callback` (function)
- `threads.handoff(args)` — Create a handoff from an existing thread. Args: `thread_id`, `goal`, `callback`
- `threads.read_display_messages(args)` — Read a thread's messages for replay. Args: `thread_id`

### Events

- `ChatAmpThreadChanged` - Fired when switching threads via `/thread` or `/thread-all`
  - `old_thread_id`: Previous thread ID
  - `new_thread_id`: New thread ID
- `ChatAmpThreadNew` - Fired when starting a new thread via `/thread-new`
  - `old_thread_id`: Previous thread ID
  - `new_thread_id`: New thread ID
- `ChatAmpThreadHandoff` - Fired when handing off via `/handoff`
  - `old_thread_id`: Previous thread ID
  - `new_thread_id`: New thread ID
  - `goal`: The handoff goal text
