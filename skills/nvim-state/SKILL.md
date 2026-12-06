---
name: nvim-state
description: Read the live state of the user's Neovim, which this agent session runs inside (via $NVIM). Use whenever the user refers to their editor rather than to a path - "errors in my editor", "this file", "the current buffer", "what I have open", "my selection", "the highlighted code", "line I'm on", "the quickfix list", "diagnostics", "what's on screen" - or when a file they mention may have unsaved edits.
allowed-tools: Bash("${CLAUDE_SKILL_DIR}/nvim-state" *)
argument-hint: "[summary | selection | diagnostics [buf|all] | lines [buf] [first] [last] | quickfix]"
---

This agent session runs in a terminal buffer inside the user's Neovim. `$NVIM` is that Neovim's socket, and the script `nvim-state`, in this skill's directory (the folder holding this file), queries it over RPC. It only reads; it never changes the editor.

```bash
<skill-dir>/nvim-state [command] [args]
```

If it says `$NVIM is not set`, this session is not inside Neovim. Tell the user and stop.

## Commands

| Command | Prints |
| --- | --- |
| `summary` (default) | cwd, the **focus** buffer with its cursor line, the last selection's range, diagnostic counts, the windows in the current tab, other tabs, listed buffers (most recent first), and the quickfix size |
| `diagnostics` | every diagnostic in the buffers shown in any window, as `path:line:col  SEVERITY  message  (source)` |
| `diagnostics all` / `diagnostics <buf>` | the same for every buffer, or one buffer number |
| `selection` | text of the last visual selection in the focus buffer, with line numbers |
| `lines [buf] [first] [last]` | buffer lines as Neovim holds them, with line numbers. Defaults to the focus buffer, whole file |
| `quickfix` | the current quickfix list |

## What "focus" means

While the user types to the agent, the current window is the agent's own terminal, so that is never the focus. The focus is the window they were in just before (`wincmd p`). If that is also a terminal, the focus is the most recently used file buffer. The summary marks the agent's terminal `[this agent]` and the focus window `[focus]`.

## Reading it right

- **Unsaved edits.** A buffer marked `modified` differs from the file on disk. Use `lines` for its contents instead of reading the file, and say so if it matters. Line numbers in `diagnostics` refer to the buffer, not the file on disk.
- **Selection is the last one, not a live one.** The user has left visual mode to type to the agent, so `selection` shows the most recent `'<`/`'>` marks. If the request doesn't seem to match the selection, it may be old. Ask.
- **Diagnostics come from whatever produced them** (LSP, linters). They can be stale until the buffer is re-checked. After you edit a file, the user's buffer may still show the old diagnostics until it reloads.
- Paths are relative to Neovim's cwd (or `~`), which can differ from this session's cwd. The summary's first line shows it.

## Typical flows

- "I'm seeing errors in my editor": run `diagnostics`, then read the code around each one (use `lines <buf> <first> <last>` if the buffer is modified, otherwise read the file) and explain or fix the errors.
- "Explain this" / "fix this" with no path: run `summary`. If a selection is listed, run `selection` and work on that. Otherwise use the focus buffer around its cursor line.
- "What do I have open?": `summary`.
