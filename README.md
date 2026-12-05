# huey

Run coding agents side by side, each in its own jj workspace or git
worktree, and keep track of all of them from one Neovim. Any agent works,
one kind at a time: Claude Code by default, or any other that reports its
status through
[OSC 7501](readmes/huey-term.md#protocol).

Every workspace gets its own headless nvim server, and your UI moves between
them with the built-in `:connect`. Huey is a collection of independent
modules in the style of [mini.nvim](https://github.com/nvim-mini/mini.nvim):
each is set up on its own, and none creates mappings.

> [!IMPORTANT]
> Needs Neovim 0.12 or later. Not supported on Windows: agent status travels
> as OSC 7501 through the terminal, and ConPTY, which nvim's terminal runs on
> there, drops it.

## Modules

| Module | Description | Overview | Help file |
| --- | --- | --- | --- |
| huey.projects | One nvim server per workspace | [README](readmes/huey-projects.md) | [Documentation](doc/huey-projects.txt) |
| huey.explorer | Explore projects, workspaces and agents | [README](readmes/huey-explorer.md) | [Documentation](doc/huey-explorer.txt) |
| huey.term | Agent status in terminal buffers | [README](readmes/huey-term.md) | [Documentation](doc/huey-term.txt) |
| huey.termlink | Clickable OSC 8 links in terminal buffers | [README](readmes/huey-termlink.md) | [Documentation](doc/huey-termlink.txt) |
| huey.presentation | Present a folder of Markdown files | [README](readmes/huey-presentation.md) | [Documentation](doc/huey-presentation.txt) |

Also here: a [Claude Code plugin](claude/README.md) with two skills for
Claude Code running in a Neovim terminal. `/huey:nvim-run` runs tests and
builds in a terminal buffer you can watch; `/huey:nvim-state` reads your
editor's buffers, selection and diagnostics. It installs separately:

```sh
claude plugin marketplace add pfesenmeier/huey
claude plugin install huey@huey
```

## Dependencies

Between modules:

- `huey.explorer` requires `huey.projects`.
- `huey.projects` and `huey.explorer` show an agent's state only when
  `huey.term` is set up in the server it runs in.
- `huey.term`, `huey.termlink` and `huey.presentation` need no other huey
  module.

No other plugin is needed. Optional:

- [mini.pick](https://github.com/nvim-mini/mini.pick): used by the pickers
  when set up; `vim.ui.select()` otherwise.
- `jj` or `git`: workspaces, as jj workspaces or git worktrees. In a folder
  that is in neither repo a project is only its `default` workspace.
- `fd`: the folder list when adding a project. Without it you type a path.
- `jjui` or `lazygit`: `J` in the explorer, for jj and git projects.

## Installation

With `vim.pack`:

```lua
vim.pack.add({ 'https://github.com/pfesenmeier/huey' })
```

With [mini.deps](https://github.com/nvim-mini/mini.deps):

```lua
MiniDeps.add('pfesenmeier/huey')
```

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ 'pfesenmeier/huey', lazy = false }
```

Then set up the modules you want:

```lua
require('huey.projects').setup({
  pinned = { { name = 'nvim', path = '~/nvim' } },
})
require('huey.term').setup()
require('huey.termlink').setup()

local explorer = require('huey.explorer')
vim.keymap.set('n', '<Leader>ep', explorer.open, { desc = 'Projects' })
vim.keymap.set('n', '<Leader>ew', explorer.open_workspaces, { desc = 'Workspaces' })
vim.keymap.set('n', '<Leader>ea', explorer.open_agents, { desc = 'Agents' })
```

Set up `huey.projects` and `huey.term` in your config itself, not lazily:
every project server loads the same config, and needs them to report and
find agents.

## General principles

- **Design.** Each module is a single file under `lua/huey/`, independent of
  the others except as listed above. Everything a module does outside its
  setup happens through its functions, so it can be scripted.
- **Setup.** A module with a setup creates a global table named after it
  (`HueyProjects`, `HueyTerm`, ...), as mini.nvim modules do.
- **Configuration.** Options are the table passed to `setup()`, merged over
  defaults documented as `config` (e.g. `:h HueyProjects.config`).
- **Mappings.** No module creates global mappings; each documents suggested
  ones.
- **Highlighting.** Modules use built-in groups (`Diagnostic*` for agent
  states), so they follow your color scheme.
- **Servers.** Your UI and one server per workspace all run the same config.
  They find each other through sockets in one directory and talk over
  msgpack-RPC. See the [explorer's architecture](readmes/huey-explorer.md#architecture).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Changes are listed in
[CHANGELOG.md](CHANGELOG.md), and design notes are in [docs/](docs/).
