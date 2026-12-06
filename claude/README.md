# huey for Claude Code

### Skills for Claude Code running inside Neovim

A [Claude Code plugin](https://code.claude.com/docs/en/plugins) with two
skills for when Claude Code runs in one of Neovim's terminal buffers. Both
reach that Neovim through `$NVIM`, which Neovim sets in its terminals.

---

⦿ This is a part of [huey](https://github.com/pfesenmeier/huey.nvim). The plugin
is independent of huey's Neovim modules: it works with any Neovim 0.10 or
later. With `huey.term` set up, `nvim-run` shows a run's state in the tabline.

---

## Skills

### `/huey:nvim-run`

Runs a test, build or long-running process (dev server, watcher) in a new
terminal buffer of your Neovim, so you can watch it live, and streams its
output back to Claude without colours or progress-bar redraws.

- No split opens and focus stays where it is. The buffer is listed for you to
  open; a window showing the previous run shows the new one instead.
- The exit code is the command's own, and the last line is
  `[nvim-run] exit N`. The buffer closes when the run ends, unless you have it
  open.
- A run that stops on a line with no newline for 30 seconds is taken to be a
  prompt and stopped with exit 124, unless you are looking at it.
  `NVIM_RUN_INPUT_TIMEOUT=<seconds>` changes the wait; `0` turns it off.
- Interrupting Claude stops the process in Neovim too.
- Outside Neovim it runs the command directly, so it is always safe to call.

### `/huey:nvim-state`

Reads the live state of your Neovim, for requests that refer to the editor
rather than a path: "the errors in my editor", "this file", "my selection",
"the quickfix list". It only reads.

| Command | Prints |
| --- | --- |
| `summary` (default) | cwd, the buffer you were in with its cursor line, the last selection, diagnostic counts, windows, tabs, listed buffers, quickfix size |
| `diagnostics [buf\|all]` | diagnostics as `path:line:col  SEVERITY  message  (source)` |
| `selection` | the last visual selection, with line numbers |
| `lines [buf] [first] [last]` | buffer lines as Neovim holds them, unsaved edits included |
| `quickfix` | the current quickfix list |

"The buffer you were in" is the window before Claude's terminal
(`wincmd p`), since Claude's terminal is current while you type to it.

## Installation

```sh
claude plugin marketplace add pfesenmeier/huey.nvim
claude plugin install huey@huey
```

Or inside Claude Code: `/plugin marketplace add pfesenmeier/huey.nvim`, then
`/plugin install huey@huey`.

To install it from your settings, so every machine with your dotfiles gets
it, add to `~/.claude/settings.json`:

```json
{
  "extraKnownMarketplaces": {
    "huey": { "source": { "source": "github", "repo": "pfesenmeier/huey.nvim" } }
  },
  "enabledPlugins": {
    "huey@huey": true
  }
}
```

Requirements: Neovim 0.10 or later on `PATH` (the scripts run under
`nvim -l`), and Claude Code started from a Neovim terminal. Not supported on
Windows: the scripts start through a shebang.

## Permissions

`nvim-state` only reads, so its skill allows its own script without a prompt.

`nvim-run` runs whatever Claude asks it to, so it is not pre-approved: each
command gets the usual permission prompt. To allow some, add rules to your
settings. The `*` in front matches wherever the plugin is installed:

```json
{
  "permissions": {
    "allow": [
      "Bash(*/nvim-run npm test *)",
      "Bash(*/nvim-run cargo test *)"
    ]
  }
}
```

To have Claude prefer it over plain Bash, say so in your `CLAUDE.md`, e.g.
"When `$NVIM` is set, run tests, builds and long-running processes through
the `huey:nvim-run` skill."

## How it works

Each skill is a script run under `nvim -l` and a Lua file. The script
connects to `$NVIM` over msgpack-RPC and has that Neovim `dofile` the Lua
file, which does the work inside the editor. To tell which terminal is
Claude's, the script sends its own process and its ancestors; the Lua side
finds the terminal whose job is one of them.

`nvim-run` copies the job's output to a log file that the script streams to
stdout, and writes the exit code next to it when the job ends. A watchdog in
Neovim stops the job if the script goes away.
