# huey

Run coding agents side by side, each in its own workspace (a jj workspace
or git worktree), and see what all of them are doing from one Neovim.

> [!IMPORTANT]
> Needs Neovim 0.12 or later. Not supported on Windows.

## Quick start

1. Install it, e.g. with `vim.pack`:

   ```lua
   vim.pack.add({ 'https://github.com/pfesenmeier/huey.nvim' })
   ```

2. Set it up in your config (not lazily, see [below](#setup)):

   ```lua
   require('huey.projects').setup()
   require('huey.term').setup()

   local explorer = require('huey.explorer')
   vim.keymap.set('n', '<Leader>ep', explorer.open, { desc = 'Projects' })
   vim.keymap.set('n', '<Leader>ew', explorer.open_workspaces, { desc = 'Workspaces' })
   vim.keymap.set('n', '<Leader>ea', explorer.open_agents, { desc = 'Agents' })
   ```

3. Add a project: `:HueyProjectAdd ~/code/app`, or `:HueyProjectAdd` alone to
   pick a folder.

4. Press `<Leader>ep`, move to the project and press `l` to see its
   workspaces. Add a line `login/fix the login bug` and press `=`: huey
   creates workspace `login` and starts Claude Code in it with that prompt.

5. Watch it work. Each agent shows its state (`∿` working, `⏸` waiting for
   you, `●` done) in the explorer, and you get a notification when it needs
   you. `<CR>` on an agent takes you to its terminal.

Each workspace runs in its own Neovim in the background, and your UI moves
between them with the built-in `:connect`, so every workspace keeps its own
buffers, windows and terminals.

## Modules

Each module is set up on its own, in the style of
[mini.nvim](https://github.com/nvim-mini/mini.nvim).

| Module | What it does | Overview | Help |
| --- | --- | --- | --- |
| huey.projects | Projects, their workspaces, and an nvim server for each | [README](readmes/huey-projects.md) | [Help](doc/huey-projects.txt) |
| huey.agents | Start, list and stop agents in this nvim or any workspace | [README](readmes/huey-agents.md) | [Help](doc/huey-agents.txt) |
| huey.explorer | Floating panes to see and edit projects, workspaces and agents | [README](readmes/huey-explorer.md) | [Help](doc/huey-explorer.txt) |
| huey.term | Agent state in terminal buffers: tabline icons and notifications | [README](readmes/huey-term.md) | [Help](doc/huey-term.txt) |
| huey.termlink | Clickable links in terminal buffers | [README](readmes/huey-termlink.md) | [Help](doc/huey-termlink.txt) |

`huey.explorer` needs `huey.projects` and `huey.agents`. `huey.agents`
stands alone, in this nvim, and finds agents in every workspace when
`huey.projects` is set up. Agent states need `huey.term`. The rest stand
alone.

## Agents

Claude Code by default. Any other agent works, one kind at a time: set
`agent_cmd` (see [huey.agents](readmes/huey-agents.md#agents)). An agent
shows its state when it reports it through the
[agent status protocol](readmes/huey-term.md#protocol), as Claude Code does.

## Setup

Set up `huey.projects` and `huey.term` in your config itself, not lazily:
every workspace's Neovim loads the same config, and needs them to report and
find agents.

Other plugin managers:

```lua
-- mini.deps
MiniDeps.add('pfesenmeier/huey.nvim')

-- lazy.nvim
{ 'pfesenmeier/huey.nvim', lazy = false }
```

Optional tools:

- `jj` or `git` for workspaces. A folder in neither has only its own.
- [mini.pick](https://github.com/nvim-mini/mini.pick) for the pickers;
  `vim.ui.select()` otherwise.
- `fd` to list folders when adding a project; otherwise you type a path.
- `jjui` or `lazygit` for `J` in the explorer.

## Agent skills

Two [agent skills](skills/README.md) for a coding agent running in a Neovim
terminal: `nvim-run` runs tests and builds in a terminal you can watch, and
`nvim-state` reads your editor's buffers, selection and diagnostics. They
work with any agent that reads `SKILL.md` folders: Claude Code, OpenCode, Pi
and others.

To install them, paste this into your agent:

```text
Install the agent skills nvim-run and nvim-state from the skills/ folder of
https://github.com/pfesenmeier/huey.nvim into your own user-level skills
folder (Claude Code: ~/.claude/skills, OpenCode: ~/.config/opencode/skills,
Pi: ~/.pi/agent/skills; for another agent, use its documented one).

1. Find huey.nvim's skills/ folder. If Neovim has huey.nvim installed as a
   plugin, use its copy, so the skills update with the plugin. This prints
   <copy>/skills/nvim-run/SKILL.md, or nothing:
     nvim --headless -c 'lua io.write(vim.api.nvim_get_runtime_file("skills/nvim-run/SKILL.md", false)[1] or "")' +q
   If it prints nothing, clone the repo and use its skills/ folder:
     git clone --depth 1 https://github.com/pfesenmeier/huey.nvim ~/.local/share/huey.nvim
2. Symlink the nvim-run and nvim-state folders from that skills/ folder into
   your skills folder, creating it if needed. If something of that name is
   already there, show me what it is and ask before replacing it.
3. Check that each linked folder has a SKILL.md and an executable script
   (nvim-run, nvim-state), and tell me where you installed them and that I
   need to restart you to load them.
```

## Principles

- **Modules.** Each is one file under `lua/huey/`, and everything it does is
  a function you can call (`:lua HueyProjects.pick()`).
- **Setup.** `setup()` creates a global named after the module
  (`HueyProjects`, `HueyTerm`, ...) and merges your options over the
  defaults documented as `config`, e.g. `:h HueyProjects.config`.
- **Mappings.** No global mappings; each module suggests some. Mappings in a
  module's own buffers never replace one you made.
- **Colors.** Built-in highlight groups only, so your color scheme applies.

How the Neovims talk to each other: see the
[explorer's architecture](readmes/huey-explorer.md#architecture).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [CHANGELOG.md](CHANGELOG.md).
