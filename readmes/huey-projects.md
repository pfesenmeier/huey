# huey.projects

### One nvim server per workspace

See more details in [Features](#features) and [Documentation](../doc/huey-projects.txt).

---

⦿ This is a part of [huey](https://github.com/pfesenmeier/huey). See its
page for installation, dependencies and common design principles.

---

## Features

- A list of projects: folders you work in, each with a name, added with
  `:HueyProjectAdd` to a JSON file every nvim shares.
- One headless nvim server per workspace of each project, started on
  demand and listening on `<server_dir>/<project>/<workspace>.sock`.
  Workspaces are jj workspaces in a jj repo and git worktrees in any other
  git repo. The project's own folder is its `default` workspace, so a folder
  in no repo has just that one.
- Moves your UI between servers with the built-in `:connect` rather than
  `:cd`, so every workspace keeps its own buffers, windows and terminals.
- Creates and removes workspaces outside the repo, in
  `<workspace_dir>/<project>/<workspace>`.
- Starts, lists, opens and stops agents in
  any server over RPC. [huey.explorer](huey-explorer.md) is built on this.
- Pickers for workspaces and folders to add. They use
  [mini.pick](https://github.com/nvim-mini/mini.pick) when it is set up, and
  `vim.ui.select()` otherwise.

## Commands

| Command | Action |
| --- | --- |
| `:HueyProjectAdd [dir]` | Add `dir` as a project, or pick a folder under home |
| `:HueyProjectConnect <workspace>` | Move your UI to a workspace, starting its nvim if needed |
| `:HueyProjectStop <workspace>` | Stop a workspace's nvim, or every one of a project |
| `:HueyProjectQuit` | Stop this workspace's nvim and move to the next running one |

Name a workspace `<project>/<workspace>` (`app/login`), or just `<project>`
for its `default` one.

## Agents

One agent at a time, set by `agent_cmd`: Claude Code by default, or any
other program. Give a command the prompt is appended to, or a function from
the prompt to a command:

```lua
-- Codex: the prompt is its last argument
require('huey.projects').setup({ agent_cmd = { 'codex' } })

-- OpenCode: the prompt goes after a flag
require('huey.projects').setup({
  agent_cmd = function(prompt) return { 'opencode', '--prompt', prompt } end,
})
```

Every agent is listed, with its state when it reports one through the agent
status protocol (OSC 7501, see [huey.term](huey-term.md#protocol)). The `title` it reports is what the
explorer shows it working on.

## Workspaces: jj or git

A project's workspaces are jj workspaces when its folder is in a jj repo,
and git worktrees when it is in any other git repo. A colocated jj repo,
which is also a git repo, uses jj.

| | jj | git |
| --- | --- | --- |
| `default` | the project folder | the main worktree |
| Name | the workspace name | the worktree folder's name |
| Create `name` | `jj workspace add`, on the parent of the project's working copy | `git worktree add` on branch `name` (spaces become `-`), from `HEAD` unless the branch exists |
| Remove | `jj workspace forget`; the commit stays | `git worktree remove`; the branch stays, and a worktree with uncommitted changes is refused |
| `J` in the explorer | `jjui` | `lazygit` |

## Installation

Part of [huey](https://github.com/pfesenmeier/huey); install that.

Optional: `jj` or `git` for workspaces, `fd` to list folders when adding a
project, mini.pick for richer pickers, `jjui` or `lazygit` for `J` in the
explorer, and `huey.term` set up in your config for agent states.

## Setup

```lua
require('huey.projects').setup()
```

Then add projects with `:HueyProjectAdd`. To keep the list with your
dotfiles, point `store` at a file there.

It creates no mappings. Suggested ones:

```lua
local p = require('huey.projects')
vim.keymap.set('n', '<Leader>pa', p.pick_add, { desc = 'Add project' })
vim.keymap.set('n', '<Leader>fw', p.pick, { desc = 'Workspaces' })
vim.keymap.set('n', '<Leader>wq', p.quit, { desc = 'Quit workspace' })
```

## Default config

```lua
{
  -- JSON list of projects that `:HueyProjectAdd` appends to
  store = vim.fn.stdpath('data') .. '/projects.json',

  -- Where each workspace's nvim listens ($TMPDIR/nvim-projects-<user>
  -- without $XDG_RUNTIME_DIR)
  server_dir = vim.fn.stdpath('run') .. '/projects',

  -- Where new workspaces go
  workspace_dir = vim.fn.stdpath('data') .. '/workspaces',

  -- The agent: a command the prompt is appended to, or a function from the
  -- prompt to a command
  agent_cmd = { 'claude' },
}
```

## Similar plugins

- [rex](https://www.superlogical.com/rex/docs/installation)
- [herdr-core](https://github.com/herdrdev/herdr-core)
