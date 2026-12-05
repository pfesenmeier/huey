# huey

Neovim modules for managing agents, jj workspaces and nvim servers. Laid out
like [mini.nvim](https://github.com/nvim-mini/mini.nvim): independent modules,
each set up on its own with `require('huey.<name>').setup()`, none of which
creates mappings. Needs Neovim 0.12 or later.

A *workspace* is an nvim server whose cwd is a jj workspace of a project.

**Not supported on Windows.** Agent status travels as OSC 7501 through the
terminal, and ConPTY, which nvim's terminal runs on there, drops it.

## Modules

| Module | What it does | Needs |
| --- | --- | --- |
| `huey.projects` | Workspaces: one headless nvim server per jj workspace, moved between with `:connect` | nothing |
| `huey.explorer` | Projects, workspaces and agents in editable floating panes, like `mini.files` | `huey.projects` |
| `huey.term` | Agent status (OSC 7501) in terminal buffers, for the tabline | nothing |
| `huey.termlink` | Clickable OSC 8 links in terminal buffers | nothing |

`huey.term` and `huey.termlink` work alone, and so does `huey.projects`. The
explorer requires the projects module. Agent states in the explorer and
pickers come from `huey.term` running in each server; without it they list
only the agents they started, with no state.

No other plugin is needed. The pickers use `mini.pick` when it is set up and
`vim.ui.select()` otherwise; with `vim.ui.select()` the agent picker has no
preview and does not refresh while open.

Programs, all optional:

- `jj`: workspaces. Without it, or in a folder that is not a jj repo, a
  project has only its `default` workspace.
- `fd`: the folder list when adding a project. Without it you type a path.
- `jjui`: `J` in the explorer.

See `:h huey` for the full docs.

## Install

```lua
vim.pack.add({ 'https://github.com/pfesenmeier/huey' })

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

## Development

```sh
make deps            # clone mini.nvim into deps/
make test            # all tests
make test_file FILE=tests/test_term.lua
make documentation   # regenerate doc/ from the --- comments in lua/
make lint            # stylua --check
```

Tests use `mini.test`, docs use `mini.doc`; only development needs
mini.nvim. Some tests need `jj` on `PATH` and skip without it. Design notes are in `docs/`.
