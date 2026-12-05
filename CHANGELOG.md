# Changelog

## Unreleased

### huey.presentation

- New module: a folder of Markdown files as slides in a floating window,
  moved through with `h`/`l` or the arrow keys.

### huey.projects

- Expose the merged config as `HueyProjects.config`, and create the global
  `HueyProjects` on setup.

### huey.explorer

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
