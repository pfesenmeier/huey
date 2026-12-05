# Changelog

## Unreleased

### huey.projects

- New commands, so projects and workspaces can be managed without
  `huey.explorer`: `:HueyProjectRemove`, `:HueyProjectAddWorkspace[!]`,
  `:HueyProjectRemoveWorkspace` and `:HueyProjectVcs`.

### huey.presentation

- New module: a folder of Markdown files as slides in a floating window,
  moved through with `h`/`l` or the arrow keys.
- Slides can start with front matter, which is not shown. `center: true`
  centers a slide; the `center` option sets the default.

### Claude Code plugin

- New: the `nvim-run` and `nvim-state` skills, moved out of a personal
  config, as the plugin `huey` in `claude/`. The repo is its marketplace:
  `claude plugin install huey@huey`.

### huey.agents

- New module: the agent half of `huey.projects`, split out so that
  `huey.projects` only manages workspaces and their servers. Moved from
  `huey.projects`:
  - `agents()` is now `list()`, `add_agent()` is `add()`, `remove_agent()`
    is `remove()` and `open_agent()` is `open()`.
  - The `agent_cmd` option: set it with
    `require('huey.agents').setup({ agent_cmd = ... })`. It works without
    setup, with Claude Code as the agent.
- Works without `huey.projects`: it addresses servers by their address, not
  by project and workspace. It lists the servers of `huey.projects` when that
  is set up, this nvim otherwise, or those the new `servers` option gives.
  - `list(on_done)` takes no project. Each agent carries its `server`
    (`addr`, `label`, and from `huey.projects` `project` and `workspace`)
    instead of `project` and `workspace`.
  - `add(addr, prompt)` starts an agent in the server at `addr`, or this
    nvim when nil. It no longer starts a server: use
    `HueyProjects.ensure(project, ws)` for the address.
  - `remove(agent)` and `open(agent)` take an agent from `list()`.

### huey.projects

- New `run(name, ws, code, args, on_done)` runs Lua in a workspace's server,
  in process when that is this nvim; with `on_done` it doesn't block.
- `connect()` does nothing more when the server is this nvim.
- `servers()` gives each server's `addr` and `label` too.
- Workspaces are git worktrees in a git repo, as well as jj workspaces in a
  jj repo. jj is tried first, so a colocated repo uses jj.
- Any agent, not just Claude Code, one at a time: `agent_cmd` can be a
  function from the prompt to a command, for agents that take it after a
  flag, like OpenCode's `--prompt`. Agent rows carry the `app` that reports,
  and show the `title` an agent reports through OSC 7501 before its terminal
  title.
- `open_jjui()` is now `open_vcs_ui()`: jjui for jj, lazygit for git. It
  warns on a project in no repo, or when the program isn't installed.
- Commands are renamed `:HueyProjectAdd`, `:HueyProjectConnect`,
  `:HueyProjectStop` and `:HueyProjectQuit`. `:ProjectBots` is removed.
- Removed the `pinned` option: add projects with `:HueyProjectAdd`, or point
  `store` at a file you keep.
- Smaller API in the style of mini.nvim:
  - `current()` returns `{ index, name, path, workspace }`, replacing
    `current_index()`, `current_name()`, `current_workspace()` and
    `current_label()`.
  - `list()` returns `{ name, path }[]`, replacing `names()` and `paths()`.
  - `agents(name, on_done)` asks every workspace at once; with `on_done` it
    doesn't block. It replaces `collect()`, `targets()`, `all_agents()` and
    `all_agents_async()`.
  - `open_agent()` replaces the agent picker; `pick_bots()` and `bot_items()`
    are removed.
- Errors say what to do next.
- Dropped the Windows code paths; Windows is not supported.
- Expose the merged config as `HueyProjects.config`, and create the global
  `HueyProjects` on setup.

### huey.term

- `is_bot()` is now `is_agent()`.

### huey.termlink

- Its buffer-local mappings never replace one you made, and an empty key
  turns one off.

### huey.explorer

- The workspaces pane and `J` work in git repos, through git worktrees and
  lazygit.

- Add `setup()`, which creates the global `HueyExplorer`.

### huey.term

- Fix an error when a terminal exits or is wiped, left over from the hub's
  removal.

### huey.termlink

- Expose the merged config as `HueyTermLink.config`; `setup()` takes it as
  `config`.

## 2026-12-05

First release, moved out of a personal Neovim config.

- Modules: `huey.projects`, `huey.explorer`, `huey.term`, `huey.termlink`.
- The pickers of `huey.projects` fall back to `vim.ui.select()` without
  mini.pick.
- Removed: the hub and `huey` command line tool, so Windows is not supported;
  `huey.prs` and `huey.jj`; `HueyProjects.workspace_bracketed()`.
