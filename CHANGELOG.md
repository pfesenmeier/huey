# Changelog

## Unreleased

### huey.presentation

- New module: a folder of Markdown files as slides in a floating window,
  moved through with `h`/`l` or the arrow keys.
- Slides can start with front matter, which is not shown. `center: true`
  centers a slide; the `center` option sets the default.

### Claude Code plugin

- New: the `nvim-run` and `nvim-state` skills, moved out of a personal
  config, as the plugin `huey` in `claude/`. The repo is its marketplace:
  `claude plugin install huey@huey`. See `docs/distributing-skills.md`.

### huey.projects

- Workspaces are git worktrees in a git repo, as well as jj workspaces in a
  jj repo. The new `vcs` option sets which are used and in what order.
- Any agent, not just Claude Code: `agent_cmd` is replaced by `agents`, a
  list of programs by name (a command, or a function from the prompt to
  one), and `agent`, the default. A prompt starting with `@<name> ` starts
  that agent. Agent rows carry `agent`, and show the `title` an agent reports
  through OSC 7501 before its terminal title.
- `open_jjui()` is now `open_vcs_ui()`: jjui for jj, lazygit for git, set
  with the new `vcs_ui` option. It warns on a project in no repo instead of
  starting a program that fails.

- Expose the merged config as `HueyProjects.config`, and create the global
  `HueyProjects` on setup.

### huey.explorer

- Start any agent in `agents` from the agents pane with `@<name> prompt`.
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
