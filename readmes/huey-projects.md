# huey.projects

### One nvim server per workspace

See more details in [Features](#features) and [Documentation](../doc/huey-projects.txt).

---

⦿ This is a part of [huey](https://github.com/pfesenmeier/huey). See its
page for installation, dependencies and common design principles.

---

## Features

- A list of projects: folders you work in, each with a name. Pinned in the
  config, or added with `:ProjectAdd` to a JSON file every nvim shares.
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
- Pickers for workspaces, folders to add and agents. They use
  [mini.pick](https://github.com/nvim-mini/mini.pick) when it is set up, and
  `vim.ui.select()` otherwise.

## Commands

| Command | Action |
| --- | --- |
| `:ProjectAdd [dir]` | Add `dir` as a project, or pick a folder under home |
| `:ProjectConnect <label>` | Connect the UI to a workspace's server, starting it if needed |
| `:ProjectStop <label>` | Stop a workspace's server, or every server of a project |
| `:ProjectQuit` | Stop this server and land on the next running one |
| `:ProjectBots` | Pick an agent in any running server |

A label is the project name for its `default` workspace, and
`<project>/<workspace>` otherwise (`nvim/feature`).

## Agents

Any program can be an agent. List the ones to start in `agents`; a prompt
that starts with `@<name> ` picks one, and `agent` is used otherwise:

```lua
require('huey.projects').setup({
  agents = {
    codex = { 'codex' },
    aider = function(prompt) return { 'aider', '--message', prompt } end,
  },
  agent = 'claude',
})
```

`claude` stays in the list unless you replace it. Every agent is listed, with
its state when it reports one through the agent status protocol (OSC 7501,
see [huey.term](huey-term.md#protocol)). The `title` it reports is what the
explorer shows it working on.

## Workspaces: jj or git

A project's workspaces come from the first of `vcs` that finds a repo in its
folder: jj workspaces, then git worktrees. A colocated jj repo, which is also
a git repo, uses jj; set `vcs = { 'git' }` to use worktrees there instead.

| | jj | git |
| --- | --- | --- |
| `default` | the project folder | the main worktree |
| Name | the workspace name | the worktree folder's name |
| Create `name` | `jj workspace add`, on the parent of the project's working copy | `git worktree add` on branch `name` (spaces become `-`), from `HEAD` unless the branch exists |
| Remove | `jj workspace forget`; the commit stays | `git worktree remove`; the branch stays, and a worktree with uncommitted changes is refused |
| `J` in the explorer | `jjui` | `lazygit` |

## Installation

Part of [huey](https://github.com/pfesenmeier/huey); install that.

Optional: `jj` or `git` for workspaces, `fd` to list folders when adding a project,
mini.pick for richer pickers, and `huey.term` in every server for agent
states.

## Setup

```lua
require('huey.projects').setup({
  pinned = { { name = 'nvim', path = '~/nvim' } },
})
```

It creates no mappings. Suggested ones:

```lua
local p = require('huey.projects')
vim.keymap.set('n', '<Leader>pa', p.pick_add, { desc = 'Add project' })
vim.keymap.set('n', '<Leader>fw', p.pick, { desc = 'Workspaces' })
vim.keymap.set('n', '<Leader>fB', p.pick_bots, { desc = 'Agents' })
vim.keymap.set('n', '<Leader>wq', p.quit, { desc = 'Quit server' })
```

## Default config

```lua
{
  -- JSON list of projects that `:ProjectAdd` appends to
  store = vim.fn.stdpath('data') .. '/projects.json',

  -- Projects always listed first
  pinned = {},

  -- Where servers listen ($TMPDIR/nvim-projects-<user> without $XDG_RUNTIME_DIR)
  server_dir = vim.fn.stdpath('run') .. '/projects',

  -- Version control systems for workspaces, in order of preference
  vcs = { 'jj', 'git' },

  -- What the explorer's `J` runs, by version control system
  vcs_ui = { jj = 'jjui', git = 'lazygit' },

  -- Where new workspaces go
  workspace_dir = vim.fn.stdpath('data') .. '/workspaces',

  -- Programs that can be started as agents, by name: a command the prompt
  -- is appended to, or a function from the prompt to a command
  agents = { claude = { 'claude' } },

  -- Agent started when a prompt names none
  agent = 'claude',
}
```

## Similar plugins

- [rex](https://www.superlogical.com/rex/docs/installation)
- [herdr-core](https://github.com/herdrdev/herdr-core)
