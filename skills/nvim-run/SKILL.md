---
name: nvim-run
description: Run tests, builds and long-running processes (dev servers, watchers) in a terminal buffer of the user's Neovim, which this agent session runs inside ($NVIM), so the user can watch them live. Use instead of a plain shell command for `npm test`, `cargo test`, `dotnet test`, `make`, dev servers and similar, whenever $NVIM is set. Not for quick commands like rg, jj, ls or cat.
argument-hint: "<cmd> [args...]"
---

Runs a command in a new terminal buffer of the user's Neovim. No split is opened and focus is not taken: the buffer is only listed, for the user to open. If a window is showing the previous run, the new run replaces it there. Output is written to stdout as it arrives, with colours and progress-bar redraws removed. A foreground shell command returns it all when the command exits; a background one can be read while it runs (see below). The exit code is the command's own.

The script is `nvim-run` in this skill's directory, the folder holding this file:

```bash
<skill-dir>/nvim-run <cmd> [args...]
```

- The command is an argv list, not a shell string. For pipes, `&&`, redirects or globs, wrap it: `nvim-run bash -c 'dotnet build && dotnet test Foo.Tests'`.
- It runs in this shell's cwd and environment, with `PAGER=cat` and `GIT_PAGER=cat`.
- **Long-running processes** (dev servers, watchers) run in the background, if your harness can run a shell command in the background (in Claude Code, `run_in_background: true` on the Bash call). Output streams into the background task's output file, and stopping the task stops the process. Without background commands, redirect the output to a file and run it with `&`, keeping the PID to stop it with.
- **Tests and builds** run in the foreground. There is no need to watch them mid-run.

## Watching a background run

Read the background task's output file whenever needed. To be told when something happens, watch that file with a separate command. Do not wrap `nvim-run` itself in a watcher: when the watcher ends or times out, the process stops with it.

- **Wait for one signal** (server ready, or it died): a second background command that exits on the first match. Where the harness notifies when a background command ends, you get one notification.

  ```bash
  until rg -q 'Now listening on|error|\[nvim-run\] exit' <outfile>; do sleep 0.5; done
  ```

- **A notification for every match** (each rebuild of a watcher passing or failing), where the harness can watch a command's output (in Claude Code, the Monitor tool): tail the output file and filter it.

  ```bash
  tail -n0 -f <outfile> | rg --line-buffered 'Build succeeded|error|FAILED|\[nvim-run\] exit'
  ```

  Claude Code's Monitor times out after 30 minutes at most; start it again if the watch is still needed.

Always match failures and the `[nvim-run] exit` line as well as the success line. Otherwise a crash looks the same as still starting.
- **Without Neovim** (`$NVIM` unset, or this shell isn't in one of its terminals) it just runs the command directly. That makes it always safe to call.
- The last line of output is `[nvim-run] exit N`. The run's buffer is closed when it ends. If the user has it open in a window it is kept, the line reads `[nvim-run] exit N (nvim buffer B)`, and the buffer closes once they leave it or the next run replaces it.

## Caveats

- The command gets a real terminal, not a pipe, so interactive programs act interactive. Pass non-interactive flags (`--yes`, `--no-input`, `CI=1` where that only affects prompts).
- **Prompts are stopped.** If the run prints a line with no newline and then nothing for 30s, it is taken to be waiting for input: the run is stopped with exit 124 and a `[nvim-run] stopped: ... "<prompt>"` line. Rerun with a non-interactive flag, or ask the user. It is left running while the user has the run buffer open in the current window, so they can answer it. Set `NVIM_RUN_INPUT_TIMEOUT=<seconds>` to change the wait, or `0` to turn it off (for a watcher that sits quietly on an unfinished line).
- Interrupting the agent, a shell command timeout or stopping a background task stops the process in Neovim too.
- `nvim-run` itself is not pre-approved, so each command goes through the usual permission check. The user can allow some in their settings, e.g. in Claude Code `Bash(*/nvim-run npm test *)`.
- With the plex Neovim plugin's `plex.term` module set up, the run's state shows in the tabline. It is not listed among agents and does not notify.
