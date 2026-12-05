# Distributing the Neovim skills

`nvim-run` and `nvim-state` lived in a personal dotfiles repo, in
`config/claude/skills/`, which `setup.nu` symlinks to `~/.claude/skills`.
Claude Code loads every skill there as a personal skill. That works for one
person on their own machines, and for no one else. These notes weigh the ways
to share them.

## What the skills need

- A SKILL.md, plus two files each: a launcher run with `nvim -l` and a Lua
  file the launcher has Neovim `dofile`. The launcher finds the Lua file next
  to itself, so the three must stay together, but they can live anywhere.
- The SKILL.md must name the launcher's path for Claude to run it, and
  `nvim-state` needs that path in `allowed-tools` to run without a prompt.
  As a personal skill that path was hard-coded as `~/.claude/skills/...`.
- Nothing from huey's Lua modules. `nvim-run` reports to `huey.term` when it
  is set up and skips it otherwise, and `huey.projects` leaves `nvim-run`
  terminals out of its agent lists.

## Options

### 1. Copy into `~/.claude/skills` (what it was)

Install by cloning or copying the folders. Paths in SKILL.md assume
`~/.claude/skills`.

- For: no packaging at all.
- Against: no versioning or updates; every user copies by hand; the
  hard-coded path breaks for anyone who puts them elsewhere or uses
  `CLAUDE_CONFIG_DIR`.

### 2. Project skills in `.claude/skills/` of each repo

- For: shared with everyone who clones a given repo.
- Against: these skills are about the editor, not any one project, so they
  would be copied into every repo.

### 3. A Claude Code plugin in the huey repo (chosen)

Put the skills in `claude/skills/` with a `claude/.claude-plugin/plugin.json`,
and make the repo root a marketplace with `.claude-plugin/marketplace.json`
pointing at `./claude`.

- For: one command to install (`claude plugin install huey@huey`) and to
  update; versioned with `version` in `plugin.json`; installable from
  settings (`extraKnownMarketplaces` and `enabledPlugins`) so dotfiles keep
  it reproducible. `${CLAUDE_SKILL_DIR}` replaces the hard-coded path in both
  the SKILL.md body and `allowed-tools`.
- For: lives next to `huey.term`, the one thing it integrates with, and
  `tests/test_nvim_run.lua` runs in the same CI.
- Against: skills are namespaced, `/huey:nvim-run` instead of `/nvim-run`,
  and a `CLAUDE.md` that names them must use the new name.
- Against: the install path includes a version, so permission rules for
  `nvim-run` need a leading wildcard: `Bash(*/nvim-run npm test *)`.
- The Neovim plugin and the Claude Code plugin share a repo but install
  separately: `vim.pack` ignores `claude/` and `.claude-plugin/`, and the
  Claude Code plugin is only `claude/`.

### 4. A separate repo (e.g. `nvim-claude-skills`)

Same packaging as option 3, in its own repo.

- For: clearer for people who want the skills without huey; its own issues
  and releases.
- Against: a second repo to keep in step with `huey.term`, which `nvim-run`
  reports to. Easy to split out later: move `claude/` and the marketplace
  file, and the install command keeps its shape.

### 5. claude.ai skill sync

Upload the skills to the claude.ai account, which syncs them down to
`~/.claude/skills/synced/`.

- For: follows the account to every machine with no dotfiles.
- Against: personal only; no way to share or version them; uploads would
  need the launcher scripts kept executable.

## Decision

Option 3. Revisit option 4 if the skills get users who don't use huey.

## Open questions

- `nvim-state` has no tests yet; `nvim-run` does.
- A skill for driving the editor (open a file at a line, set the quickfix
  list) would fit next to these.
- Windows: both launchers start through a shebang, so they don't run there.
  A `.cmd` wrapper calling `nvim -l` would fix that part.
