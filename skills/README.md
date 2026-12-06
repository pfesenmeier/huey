# huey skills

### Agent skills for coding agents running inside Neovim

Two [Agent Skills](https://agentskills.io) for when a coding agent (Claude
Code, OpenCode, Pi or any other that reads `SKILL.md` folders) runs in one of
Neovim's terminal buffers. Both reach that Neovim through `$NVIM`, which
Neovim sets in its terminals.

---

⦿ This is a part of [huey](https://github.com/pfesenmeier/huey.nvim). The
skills are independent of huey's Neovim modules: they work with any Neovim
0.10 or later. With `huey.term` set up, `nvim-run` shows a run's state in the
tabline.

---

## Skills

### `nvim-run`

Runs a test, build or long-running process (dev server, watcher) in a new
terminal buffer of your Neovim, so you can watch it live, and streams its
output back to the agent without colours or progress-bar redraws.

- No split opens and focus stays where it is. The buffer is listed for you to
  open; a window showing the previous run shows the new one instead.
- The exit code is the command's own, and the last line is
  `[nvim-run] exit N`. The buffer closes when the run ends, unless you have it
  open.
- A run that stops on a line with no newline for 30 seconds is taken to be a
  prompt and stopped with exit 124, unless you are looking at it.
  `NVIM_RUN_INPUT_TIMEOUT=<seconds>` changes the wait; `0` turns it off.
- Interrupting the agent stops the process in Neovim too.
- Outside Neovim it runs the command directly, so it is always safe to call.

### `nvim-state`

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

"The buffer you were in" is the window before the agent's terminal
(`wincmd p`), since the agent's terminal is current while you type to it.

## Installation

Paste the block in the [main README](../README.md#agent-skills) into your
agent, and it installs them. Or by hand: link (or copy) each folder here into
your agent's user-level skills folder.

| Agent | Skills folder |
| --- | --- |
| Claude Code | `~/.claude/skills/` |
| OpenCode | `~/.config/opencode/skills/` |
| Pi | `~/.pi/agent/skills/` |

```sh
# From the huey.nvim checkout your plugin manager made, e.g. for Claude Code:
ln -s "$PWD/skills/nvim-run" "$PWD/skills/nvim-state" ~/.claude/skills/
```

Linking to your plugin manager's copy keeps the skills in step with the
plugin when it updates.

Requirements: Neovim 0.10 or later on `PATH` (the scripts run under
`nvim -l`), and the agent started from a Neovim terminal. Not supported on
Windows: the scripts start through a shebang.

## Permissions

`nvim-state` only reads. In Claude Code its skill allows its own script
without a prompt; other agents ask as for any command.

`nvim-run` runs whatever the agent asks it to, so it is not pre-approved:
each command gets the usual permission prompt. To allow some in Claude Code,
add rules to your settings. The `*` in front matches wherever the skill is
installed:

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

To have the agent prefer it over plain shell commands, say so in your
`AGENTS.md` or `CLAUDE.md`, e.g. "When `$NVIM` is set, run tests, builds and
long-running processes through the `nvim-run` skill."

## How it works

Each skill is a script run under `nvim -l` and a Lua file. The script
connects to `$NVIM` over msgpack-RPC and has that Neovim `dofile` the Lua
file, which does the work inside the editor. To tell which terminal is the
agent's, the script sends its own process and its ancestors; the Lua side
finds the terminal whose job is one of them.

`nvim-run` copies the job's output to a log file that the script streams to
stdout, and writes the exit code next to it when the job ends. A watchdog in
Neovim stops the job if the script goes away.
