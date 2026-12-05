# Huey: notify on agent updates from every workspace

Each workspace is its own nvim server. Today an nvim only notifies for agents
in its own terminals (`H.notify` in `lua/huey/term.lua`), so an agent that
finishes or gets blocked in another workspace goes unnoticed until you open the
explorer or `huey tui`. The goal is for the nvim you are in to notify on those
too. Paths are relative to `neovim/`. Line numbers are from 2026-12-02.

## Where agent status lives today

There are two sources, and they don't share code.

- **The hub** (`lua/huey/hub/`). Every nvim's `client.lua` pushes a `status`
  message to the hub whenever one of its terminals changes (`term.lua` calls
  `H.publish`). The hub keeps every agent and broadcasts `update` and `remove`
  messages, but only to `watch` connections (`huey tui`, `huey list`). It sees
  every nvim, whether or not it belongs to a project.
- **The explorer's polling** (`lua/huey/explorer.lua:1222`). While the explorer
  is open, a 1-second timer calls `projects.all_agents()`
  (`lua/huey/projects/init.lua:671`). That sends a blocking `rpcrequest` to
  every running project server to run `list_bots`
  (`lua/huey/projects/init.lua:500`). It also returns terminals that have no
  status yet, along with their `huey_prompt` and `term_title`.

## Approach

Build the notifications on the hub, not on polling:

- It's push-based, so it doesn't make a blocking RPC to every server every
  second. A hung server can't freeze the editor.
- It sees every state change. A poll misses a `blocked` that is answered
  within a second.
- It covers every nvim, not only project servers.

Later, move the explorer over to the hub as well (phase 2), so there is only
one source.

## Phase 1: remote notifications

### 1. Hub: let nvim connections subscribe

`lua/huey/hub/server.lua`

- In `handle`, read `msg.watch` on an nvim `hello` and keep it as
  `conn.watch = true`.
- Change `broadcast` to send to `conn.role == 'watch' or conn.watch`.
- After a `hello` with `watch`, send that connection a `snapshot` too, the
  same one watchers get.

### 2. Shared message text

`lua/huey/hub/proto.lua`, `lua/huey/term.lua`

- Move the message logic from `term.lua`'s `H.notify` into a plain function,
  `Proto.notice(status, label) -> msg?, level?`. It covers `done` (INFO),
  `error` (ERROR) and `blocked` (WARN, with `kind` and `msg`), and returns nil
  for every other state.
- `term.lua` calls it with the terminal's buffer name.
- Remote notifications call it with `<workspace> › <buffer tail>`, so it's clear
  which workspace the agent is in.

### 3. Client: notify for agents in other nvims

`lua/huey/hub/client.lua`

- `Client.setup(opts)` takes `remote_notify` (default false, so tests and
  `nvim -l` stay quiet). `plugin/50_libraries.lua` turns it on.
- When it is on, `hello` includes `watch = true`, and `Client.connect` passes
  a real `on_msg` instead of `function() end`.
- Keep `last[agent.id] = state .. kind .. msg`:
  - `snapshot`: fill `last`, don't notify. This covers the first connect and
    every reconnect after the hub restarts.
  - `update`: skip it when `agent.pid == vim.fn.getpid()`, since `term.lua`
    already notified for it. Otherwise notify only when the key changed and
    the state is `done`, `error` or `blocked`. The hub gets a new `status` on
    every title change and every `PostToolUse`, so without this check the same
    state would notify again and again.
  - `remove`: drop the entry from `last`.
- Fire `User HueyRemoteStatus` with `{ agent = agent }`, the counterpart of
  `HueyTermStatus`, so statusline or other code can react.
- Call `on_msg` through `vim.schedule`, because it arrives in a uv callback.

### 4. Jump to the agent

`lua/huey/hub/tui.lua`, `lua/huey/hub/client.lua`

- Move `H.jump(agent)` from `tui.lua` to `proto.lua` (or `client.lua`) so both
  can use it.
- The client remembers the last remote agent it notified for. A command,
  `:HueyJump`, and a keymap (e.g. `<leader>ej`) jump to that agent's server
  and buffer.

### 5. Tests

`tests/test_hub.lua`. It already starts several nvims and a hub.

- Agent in nvim A goes to `done`: B notifies once, and A notifies only through
  its own local notification.
- A `working` → `working` update with a new title: no notification.
- An nvim that connects while an agent is already `blocked`: the snapshot
  doesn't notify.
- `blocked` with `kind=permission` → `blocked` with `kind=question`: notifies
  again.
- `remote_notify` off: no remote notifications at all.
- `Proto.notice` unit tests, and check that `term.lua`'s messages haven't
  changed.

## Phase 2: explorer reads from the hub

To replace `projects.all_agents()` polling, the hub needs to carry what
`list_bots` returns now:

- **Separate `project` and `workspace` fields.** `client.lua` sends one label
  from `projects.current_label()`, but the explorer filters on the two
  separately.
- **Running terminals that have no status.** `client.lua` sends `gone` when
  there is no status. It should keep sending them while `HueyTerm.is_bot(buf)`
  is true or `vim.b[buf].huey_prompt` is set, and the explorer shows those as
  idle (`·`).
- **`prompt` (`huey_prompt`) and `title` (`term_title`).** The explorer uses
  these as the row text until the agent reports a title.

Then `explorer.lua` keeps a hub subscription while it's open, rebuilds `H.all`
from `snapshot` / `update` / `remove`, and re-renders on each message instead
of every second. `projects.all_agents()` can stay as a fallback for when the
hub can't be reached.

## Open questions

- **Noise.** With several agents running, notifying on every remote `done`
  could get noisy. Option: notify remotely only on `blocked` and `error`, and
  show remote `done` as a count in the tabline or statusline.
- **Which nvim notifies.** Every running nvim gets every remote notification,
  including ones in the background. Notifying only in the nvim you are using
  would mean tracking `FocusGained` / `FocusLost` and sending focus to the hub.
  Leave it out unless it turns out to be a problem.
- **Sub-agents.** `term.lua` ignores OSC 7501 records with an `id`. The same
  goes for remote ones.
