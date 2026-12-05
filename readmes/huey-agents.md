# huey.agents

### Start, list and stop agents in any workspace

See more details in [Features](#features) and [Documentation](../doc/huey-agents.txt).

---

⦿ This is a part of [huey](https://github.com/pfesenmeier/huey). See its
page for installation, dependencies and common design principles.

---

## Features

- Starts an agent in a new terminal of any workspace's nvim server,
  starting the server if needed, without changing what that server shows.
- Lists the agents in every running server with the state each reports.
  Every server is asked at once, and, for polling, without blocking.
- Shows an agent's terminal and moves your UI to its server, or stops an
  agent by deleting its terminal.

The servers are those of [huey.projects](huey-projects.md), and
[huey.explorer](huey-explorer.md) is built on this.

## Agents

One agent at a time, set by `agent_cmd`: Claude Code by default, or any
other program. Give a command the prompt is appended to, or a function from
the prompt to a command:

```lua
-- Codex: the prompt is its last argument
require('huey.agents').setup({ agent_cmd = { 'codex' } })

-- OpenCode: the prompt goes after a flag
require('huey.agents').setup({
  agent_cmd = function(prompt) return { 'opencode', '--prompt', prompt } end,
})
```

Every agent is listed, with its state when it reports one through the agent
status protocol (OSC 7501, see [huey.term](huey-term.md#protocol)). The
`title` it reports is what the explorer shows it working on.

## API

| Function | Action |
| --- | --- |
| `list(project, on_done)` | Agents in every running server, or of one project; with `on_done`, without blocking |
| `add(project, workspace, prompt)` | Start `agent_cmd` with `prompt` in a new terminal of that workspace's server |
| `remove(project, workspace, bufnr)` | Delete the agent's terminal, which stops it |
| `open(project, workspace, bufnr)` | Show the agent's terminal and move your UI to its server |

## Installation

Part of [huey](https://github.com/pfesenmeier/huey); install that.

Needs [huey.projects](huey-projects.md) set up. Set up
[huey.term](huey-term.md) in your config for agent states.

## Setup

It works without setup. To change the agent:

```lua
require('huey.agents').setup({ agent_cmd = { 'codex' } })
```

It creates no commands and no mappings.

## Default config

```lua
{
  -- The agent: a command the prompt is appended to, or a function from the
  -- prompt to a command
  agent_cmd = { 'claude' },
}
```
