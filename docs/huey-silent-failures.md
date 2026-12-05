# Huey: actions that should say why and do nothing

These are places where a user action hits something it can't do. Instead of
showing a message and stopping (`vim.notify(..., WARN)`), it does something
wrong or does nothing without saying why. Paths are relative to `neovim/`.
Line numbers are from 2026-11-30.

`<leader>ew` outside a project already shows "explorer: not in a project" and
stops. It is the model for these fixes.

## Does the wrong thing

1. **`<leader>ep`, then `<CR>` on the current project.**
   `lua/huey/explorer.lua:364`. It compares the line to `current_index()`, which
   checks the project but not the workspace. From `nvim/feature`, `<CR>` on
   `nvim` closes the explorer and doesn't go to `default`. Fix: check whether
   the target is this server (`is_current(name, 'default')`). If it is, say
   "already in nvim".

2. **`<leader>ep`, then `J` on a project that isn't a jj repo.**
   `lua/huey/explorer.lua:694`, `lua/huey/projects/init.lua:811`. It starts a
   server, opens a jjui that fails straight away, and connects to it. `l` on the
   same line already warns "not a jj repo". Fix: run the same check before
   closing.

3. **Opening an agent whose terminal or server is gone.** `<CR>` in the agent
   pane, or `<leader>fB`. `lua/huey/projects/init.lua:772`. The
   `vim.cmd.buffer(...)` chunk returns nothing, so a failure can't be detected,
   and `M.connect` runs anyway:
   - server stopped: starts a new empty server
   - buffer wiped: you land on whatever buffer the server was showing

   Fix: return `pcall(vim.cmd.buffer, ...)` from the chunk and check the
   server's status first. Say "that agent's terminal in X is gone" or "X is not
   running".

4. **`:ProjectAdd` with a path that doesn't exist or isn't a folder.**
   `lua/huey/projects/init.lua:367`. It saves the path and says "added". When a
   server starts later, its `cd` fails, so it probably runs in the wrong folder.
   Fix: check `isdirectory`. If it isn't one, say "not a directory: <path>".

5. **Terminal links from `ls`, `rg` and `eza`.** `lua/huey/termlink.lua:139`.
   They write links as `file://<hostname>/path`. Only an empty host or
   `localhost` counts as local, so these links go to `vim.ui.open` (`xdg-open`)
   instead of `:edit`. Fix: also treat `vim.uv.os_gethostname()` (any case) as
   local. For a real remote host, say "link points to another host".

6. **A link to a deleted file.** `lua/huey/termlink.lua:419`. `:edit` replaces
   the terminal with an empty `[New]` buffer. Fix: if `fs_stat` finds nothing,
   say "linked file no longer exists" and stay in the terminal. Native Windows
   `file:///C:/...` paths probably end up here too; `vim.uri_to_fname` handles
   them.

7. **`:Jj split`, `diffedit`, `resolve` and `-i` run in the wrong workspace.**
   `lua/huey/jj.lua:630`. Every other `:Jj` command runs in
   `H.command_cwd()`, the current buffer's jj workspace. These run
   `:terminal jj` in nvim's cwd. Fix: use
   `jobstart({ 'jj', ... }, { term = true, cwd = H.command_cwd() })`.

8. **`huey tui`, then `<Enter>`.** `lua/huey/hub/tui.lua:58`. If the buffer
   switch fails (the buffer was wiped, or `winfixbuf`), the error is thrown
   away. It connects anyway and the footer says "switched to". Fix: check the
   `pcall` result and put the error in the footer instead.

9. **`<leader>ea` lists every project's agents.** `lua/huey/explorer.lua:1228`.
   The README and the keymap comment say it lists the agents of the current
   project's workspaces. The header comment in `explorer.lua` matches the code.
   First decide which one is right.

## Does nothing, silently

10. **`<leader>jd`, `jD`, `ja`, `jA` or `jL` with no changes.**
    `lua/huey/jj.lua:583`. `show_stdout` returns early when the output is empty,
    so there is no split and no message. Fix: for an info command (diff, log,
    show and the like) with empty output, say "jj <cmd>: no output".

11. **`[w` or `]w` when there is nowhere else to go.**
    `lua/huey/projects/init.lua:1071`. This happens with only one workspace, or
    a count that wraps back to the start. Fix: say "X has no other workspace".

12. **Opening a URL link fails.** `lua/huey/termlink.lua:414`. The error from
    `vim.ui.open` is never read. Fix: show it, as nvim's built-in `gx` does.

13. **`l` on a stopped workspace.** `lua/huey/explorer.lua:923`. It opens a
    blank agent pane with no hint. This is on purpose (you type a prompt there)
    and documented, so it is low. Fix: a dim hint such as "no agents; type a
    prompt, then =".

## Empty picker, raw error, or jj's parser error

14. **`<leader>fm`, `fM`, `fa` and `fA` hide jj's errors.**
    `lua/huey/jj.lua:235`. `MiniPick.builtin.cli` drops stderr and ignores the
    exit code. A stale working copy, a bad revset, a locked repo or a path that
    matches nothing all give an empty picker. Fix: run `jj diff` with
    `vim.system` first. If it fails, show jj's error. If there are no hunks, say
    "no changes" and don't open the picker.

15. **`<leader>fM` and `fA` from a terminal, `jj://` or `minifiles://`
    buffer.** `lua/huey/jj.lua:189` leads to `H.workspace_root` at `:81`. It
    shows a Lua stack trace (`ENOENT ... (cwd): 'term://...'`). From a buffer
    with no name, `path` is the literal `%`, which gives an empty picker.
    `H.command_cwd` (`:479`) crashes the same way from a buffer whose folder
    doesn't exist yet. It also runs on every completion keystroke. Fix: if the
    buffer isn't a real file, say "current buffer is not a file". Have
    `workspace_root` return nil when its folder doesn't exist.

16. **`<leader>jD`, `jA` and `jL` from a buffer that isn't a file.**
    `lua/huey/jj.lua:468`. `%` becomes empty or a `term://` or `jj://` name, and
    jj fails with "Failed to parse fileset". Fix: say ":Jj: current buffer has
    no file for %" and don't run jj.

## Low priority

- **`<leader>ew` in a current project that isn't a jj repo.**
  `lua/huey/explorer.lua:1241`. It warns but leaves the project pane open. Fix:
  check `projects.workspaces()` before opening anything.
- **Picking the workspace you're already in.** `<leader>fw` or
  `:ProjectConnect`, `lua/huey/projects/init.lua:288`. It `:connect`s to its own
  server. Fix: say "already in X". This also covers #1.
- **`<CR>` on the current workspace in the workspace pane.**
  `lua/huey/explorer.lua:681`. It closes the explorer without a message.
- **`:Jj` remembers "not a workspace" for the whole session.**
  `lua/huey/jj.lua:481`. A folder where you ran `jj git init` afterwards keeps
  using nvim's cwd. Fix: don't cache misses.
- **`:ProjectStop <typo>`** says "is not running" when the project doesn't
  exist.
- **`new_scratch_buffer_with_ft`** treats an empty answer as "unknown ft: "
  when it should be a cancel.

## Separate bug

- **`]p` is broken.** `plugin/20_keymaps.lua:20` has `ee` where it should have
  `exe`, so it fails with E492 every time.

## Checked and left alone

- `current_name()` falls back to the cwd folder name. It is only displayed,
  never acted on.
- `Explorer.open` puts the cursor on line 1 outside a project. The list is
  still useful.
- `<CR>`, `l` and `J` on an edited line do nothing. That is the 'mini.files'
  convention.
- `M.quit` from an nvim that isn't a project goes to the first running server,
  or runs `qa`. This is documented.
- `<leader>fB` with no agents opens an empty picker. It refreshes every second.
- `pick_hunks` falls back to git outside a jj workspace. This is documented and
  already warns.
- `:Jj` outside any repo: jj's own "There is no jj repo" error is shown.
- Background work (`gen_diff_source`, `term.lua`, `hook.lua`,
  `hub/server.lua`) is silent on purpose.
- `visits.lua`, `delete_buf_swaps` and `hub/client.lua` already show a message
  on every failure.
