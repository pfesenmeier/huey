# huey

Neovim modules for managing agents, jj workspaces and nvim servers. Laid out
like [mini.nvim](https://github.com/nvim-mini/mini.nvim): independent modules,
each set up on its own with `require('huey.<name>').setup()`, none of which
creates mappings. Needs Neovim 0.12 or later.

A *workspace* is an nvim server whose cwd is a jj workspace of a project.

## Modules

| Module | What it does | Needs |
| --- | --- | --- |
| `huey.projects` | Workspaces: one headless nvim server per jj workspace, moved between with `:connect` | `mini.pick` for pickers, `mini.bracketed` for `]w` (both optional) |
| `huey.explorer` | Projects, workspaces and agents in editable floating panes, like `mini.files` | `huey.projects` |
| `huey.term` | Agent status (OSC 7501) in terminal buffers, for the tabline | nothing |
| `huey.termlink` | Clickable OSC 8 links in terminal buffers | nothing |
| `huey.hub` | Every agent of every nvim in one hub, plus the `huey` CLI (`bin/huey`) | `huey.term` |
| `huey.prs` | Open pull requests of every project | `huey.projects`, `gh` / `az` |
| `huey.jj` | jj hunks picker, `mini.diff` source and `:Jj` | `mini.pick`, `mini.diff`, `mini.extra` |

`huey.term`, `huey.termlink` and `huey.jj` work alone. The explorer requires
the projects module. Agent states in the explorer and pickers come from
`huey.term` running in each server; without it they list only the agents they
started, with no state.

See `:h huey` for the full docs.

## Install

```lua
vim.pack.add({ 'https://github.com/pfesenmeier/huey' })

require('huey.projects').setup({
  pinned = { { name = 'nvim', path = '~/nvim' } },
})
require('huey.term').setup()
require('huey.termlink').setup()
require('huey.hub.client').setup()
require('huey.prs').setup()
require('huey.jj').setup()

local explorer = require('huey.explorer')
vim.keymap.set('n', '<Leader>ep', explorer.open, { desc = 'Projects' })
vim.keymap.set('n', '<Leader>ew', explorer.open_workspaces, { desc = 'Workspaces' })
vim.keymap.set('n', '<Leader>ea', explorer.open_agents, { desc = 'Agents' })
```

### `huey` command

`bin/huey` runs under `nvim -l`: `huey tui`, `huey list`, `huey serve`, and
`huey hook` for Claude Code hooks. Link it onto your `PATH`, or call
`nvim -l <plugin dir>/bin/huey`. On Windows use `bin/huey.cmd`.

## Development

```sh
make deps            # clone mini.nvim into deps/
make test            # all tests
make test_file FILE=tests/test_term.lua
make documentation   # regenerate doc/ from the --- comments in lua/
make lint            # stylua --check
```

Tests use `mini.test`, docs use `mini.doc`. Some tests need `jj` on `PATH`
and skip without it. Design notes are in `docs/`.
