--- *huey.explorer* Explore projects, workspaces and agents
---
--- MIT License Copyright (c) 2026 Paul Fesenmeier
---
--- ==============================================================================
---
--- Features:
---
--- - Floating panes, side by side like 'mini.files': projects, then the
---   workspaces (jj workspaces or git worktrees) of one project, then the
---   agents in one workspace's server.
---   See |HueyExplorer-navigation|.
---
--- - Edit a pane like a buffer and press `=` to apply every pane's edits after
---   one prompt: create and remove workspaces, start and stop agents, drop
---   projects from the list. See |HueyExplorer-manipulation|.
---
--- - Every project and workspace line shows its most urgent agent and counts
---   its agents by state. Agent lines show state, time in that state, age, what
---   the agent is working on and what it is blocked on. See |HueyExplorer-agents|.
---
--- - Spans every nvim server of |huey.projects|: it reads them once a second
---   over RPC while open, and every few seconds for |HueyExplorer.statusline()|.
---   See |HueyExplorer-architecture|.
---
--- # Dependencies ~
---
--- - |huey.projects|, for the projects, workspaces and servers. Set it up first
---   with |HueyProjects.setup()|; the explorer reads its config.
--- - |huey.agents|, for the agents. It needs no setup unless you change
---   `agent_cmd` (see |HueyAgents.config|). The explorer looks in the servers
---   of |huey.projects|, whatever its `servers` says.
--- - |huey.term| in every project server, for agent states. Without it agent
---   panes list only the agents the explorer started, with no state.
--- - `jj` or `git` for workspaces, and `jjui` or `lazygit` for `J`.
---
--- # Setup ~
---
--- This module needs no setup: call |HueyExplorer.open()| and friends.
--- |HueyExplorer.setup()| only creates the global Lua table `HueyExplorer`,
--- for use with `:lua HueyExplorer.*`. It creates no mappings; suggested ones: >lua
---
---   local explorer = require('huey.explorer')
---   vim.keymap.set('n', '<Leader>ep', explorer.open, { desc = 'Projects' })
---   vim.keymap.set('n', '<Leader>ew', explorer.open_workspaces, { desc = 'Workspaces' })
---   vim.keymap.set('n', '<Leader>ea', explorer.open_agents, { desc = 'Agents' })
--- <
--- Show the agent count in 'mini.statusline' with |HueyExplorer.statusline()|.
---
--- # Highlight groups ~
---
--- The explorer defines no groups of its own. It uses:
--- - `DiagnosticWarn`, `DiagnosticError`, `DiagnosticInfo`, `DiagnosticOk`,
---   `Comment` - agent states blocked, error, working, done, idle.
--- - `Title` - the current project and workspace.
--- - `Directory` - the workspace column of agent panes that span workspaces.
--- - `Comment` - paths, prompts and other secondary text.
---
--- # Buffers ~
---
--- Panes are scratch buffers named `huey://projects`,
--- `huey://workspaces/<project>` and `huey://agents/<label>`, with filetype
--- `hueyexplorer`. They are deleted when the explorer closes.
---@tag HueyExplorer

--- # Navigation ~
---
--- The explorer opens on the project pane in the top left corner, with the
--- cursor on the current project. Ahead of each project is the state of its
--- most urgent agent (e.g. `⏸` blocked, `∿` working, `●` done), `·` when a
--- server runs with no agents, and nothing when none runs.
---
--- Mappings, all buffer-local:
---
--- Projects pane:
--- - `<CR>`  - connect the UI to the project's `default` workspace.
--- - `l`     - open the project's workspaces in a pane to the right.
--- - `<Tab>` - swap the pane for the agents of every running server.
--- - `J`     - connect to the `default` workspace and show its first running
---             jjui (jj) or lazygit (git) terminal, starting one if there
---             is none.
--- - `=`     - apply the edits of every pane.
--- - `q`, `<Esc>` - close.
---
--- Workspaces pane (`default` first, marked like projects):
--- - `<CR>`  - connect the UI to the workspace's server, starting it if needed.
--- - `l`     - open the agents in the workspace's server.
--- - `<Tab>` - swap the pane for the agents of every workspace of the project.
--- - `J`     - jjui or lazygit in that workspace, as above.
--- - `h`     - back to projects.
--- - `=`, `q` - as above.
---
--- Agents pane:
--- - `<CR>`  - switch the agent's server to its terminal and connect to it.
--- - `h`     - back. In a pane opened with `<Tab>`, `<Tab>` goes back too.
--- - `=`, `q` - as above.
---
--- An agent pane hides every pane left of it while it is open, and its title
--- names what it lists: `Agents - cloud/default` for one workspace,
--- `Agents - cloud/*` for every workspace of a project, and `Agents` for every
--- project. When the other panes don't all fit across the screen, the ones on
--- the left are hidden until there is room again, as in 'mini.files'.
---
--- Moving focus to a window that is not a pane closes the explorer.
---@tag HueyExplorer-navigation

--- # Manipulation ~
---
--- Every pane is a buffer you can edit. Nothing happens until `=`, which lists
--- every change of every pane and applies them after one confirm prompt, as in
--- 'mini.files'. Edits stay with their pane when you move to another one,
--- until the explorer closes, so you can delete a workspace in two projects,
--- go back to the project pane and press `=` once for both.
---
--- Projects pane:
--- - Delete a line: drop the project from the list. Its servers stop, taking
---   their agents with them; nothing on disk is touched. Pinned projects and
---   the current one stay.
--- - Adding projects here is not supported: use `:HueyProjectAdd`.
---
--- Workspaces pane:
--- - Add a line `name`: create the workspace at
---   `<workspace_dir>/<project>/<name>`, outside the repo. See
---   |HueyProjects.add_workspace()|: with jj it shares the parent of the
---   project's working copy, with git it is a worktree on branch `name`.
--- - Add a line `name/prompt`: the same, then start an agent with `prompt` in
---   it. The workspace may already exist. Every later `/` is part of the
---   prompt, so `feature//review` prompts `/review`.
--- - Delete a line: stop the workspace's server, taking its agents with it,
---   then forget it and delete its folder (|HueyProjects.remove_workspace()|).
---   A git worktree with uncommitted changes, `default` and the current
---   workspace are never removed.
--- - Rename a line: delete the old workspace and create the new one.
---
--- Agents pane of one workspace:
--- - Add a line: start `agent_cmd` (see |HueyAgents.config|) with the line
---   as its prompt, in a new terminal of that workspace's server, starting
---   the server if needed. What the server shows does not change. The agent is listed with its prompt until it reports a
---   status.
--- - Delete a line: delete the agent's terminal buffer, which stops it.
---
--- Agent panes that span servers (opened with `<Tab>`) can only stop agents.
---@tag HueyExplorer-manipulation

--- # Agents ~
---
--- An agent is a terminal buffer in a project server that has reported a
--- status through |huey.term|, or that the explorer started and is still
--- running. Each agent line shows, in columns that line up:
---
--- - Its icon and state, with why it is blocked or how far along it is, e.g.
---   `blocked(permission)` or `working 40%`, coloured by state.
--- - How long it has been in that state, and how long it has been running.
--- - In panes that span workspaces, the workspace it runs in.
--- - What it is working on: the `title` of its status, else its terminal
---   title, else its prompt, else its buffer name.
--- - Dimmed: the message it is blocked on, and the prompt it started with
---   once that differs from the line.
---
--- Every project and workspace line counts its agents by state after its
--- name, most urgent first, e.g. `⏸1 ∿2` for one agent waiting on you and two
--- working. An agent with no status yet counts as idle.
---
--- While the explorer is open it re-reads the agents every second and redraws
--- the tallies and the agent pane, keeping the cursor on the same agent. A
--- pane with unsynced edits, or one being typed in, is left alone until they
--- are synced. Long lines are cut short with `…`.
---@tag HueyExplorer-agents

--- # Architecture ~
---
--- Every workspace of every project is its own headless nvim server (see
--- |huey.projects|), listening on a socket in `server_dir`. Your terminal runs
--- one more nvim, the UI, which shows one server at a time and moves between
--- them with `:connect`. Nothing is shared in memory: agents live in the
--- server they were started in, and other nvims learn about them only by
--- asking it.
--- >
---  +------------------------------------+
---  | terminal emulator                  |<-- OSC 7501: most urgent status
---  |  +------------------------------+  |    of the server on screen
---  |  | nvim UI (TUI)                |  |
---  |  +---------------+--------------+  |
---  +------------------|-----------------+
---                     | :connect <sock>, one server at a time
---                     v
---  +------------------------------------+         +---------------------------+
---  | server nvim/default  (on screen)   |   RPC   | server nvim/feature       |
---  |   huey.explorer, statusline -------+-------->|   huey.term               |
---  |                                    |<--------+     ^ OSC 7501            |
---  |   huey.term                        |  reply  |   [agent terminal]        |
---  |     ^ OSC 7501                     |         +---------------------------+
---  |   [agent terminal]                 |
---  +------------------+-----------------+         +---------------------------+
---                     |      RPC, reply           | server api/default        |
---                     +-------------------------->|   huey.term               |
---                                                 |     ^ OSC 7501            |
---                                                 |   [agent terminal]        |
---                                                 +---------------------------+
---
---  RPC    msgpack-RPC `nvim_exec_lua` over <server_dir>/<project>/<ws>.sock:
---         list agents, start or stop one, show its buffer, quit the server
---  reply  each terminal's huey.term status, title and starting prompt
---  store  every server reads and writes the same projects.json
--- <
--- What travels where:
---
--- 1. Agent to its server. An agent (e.g. Claude Code) in a terminal buffer
---    sends its status as an OSC 7501 escape sequence. |huey.term| in that
---    server answers its probe, keeps the latest status per buffer, shows it in
---    the tabline and fires `User HueyTermStatus`. Nothing is sent anywhere
---    else; the status stays in that server until someone asks.
---
--- 2. Server to your terminal. The server the UI is attached to forwards the
---    most urgent status of all its terminals to the UI with
---    |nvim_ui_send()|, so your terminal emulator can show it.
---
--- 3. HueyExplorer to every server. The explorer runs in the server the UI is
---    attached to. To list agents it finds the running servers by probing the
---    sockets in `server_dir`, and sends each one a msgpack-RPC
---    `nvim_exec_lua` request over its socket. The chunk runs in that server
---    and returns its terminal buffers with their |huey.term| status, terminal
---    title and starting prompt. Requests go out at once without blocking and
---    give up after 2 seconds, so a hung server cannot freeze the editor.
---
--- 4. Actions. `=` and `<CR>` send the same kind of request: start an agent
---    (a new terminal running `agent_cmd`), delete its terminal, switch to
---    its buffer before `:connect`, or quit a server. A server that is not
---    running is started first with `nvim --listen <sock> --headless`.
---
--- 5. The project list. Projects live in the `store` file of
---    |HueyProjects.config|. Every server re-reads it when it changes, so a
---    project added in one shows up in all.
---
--- Because statuses travel only as OSC 7501, Windows is not supported: ConPTY,
--- which nvim's terminal runs on there, drops the sequence.
---@tag HueyExplorer-architecture

local projects = require('huey.projects')
local agents = require('huey.agents')
local status = require('huey.status')

local HueyExplorer = {}
local H = {}

H.ns = vim.api.nvim_create_namespace('HueyExplorer')

--- Project pane; `names` is the project name on each line as last read from
--- the store
H.projects = { win = nil, buf = nil, names = {} }

--- Workspace pane for `project`; `names` is the workspace on each line as last
--- read from jj or git
H.workspaces = { win = nil, buf = nil, project = nil, names = {} }

--- Agent pane for the agents of `workspace` of `project`, every workspace of
--- `project` when there is no `workspace`, or every project when there is
--- neither. It opens from the pane in window `parent` and hides every pane
--- left of it until it closes. `agents` is the agent on each line as last
--- read from the servers.
H.agents = { win = nil, buf = nil, agents = {} }

--- Every workspace pane by project and agent pane by label opened since the
--- explorer opened, shown or not, so edits made in one are not lost when you
--- move to another and the next `=` applies them. Their buffers are deleted
--- when the explorer closes.
H.kept = { workspaces = {}, agents = {} }

--- Every agent in a running server as last read, and the timer that re-reads
--- them while the explorer is open.
H.all = {}
H.timer = nil

--- True while the timer's read is waiting on the servers, so a slow one never
--- stacks up reads. Each read bumps `H.reads`, so a background read that a
--- newer one overtook is dropped.
H.reading = false
H.reads = 0

local refresh_ms = 1000

H.is_open = function(win) return win ~= nil and vim.api.nvim_win_is_valid(win) end

--- Place of the current project in `projects.list()`, or nil outside one.
--- @return integer?
H.current_index = function()
  local current = projects.current()
  return current and current.index
end

--- Focuses `win`, showing it first if `H.layout()` hid it; a hidden window
--- can't take focus.
H.focus = function(win)
  vim.api.nvim_win_set_config(win, { hide = false })
  vim.api.nvim_set_current_win(win)
end

--- Places the open panes side by side from the left edge of the screen. When
--- they don't all fit, the focused pane stays shown along with as many of its
--- neighbours as fit, left ones first, and the rest are hidden, the way
--- 'mini.files' does. An open agent pane hides every other pane and sits at
--- the left edge.
H.layout = function()
  local wins = vim.tbl_filter(H.is_open, { H.projects.win, H.workspaces.win })
  if H.is_open(H.agents.win) then
    for _, win in ipairs(wins) do
      vim.api.nvim_win_set_config(win, { hide = true })
    end
    wins = { H.agents.win }
  end
  if #wins == 0 then return end
  -- the current window, or the rightmost pane when focus is elsewhere
  local focus = #wins
  for i, win in ipairs(wins) do
    if win == vim.api.nvim_get_current_win() then focus = i end
  end
  -- each pane's width plus its border
  local widths = vim.tbl_map(
    function(win) return vim.api.nvim_win_get_config(win).width + 2 end,
    wins
  )

  local from, to, used = focus, focus, widths[focus]
  while from > 1 and used + widths[from - 1] <= vim.o.columns do
    from = from - 1
    used = used + widths[from]
  end
  while to < #wins and used + widths[to + 1] <= vim.o.columns do
    to = to + 1
    used = used + widths[to]
  end

  local col = 0
  for i, win in ipairs(wins) do
    if i < from or i > to then
      vim.api.nvim_win_set_config(win, { hide = true })
    else
      local row = vim.api.nvim_win_get_config(win).row
      vim.api.nvim_win_set_config(
        win,
        { relative = 'editor', row = row, col = col, hide = false }
      )
      col = col + widths[i]
    end
  end
end

H.close_agents = function()
  local a = H.agents
  if H.is_open(a.win) then vim.api.nvim_win_close(a.win, true) end
  -- its buffer stays in `H.kept`
  a.win = nil
  H.agents = { win = nil, buf = nil, agents = {} }
  H.layout()
end

H.close_workspaces = function()
  H.close_agents()
  if H.is_open(H.workspaces.win) then
    vim.api.nvim_win_close(H.workspaces.win, true)
  end
  -- its buffer stays in `H.kept`
  H.workspaces.win = nil
  H.workspaces = { win = nil, buf = nil, project = nil, names = {} }
  H.layout()
end

H.close = function()
  H.close_workspaces()
  if H.is_open(H.projects.win) then vim.api.nvim_win_close(H.projects.win, true) end
  H.projects = { win = nil, buf = nil, names = {} }
  -- unsynced edits go with the explorer
  for _, kind in pairs(H.kept) do
    for _, pane in pairs(kind) do
      H.forget(pane)
    end
  end
  H.kept = { workspaces = {}, agents = {} }
  if H.timer and not H.timer:is_closing() then
    H.timer:stop()
    H.timer:close()
  end
  H.timer, H.all = nil, {}
  pcall(vim.api.nvim_del_augroup_by_name, 'HueyExplorerLayout')
end

--- Deletes the buffer of a kept pane that is no longer shown.
H.forget = function(pane)
  if pane.buf and vim.api.nvim_buf_is_valid(pane.buf) then
    vim.api.nvim_buf_delete(pane.buf, { force = true })
  end
end

--- The kept pane in `kind` under `key`, unless its buffer is gone.
--- @param kind 'workspaces'|'agents'
H.kept_pane = function(kind, key)
  local pane = H.kept[kind][key]
  if pane and vim.api.nvim_buf_is_valid(pane.buf) then return pane end
  H.kept[kind][key] = nil
end

--- Sets window options shared by every pane.
H.style = function(win)
  -- keep other buffers (`:e`, `<C-o>`, pickers) from opening in a pane
  vim.wo[win].winfixbuf = true
  vim.wo[win][0].wrap = false
  vim.wo[win][0].number = false
  vim.wo[win][0].relativenumber = false
  vim.wo[win][0].signcolumn = 'no'
  vim.wo[win][0].cursorline = true
end

H.map = function(buf, lhs, rhs, desc)
  vim.keymap.set('n', lhs, rhs, { buffer = buf, nowait = true, desc = desc })
end

--- Closes every pane once focus moves to a window that is not one of them, so
--- a float is never left sitting over the window that took focus.
H.close_on_leave = function(buf)
  vim.api.nvim_create_autocmd('WinLeave', {
    buffer = buf,
    desc = 'Close the explorer',
    callback = function()
      vim.schedule(function()
        local cur = vim.api.nvim_get_current_win()
        local panes = { H.projects.win, H.workspaces.win, H.agents.win }
        if not vim.tbl_contains(panes, cur) then H.close() end
      end)
    end,
  })
end

--- Shows the state of `agents` ahead of the text on line `lnum`: the icon of
--- the most urgent one, `·` (idle) when the server runs with none, and blank
--- when there is no server. Marks on a line are hidden when it is deleted,
--- rather than moving to the next line, and come back if the delete is undone.
--- @param running boolean
--- @param agents huey.Agent[]
H.glyph = function(buf, lnum, running, agents)
  local counts = H.counts(agents)
  local state = vim.iter(status.states):find(function(s) return counts[s] end)
  if not state and running then state = 'idle' end
  local chunk = state and { status.icon(state) .. ' ', status.hl[state] }
    or { '  ', 'Comment' }
  vim.api.nvim_buf_set_extmark(buf, H.ns, lnum, 0, {
    virt_text = { chunk },
    virt_text_pos = 'inline',
    invalidate = true,
  })
end

--- The servers to look for agents in: those of |huey.projects|, which name
--- the project and workspace each agent is in, whatever `servers` of
--- |HueyAgents.config| says.
--- @return { project: string, workspace: string, addr: string, label: string }[]
H.servers = function() return projects.servers() end

--- Re-reads every agent from the running servers, waiting for them. For
--- what you just did; the timer reads in the background (`H.refresh()`).
H.fetch = function()
  H.reads = H.reads + 1
  H.all = agents.list(nil, H.servers())
  H.status_count = #H.all
end

--- Agents of `project` from the last read, only those in `workspace` when
--- given, or of every project when `project` is nil.
--- @param project string?
--- @param workspace string?
--- @return huey.Agent[]
H.agents_in = function(project, workspace)
  return vim.tbl_filter(
    function(g)
      return (project == nil or g.server.project == project)
        and (workspace == nil or g.server.workspace == workspace)
    end,
    H.all
  )
end

--- How many of `agents` are in each state. An agent with no status yet
--- counts as idle.
--- @param agents huey.Agent[]
--- @return table<string, integer>
H.counts = function(agents)
  local counts = {}
  for _, g in ipairs(agents) do
    local state = g.status and g.status.state or 'idle'
    counts[state] = (counts[state] or 0) + 1
  end
  return counts
end

--- The tally columns of a pane whose lines count `rows` of agents: one per
--- state some line has, most urgent first, as wide as its widest count, e.g.
--- `⏸12`.
--- @param rows huey.Agent[][]
--- @return { state: string, width: integer }[]
H.tally_columns = function(rows)
  local widths = {}
  for _, agents in ipairs(rows) do
    for state, n in pairs(H.counts(agents)) do
      local width = vim.fn.strdisplaywidth(status.icon(state) .. n)
      widths[state] = math.max(widths[state] or 0, width)
    end
  end
  return vim
    .iter(status.states)
    :filter(function(s) return widths[s] ~= nil end)
    :map(function(s) return { state = s, width = widths[s] } end)
    :totable()
end

--- Virtual text counting `agents` by state in `columns` (see
--- `H.tally_columns()`), e.g. `⏸1 ∿2`. A state `agents` don't have is left
--- blank, so the counts line up with those on other lines. An agent with no
--- status yet counts as idle.
--- @param agents huey.Agent[]
--- @param columns { state: string, width: integer }[]
--- @return string[][]
H.tally = function(agents, columns)
  local counts = H.counts(agents)
  local chunks = {}
  for _, c in ipairs(columns) do
    local n = counts[c.state]
    local text = n and status.icon(c.state) .. n or ''
    local sep = #chunks == 0 and '  ' or ' '
    chunks[#chunks + 1] = { sep .. status.pad(text, c.width), status.hl[c.state] }
  end
  return chunks
end

--- Marks line `lnum` of `buf` from `row`: the state of its agents ahead of the
--- text (see `H.glyph()`), the text highlighted when it is the current one,
--- and after it the tally of its agents and then its path. The text is padded
--- to `layout.text` cells and the tally laid out in `layout.tally`, so every
--- line's tally and path line up. Returns the width the line takes.
--- @param row { text: string, running: boolean, current: boolean, agents: huey.Agent[], path: string }
--- @param layout { text: integer, tally: { state: string, width: integer }[] }
H.decorate = function(buf, lnum, row, layout)
  H.glyph(buf, lnum, row.running, row.agents)
  local virt_text = H.tally(row.agents, layout.tally)
  virt_text[#virt_text + 1] = { '  ' .. row.path, 'Comment' }
  local pad = layout.text - vim.fn.strdisplaywidth(row.text)
  virt_text[1][1] = (' '):rep(pad) .. virt_text[1][1]
  vim.api.nvim_buf_set_extmark(buf, H.ns, lnum, 0, {
    end_col = #row.text,
    hl_group = row.current and 'Title' or nil,
    virt_text = virt_text,
    virt_text_pos = 'eol',
    invalidate = true,
  })
  local detail = table.concat(vim.tbl_map(function(c) return c[1] end, virt_text))
  return 2 + vim.fn.strdisplaywidth(row.text .. detail)
end

--- Marks every line of `buf` from `rows`, as `H.decorate()` does, with the
--- tallies and paths lined up in columns. Returns the width of the widest line.
--- @param rows { text: string, running: boolean, current: boolean, agents: huey.Agent[], path: string }[]
--- @return integer
H.mark_rows = function(buf, rows)
  vim.api.nvim_buf_clear_namespace(buf, H.ns, 0, -1)
  local layout = {
    text = 0,
    tally = H.tally_columns(vim.tbl_map(function(r) return r.agents end, rows)),
  }
  for _, r in ipairs(rows) do
    layout.text = math.max(layout.text, vim.fn.strdisplaywidth(r.text))
  end
  local width = 0
  for i, r in ipairs(rows) do
    width = math.max(width, H.decorate(buf, i - 1, r, layout))
  end
  return width
end

--- Fits `win` to its content, keeping it on screen, and lays the panes out
--- again for its new width.
H.resize = function(win, width, height)
  vim.api.nvim_win_set_config(win, {
    width = math.max(math.min(width + 1, vim.o.columns - 4), 20),
    height = math.max(math.min(height, vim.o.lines - 6), 1),
  })
  -- an edit that adds a line scrolls the window before it grows to fit, which
  -- hides the first line; show it again once every line fits
  local lines = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win))
  if lines <= vim.api.nvim_win_get_height(win) then
    vim.api.nvim_win_call(win, function() vim.fn.winrestview({ topline = 1 }) end)
  end
  H.layout()
end

-- Project pane ---------------------------------------------------------------

--- Connects to the default workspace of the project under the cursor. The
--- pane closes first, so it is not still open when the UI comes back to this
--- server. An edited line names no project, so it does nothing.
H.connect = function()
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local name = H.project_under_cursor()
  if not name then return end
  H.close()
  -- already here; `:connect` to our own server would go nowhere
  if lnum == H.current_index() then return end
  vim.schedule(function() projects.connect(name) end)
end

--- The project on the cursor line, unless the line was edited since it was
--- listed.
--- @return string?
H.project_under_cursor = function()
  local name = H.projects.names[vim.api.nvim_win_get_cursor(0)[1]]
  if name and vim.trim(vim.api.nvim_get_current_line()) == name then return name end
end

--- Lists the projects from the store, dropping any unsynced edits.
--- @param buf integer
--- @return integer width widest line, glyph and path included
H.render_projects = function(buf)
  local list = projects.list()
  local names = vim.tbl_map(function(p) return p.name end, list)
  H.projects.buf = buf
  H.projects.names = names
  H.projects.paths = vim.tbl_map(function(p) return p.path end, list)
  H.projects.running = vim.tbl_map(
    function(name) return projects.status(name) == 'running' end,
    names
  )
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, names)
  vim.bo[buf].modified = false
  return H.mark_projects()
end

--- Marks every line of the project pane, as `H.decorate()` does, from what
--- was last read. Fits the pane to the result.
--- @return integer width widest line, glyph and details included
H.mark_projects = function()
  local p = H.projects
  local current = H.current_index()
  local rows = {}
  for i, name in ipairs(p.names) do
    rows[i] = {
      text = name,
      running = p.running[i],
      current = i == current,
      agents = H.agents_in(name),
      path = vim.fn.fnamemodify(p.paths[i], ':~'),
    }
  end
  local width = H.mark_rows(p.buf, rows)
  p.width = width
  if H.is_open(p.win) then H.resize(p.win, width, #p.names) end
  return width
end

--- Lines of `buf` matched against the `known` names they were listed as. A
--- line whose text is a known name keeps it; the names no line keeps were
--- deleted, and the other lines are new.
--- @param buf integer
--- @param known string[]
--- @return string[] removed, string[] added
H.diff_names = function(buf, known)
  local kept, added = {}, {}
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local name = vim.trim(line)
    if vim.tbl_contains(known, name) then
      kept[name] = true
    elseif name ~= '' and not vim.tbl_contains(added, name) then
      added[#added + 1] = name
    end
  end
  local removed = vim.tbl_filter(function(n) return not kept[n] end, known)
  return removed, added
end

--- What one pane's edits would do: `changes` lists them for the prompt, one
--- `{ action, name }` per line the way 'mini.files' lists them, and `apply`
--- carries them out. `what` names the pane, e.g. `workspaces of beta`.
--- @alias huey.Plan { what: string, changes: string[][], apply: fun() }

--- Asks to apply every change in `plans`. With one pane changed the prompt is
--- titled after it, e.g. `Synchronize workspaces of beta?`; with several,
--- each pane's changes come under its name. True when there is nothing to ask
--- about.
--- @param plans huey.Plan[]
--- @return boolean
H.confirm = function(plans)
  plans = vim.tbl_filter(function(p) return #p.changes > 0 end, plans)
  if #plans == 0 then return true end
  local sections = vim.tbl_map(function(p)
    local lines = vim.tbl_map(
      function(c) return ('  %s │ %s'):format(c[1], c[2]) end,
      p.changes
    )
    local body = table.concat(lines, '\n')
    return #plans == 1 and body or (p.what .. '\n' .. body)
  end, plans)
  local title = #plans == 1 and ('Synchronize %s?'):format(plans[1].what)
    or 'Synchronize?'
  local msg = ('%s\n\n%s'):format(title, table.concat(sections, '\n\n'))
  return vim.fn.confirm(msg, '&Yes\n&No', 1, 'Question') == 1
end

--- Plans removing every project whose line was deleted from the list,
--- stopping its servers. Nothing on disk is touched. The current project is
--- where this nvim runs, so it is not removed. New lines are not projects to
--- add; that takes a folder, which `:HueyProjectAdd` picks.
--- @return huey.Plan
H.plan_projects = function()
  local p = H.projects
  local removed, added = H.diff_names(p.buf, p.names)
  local current = p.names[H.current_index() or 0]
  if vim.tbl_contains(removed, current) then
    vim.notify(
      "explorer: can't remove the current project; kept " .. current,
      vim.log.levels.WARN
    )
    removed = vim.tbl_filter(function(n) return n ~= current end, removed)
  end
  if #added > 0 then
    vim.notify(
      'explorer: adding projects is not supported, use :HueyProjectAdd; ignored '
        .. table.concat(added, ', '),
      vim.log.levels.WARN
    )
  end
  local apply = function()
    for _, name in ipairs(removed) do
      projects.remove(name)
    end
    -- panes right of this one may show a project that is gone
    if vim.tbl_contains(removed, H.agents.project) then H.close_agents() end
    if vim.tbl_contains(removed, H.workspaces.project) then H.close_workspaces() end
  end
  return {
    what = 'projects',
    changes = vim.tbl_map(function(n) return { 'DELETE', n } end, removed),
    apply = apply,
  }
end

--- Applies the edits of every pane, shown or kept, after one prompt, then
--- lists the shown panes afresh. Agents go first and projects last, so a
--- workspace is still there for its agents to stop, and a project for its
--- workspaces to be removed. Declining keeps every edit.
H.synchronize = function()
  local plans = {}
  for _, kind in ipairs({ 'agents', 'workspaces' }) do
    for key in vim.spairs(H.kept[kind]) do
      local pane = H.kept_pane(kind, key)
      if pane then
        local plan = kind == 'agents' and H.plan_agents(pane)
          or H.plan_workspaces(pane)
        plans[#plans + 1] = plan
      end
    end
  end
  plans[#plans + 1] = H.plan_projects()
  if not H.confirm(plans) then return end
  for _, plan in ipairs(plans) do
    plan.apply()
  end
  -- applying may close the focused pane, e.g. the agents of a removed workspace
  local panes = { H.agents.win, H.workspaces.win, H.projects.win }
  if not vim.tbl_contains(panes, vim.api.nvim_get_current_win()) then
    local win = vim.iter(panes):find(H.is_open)
    if win then H.focus(win) end
  end

  -- kept panes off screen have nothing left to keep
  for _, kind in pairs(H.kept) do
    for key, pane in pairs(kind) do
      if pane ~= H.workspaces and pane ~= H.agents then
        H.forget(pane)
        kind[key] = nil
      end
    end
  end
  -- the tallies count the new agents, and a server may have just started
  H.fetch()
  H.render_projects(H.projects.buf)
  if H.is_open(H.workspaces.win) then H.render_workspaces() end
  if H.is_open(H.agents.win) then H.render_agents() end
end

-- Workspace pane -------------------------------------------------------------

--- True when this nvim is in workspace `ws` of project `name`.
H.is_current = function(name, ws)
  local current = projects.current()
  return current ~= nil and current.name == name and current.workspace == ws
end

--- Lists the workspaces of the pane's project from jj or git, dropping any
--- unsynced edits. Returns false when the project has none to list.
--- @return boolean
H.render_workspaces = function()
  local ws = H.workspaces
  local list = projects.workspaces(ws.project)
  if not list then return false end

  ws.names = vim.tbl_map(function(w) return w.name end, list)
  ws.paths = vim.tbl_map(function(w) return w.path end, list)
  ws.running = vim.tbl_map(
    function(w) return projects.status(ws.project, w.name) == 'running' end,
    list
  )
  vim.api.nvim_buf_set_lines(ws.buf, 0, -1, false, ws.names)
  vim.bo[ws.buf].modified = false
  H.mark_workspaces()
  return true
end

--- Marks every line of the workspace pane, as `H.decorate()` does, from what
--- was last read. Fits the pane to the result.
H.mark_workspaces = function()
  local ws = H.workspaces
  local rows = {}
  for i, name in ipairs(ws.names) do
    rows[i] = {
      text = name,
      running = ws.running[i],
      current = H.is_current(ws.project, name),
      agents = H.agents_in(ws.project, name),
      path = vim.fn.fnamemodify(ws.paths[i], ':~'),
    }
  end
  local width = H.mark_rows(ws.buf, rows)
  ws.width = width
  if H.is_open(ws.win) then H.resize(ws.win, width, #ws.names) end
end

--- Splits a new line of the workspace pane at its first `/` into a workspace
--- name and a prompt for an agent to start there, the way 'mini.files' makes
--- a folder and a file in it from `dir/file`. Every later `/` is part of the
--- prompt, so `feature//review` prompts `/review`. The prompt is nil when
--- there is no `/` or nothing follows it.
--- @param line string
--- @return string name, string? prompt
H.split_workspace_line = function(line)
  local name, prompt = line:match('^([^/]*)/(.*)$')
  if not name then return vim.trim(line), nil end
  prompt = vim.trim(prompt)
  return vim.trim(name), prompt ~= '' and prompt or nil
end

--- Plans creating a workspace for every line of workspace pane `ws` that
--- names none yet and removing every one whose line was deleted, the way
--- 'mini.files' synchronizes. A line `<workspace>/<prompt>` also starts an
--- agent with that prompt in the workspace, which may already exist.
--- `default` is the project's own folder and the current workspace is where
--- this nvim runs, so neither is removed.
--- @return huey.Plan
H.plan_workspaces = function(ws)
  local removed, added = H.diff_names(ws.buf, ws.names)

  -- workspaces to create, and the agents to start, as `{ workspace, prompt }`
  local create, start = {}, {}
  for _, line in ipairs(added) do
    local name, prompt = H.split_workspace_line(line)
    if
      not vim.tbl_contains(ws.names, name) and not vim.tbl_contains(create, name)
    then
      create[#create + 1] = name
    end
    if prompt then start[#start + 1] = { name, prompt } end
  end

  local kept = vim.tbl_filter(
    function(n) return n == 'default' or H.is_current(ws.project, n) end,
    removed
  )
  if #kept > 0 then
    vim.notify(
      "explorer: can't remove the default or current workspace; kept "
        .. table.concat(kept, ', '),
      vim.log.levels.WARN
    )
  end
  local delete = vim.tbl_filter(
    function(n) return not vim.tbl_contains(kept, n) end,
    removed
  )

  local changes = {}
  for _, name in ipairs(delete) do
    changes[#changes + 1] = { 'DELETE', name }
  end
  for _, name in ipairs(create) do
    changes[#changes + 1] = { 'CREATE', name }
  end
  for _, s in ipairs(start) do
    changes[#changes + 1] = { 'AGENT ', ('%s: %s'):format(s[1], s[2]) }
  end
  local apply = function()
    for _, name in ipairs(delete) do
      projects.remove_workspace(ws.project, name)
    end
    -- a workspace that failed to create has nowhere to start its agents
    local failed = {}
    for _, name in ipairs(create) do
      if not projects.add_workspace(ws.project, name) then failed[name] = true end
    end
    for _, s in ipairs(start) do
      if not failed[s[1]] then H.start_agent(ws.project, s[1], s[2]) end
    end
    -- an agent pane over a removed workspace lists nothing that still exists
    local a = H.agents
    if a.project == ws.project and vim.tbl_contains(delete, a.workspace) then
      H.close_agents()
    end
  end
  return { what = 'workspaces of ' .. ws.project, changes = changes, apply = apply }
end

--- The workspace on the cursor line, unless the line was edited since it was
--- listed.
--- @return string?
H.workspace_under_cursor = function()
  local name = H.workspaces.names[vim.api.nvim_win_get_cursor(0)[1]]
  if name and vim.trim(vim.api.nvim_get_current_line()) == name then return name end
end

--- Connects to the server of the workspace under the cursor, starting it if
--- needed. A line that is not synced yet names no workspace, so it does
--- nothing.
H.connect_workspace = function()
  local project, name = H.workspaces.project, H.workspace_under_cursor()
  if not name then return end
  H.close()
  -- already here; `:connect` to our own server would go nowhere
  if H.is_current(project, name) then return end
  vim.schedule(function() projects.connect(project, name) end)
end

--- Shows jjui or lazygit in the server of workspace `ws` of `project`, as
--- `projects.open_vcs_ui()` does. The panes close first so it opens in a
--- regular window when that server is this one.
H.vcs_ui_in = function(project, ws)
  H.close()
  vim.schedule(function() projects.open_vcs_ui(project, ws) end)
end

--- Shows jjui or lazygit in the default workspace of the project under the cursor.
H.vcs_ui_project = function()
  local name = H.project_under_cursor()
  if name then H.vcs_ui_in(name, 'default') end
end

--- Shows jjui or lazygit in the workspace under the cursor.
H.vcs_ui_workspace = function()
  local name = H.workspace_under_cursor()
  if name then H.vcs_ui_in(H.workspaces.project, name) end
end

--- Fits the window of `pane` to its lines as they are now, never narrower
--- than it was last listed.
H.fit = function(pane)
  if not H.is_open(pane.win) then return end
  local width = pane.width or 0
  for _, l in ipairs(vim.api.nvim_buf_get_lines(pane.buf, 0, -1, false)) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  H.resize(pane.win, width, vim.api.nvim_buf_line_count(pane.buf))
end

--- Grows the window of `pane` with its lines as they are typed, so new lines
--- are not scrolled out of view.
H.grow_with_edits = function(pane)
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    buffer = pane.buf,
    callback = function() H.fit(pane) end,
  })
end

--- Makes the workspace pane of project `name` and lists its workspaces.
--- Returns nil when it is in no jj or git repo.
--- @return table?
H.new_workspaces = function(name)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, 'huey://workspaces/' .. name)
  -- kept when the pane closes, for its edits; see `H.kept`
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].filetype = 'hueyexplorer'
  H.workspaces = { buf = buf, project = name, names = {} }
  if not H.render_workspaces() then
    vim.api.nvim_buf_delete(buf, { force = true })
    H.workspaces = { names = {} }
    vim.notify(
      ('explorer: %s is not in a jj or git repo'):format(name),
      vim.log.levels.WARN
    )
    return
  end
  H.kept.workspaces[name] = H.workspaces

  H.map(buf, '<CR>', H.connect_workspace, 'Connect to workspace')
  H.map(buf, '=', H.synchronize, 'Synchronize')
  H.map(buf, 'l', H.open_agents, 'Agents')
  H.map(buf, 'J', H.vcs_ui_workspace, 'jjui or lazygit in workspace')
  H.map(buf, '<Tab>', H.show_project_agents, 'Agents of the project')
  H.map(buf, 'h', H.back, 'Back to projects')
  H.map(buf, 'q', H.close, 'Close')
  H.grow_with_edits(H.workspaces)
  H.close_on_leave(buf)
  return H.workspaces
end

--- Opens the workspace pane right of the project pane, for the project under
--- the cursor. A pane opened before with unsynced edits comes back with them;
--- otherwise the workspaces are listed afresh.
H.open_workspaces = function()
  local name = H.project_under_cursor()
  if not name then return end
  H.close_workspaces()

  local ws = H.kept_pane('workspaces', name)
  if ws then
    H.workspaces = ws
    if H.is_unedited(ws.buf, ws.names) then H.render_workspaces() end
  elseif not H.new_workspaces(name) then
    return
  end
  local buf = H.workspaces.buf

  local left = vim.api.nvim_win_get_config(H.projects.win)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = left.row,
    -- `H.layout()` moves it right of the project pane
    col = 0,
    width = 20,
    height = 1,
    title = ' Workspaces ',
  })
  H.workspaces.win = win
  H.fit(H.workspaces)
  H.style(win)
end

-- Agent pane -----------------------------------------------------------------

--- Starts an agent with `prompt` in workspace `ws` of `project`, starting
--- the workspace's server first if needed.
H.start_agent = function(project, ws, prompt)
  local addr = projects.ensure(project, ws)
  if addr then agents.add(addr, prompt) end
end

--- True when the pane lists one workspace, so new lines can start agents
--- there. A pane over several workspaces has nowhere to start one, though its
--- lines can still be deleted.
H.can_start_agents = function() return H.agents.workspace ~= nil end

-- Longest an agent's line and its dimmed prompt get, so a long title or
-- prompt does not stretch the pane across the screen
local agent_max_width = 50
local prompt_max_width = 30

--- `text` cut to `max` display cells, ending in an ellipsis when cut.
H.truncate = function(text, max)
  if vim.fn.strdisplaywidth(text) <= max then return text end
  local cut = text
  while vim.fn.strdisplaywidth(cut) > max - 1 do
    cut = vim.fn.strcharpart(cut, 0, vim.fn.strchars(cut) - 1)
  end
  return cut .. '…'
end

--- Columns shown ahead of an agent's line: its icon and state, how long it
--- has been in that state, how long it has been running, and the workspace it
--- runs in when `widths.workspace` is set. Padded to `widths` so the lines
--- below each other line up.
--- @param g huey.Agent
--- @param widths { state: integer, workspace: integer? }
--- @param now integer epoch seconds
--- @return [string, string][] chunks
H.agent_columns = function(g, widths, now)
  local st = g.status
  local hl = st and status.hl[st.state] or 'Comment'
  local chunks = { { g.icon .. ' ', hl } }
  if widths.state > 0 then
    local state = st and status.state(st) or ''
    local since = function(t) return ('%3s'):format(t and status.ago(now - t) or '') end
    chunks[#chunks + 1] = { status.pad(state, widths.state) .. ' ', hl }
    chunks[#chunks + 1] = {
      since(st and st.changed) .. ' ' .. since(st and st.started) .. '  ',
      'Comment',
    }
  end
  if widths.workspace then
    local label = g.server.label
    chunks[#chunks + 1] =
      { status.pad(label, widths.workspace) .. '  ', 'Directory' }
  end
  return chunks
end

--- Why `g` is blocked on one line, or '' when it is not blocked.
--- @param g huey.Agent
--- @return string
H.blocked_msg = function(g)
  local st = g.status
  if not st or st.state ~= 'blocked' or not st.msg then return '' end
  return (st.msg:gsub('%c', ' '))
end

--- Columns shown after an agent's line: why it is blocked, then the prompt it
--- started with once that differs from the line. Padded to `widths.line` and
--- `widths.msg` so they line up with the other agents' columns. Empty when
--- there is neither.
--- @param g huey.Agent
--- @param widths { line: integer, msg: integer }
--- @return [string, string][] chunks
H.agent_details = function(g, widths)
  local msg = H.blocked_msg(g)
  local prompt = g.prompt
    and g.prompt ~= g.text
    and H.truncate(g.prompt, prompt_max_width)
  local chunks = {}
  -- a blank reason still takes its column when a prompt follows it
  if msg ~= '' or (prompt and widths.msg > 0) then
    chunks[#chunks + 1] = { '  ' .. status.pad(msg, widths.msg), 'DiagnosticWarn' }
  end
  if prompt then chunks[#chunks + 1] = { '  ' .. prompt, 'Comment' } end
  if #chunks > 0 then
    local pad = widths.line - vim.fn.strdisplaywidth(g.line)
    chunks[1][1] = (' '):rep(pad) .. chunks[1][1]
  end
  return chunks
end

--- Lists the pane's agents from the last read, dropping any unsynced edits. A
--- line shows what the agent says it is working on, or its prompt until it
--- says. Ahead of it come the columns of `H.agent_columns()`, and after it why
--- the agent is blocked and the prompt it started with, dimmed, once that
--- differs from the line. Long lines and prompts are cut short; `line` is what
--- each agent's line shows.
H.render_agents = function()
  local a = H.agents
  a.agents = H.agents_in(a.project, a.workspace)
  local single = H.can_start_agents()
  local now = os.time()
  -- `line` and `msg` are the widest agent line and blocked reason, so what
  -- follows them lines up
  local widths =
    { state = 0, workspace = not single and 0 or nil, line = 0, msg = 0 }
  for _, g in ipairs(a.agents) do
    g.line = H.truncate(g.text, agent_max_width)
    widths.line = math.max(widths.line, vim.fn.strdisplaywidth(g.line))
    widths.msg = math.max(widths.msg, vim.fn.strdisplaywidth(H.blocked_msg(g)))
    if g.status then
      widths.state = math.max(widths.state, #status.state(g.status))
    end
    if widths.workspace then
      widths.workspace =
        math.max(widths.workspace, vim.fn.strdisplaywidth(g.server.label))
    end
  end

  vim.api.nvim_buf_clear_namespace(a.buf, H.ns, 0, -1)
  -- a re-list is not an edit to undo
  local undolevels = vim.bo[a.buf].undolevels
  vim.bo[a.buf].undolevels = -1
  vim.api.nvim_buf_set_lines(
    a.buf,
    0,
    -1,
    false,
    vim.tbl_map(function(g) return g.line end, a.agents)
  )
  vim.bo[a.buf].undolevels = undolevels
  vim.bo[a.buf].modified = false

  local width = 0
  for i, g in ipairs(a.agents) do
    local columns = H.agent_columns(g, widths, now)
    vim.api.nvim_buf_set_extmark(a.buf, H.ns, i - 1, 0, {
      virt_text = columns,
      virt_text_pos = 'inline',
      invalidate = true,
    })
    local chunks = H.agent_details(g, widths)
    if #chunks > 0 then
      vim.api.nvim_buf_set_extmark(a.buf, H.ns, i - 1, 0, {
        virt_text = chunks,
        virt_text_pos = 'eol',
        invalidate = true,
      })
    end
    local all = vim.list_extend(vim.list_extend({}, columns), chunks)
    local line = table.concat(vim.tbl_map(function(c) return c[1] end, all))
    width = math.max(width, vim.fn.strdisplaywidth(g.line .. line))
  end
  if #a.agents == 0 and not single then
    vim.api.nvim_buf_set_extmark(a.buf, H.ns, 0, 0, {
      virt_text = { { 'no agents running', 'Comment' } },
      virt_text_pos = 'eol',
    })
  end
  -- room to type a prompt in an empty pane
  a.width = math.max(width, 30)
  if H.is_open(a.win) then H.resize(a.win, a.width, math.max(#a.agents, 1)) end
end

--- The agent on the cursor line, unless the line was edited since it was
--- listed.
--- @return huey.Agent?
H.agent_under_cursor = function()
  local a = H.agents
  if not H.is_open(a.win) then return end
  local lnum = vim.api.nvim_win_get_cursor(a.win)[1]
  local agent = a.agents[lnum]
  local line = vim.api.nvim_buf_get_lines(a.buf, lnum - 1, lnum, false)[1]
  if agent and line == agent.line then return agent end
end

--- Plans starting an agent for every line of agent pane `a` that matches none
--- listed, with the line as its prompt, and stopping every agent whose line
--- was deleted. Starting one starts the pane's server if it was not running.
--- Agents can share a line's text, so lines are matched by count: with two
--- lines alike and one deleted, the later agent is the one stopped.
--- @return huey.Plan
H.plan_agents = function(a)
  -- a pane over several workspaces has nowhere to start one
  local single = a.workspace ~= nil
  -- how many listed agents each line can still match
  local left, create = {}, {}
  for _, g in ipairs(a.agents) do
    left[g.line] = (left[g.line] or 0) + 1
  end
  for _, line in ipairs(vim.api.nvim_buf_get_lines(a.buf, 0, -1, false)) do
    local prompt = vim.trim(line)
    if (left[prompt] or 0) > 0 then
      left[prompt] = left[prompt] - 1
    elseif prompt ~= '' and not vim.tbl_contains(create, prompt) then
      create[#create + 1] = prompt
    end
  end
  local removed = {}
  for i = #a.agents, 1, -1 do
    local g = a.agents[i]
    if (left[g.line] or 0) > 0 then
      left[g.line] = left[g.line] - 1
      table.insert(removed, 1, g)
    end
  end

  if #create > 0 and not single then
    vim.notify(
      'explorer: agents start in one workspace, open its agents with l; ignored '
        .. table.concat(create, ', '),
      vim.log.levels.WARN
    )
    create = {}
  end

  local changes = {}
  for _, g in ipairs(removed) do
    local where = single and '' or ('  (%s)'):format(g.server.label)
    changes[#changes + 1] = { 'DELETE', g.text .. where }
  end
  for _, prompt in ipairs(create) do
    changes[#changes + 1] = { 'CREATE', prompt }
  end
  local apply = function()
    for _, g in ipairs(removed) do
      agents.remove(g)
    end
    for _, prompt in ipairs(create) do
      H.start_agent(a.project, a.workspace, prompt)
    end
  end
  return { what = 'agents of ' .. a.label, changes = changes, apply = apply }
end

--- Shows the terminal of the agent under the cursor, connecting to its server
--- when it is another one. A line that is not synced yet does nothing.
H.open_agent = function()
  local agent = H.agent_under_cursor()
  if not agent then return end
  H.close()
  vim.schedule(function() agents.open(agent) end)
end

--- Lines of agent pane `a` as last listed.
--- @return string[]
H.agent_lines = function(a)
  return vim.tbl_map(function(g) return g.line end, a.agents)
end

--- Makes the agent pane `label` over `project` and `workspace` and lists its
--- agents.
H.new_agents_pane = function(project, workspace, label)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, 'huey://agents/' .. label)
  -- kept when the pane closes, for its edits; see `H.kept`
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].filetype = 'hueyexplorer'
  H.agents = {
    buf = buf,
    project = project,
    workspace = workspace,
    label = label,
    agents = {},
  }
  H.kept.agents[label] = H.agents
  H.render_agents()

  H.map(buf, '<CR>', H.open_agent, 'Open agent')
  H.map(buf, '=', H.synchronize, 'Synchronize')
  H.map(buf, 'h', H.back_from_agents, 'Back')
  H.map(buf, 'q', H.close, 'Close')
  -- jjui and lazygit are per workspace, not per agent; also keeps J from joining lines
  H.map(buf, 'J', '<Nop>', 'Nothing')
  if workspace == nil then
    -- a pane over several workspaces is reached with <Tab>, which swaps back
    H.map(buf, '<Tab>', H.back_from_agents, 'Back')
  else
    -- agent panes are the last level; <Tab> would otherwise jump in the jumplist
    H.map(buf, '<Tab>', '<Nop>', 'Nothing')
  end
  H.grow_with_edits(H.agents)
  H.close_on_leave(buf)
end

--- Opens an agent pane from the current pane and focuses it. `project` and
--- `workspace` narrow it as described at `H.agents`. Its title names the
--- workspace or project it lists, e.g. `Agents - cloud/default`. A pane
--- opened before with unsynced edits comes back with them; otherwise the
--- agents are listed afresh.
--- @param project string?
--- @param workspace string?
H.open_agents_pane = function(project, workspace)
  local parent = vim.api.nvim_get_current_win()
  local label
  if workspace then
    label = projects.label(project, workspace)
  else
    label = (project and project .. '/' or '') .. '*'
  end

  local a = H.kept_pane('agents', label)
  if a then
    H.agents = a
    if H.is_unedited(a.buf, H.agent_lines(a)) then H.render_agents() end
  else
    H.new_agents_pane(project, workspace, label)
  end
  H.agents.parent = parent
  local buf = H.agents.buf

  local left = vim.api.nvim_win_get_config(parent)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = left.row,
    col = 0,
    width = 20,
    height = 1,
    -- names `default` too, unlike `label`
    title = project and (' Agents - %s/%s '):format(project, workspace or '*')
      or ' Agents ',
  })
  H.agents.win = win
  H.fit(H.agents)
  H.style(win)
end

--- Opens the agent pane right of the workspace pane, for the workspace under
--- the cursor. Unsynced lines name no workspace yet, so they do nothing.
H.open_agents = function()
  local name = H.workspace_under_cursor()
  if not name then return end
  H.close_agents()
  H.open_agents_pane(H.workspaces.project, name)
end

--- Swaps the project pane for the agents of every project, closing the
--- workspace pane.
H.show_all_agents = function()
  H.close_workspaces()
  H.open_agents_pane()
end

--- Swaps the workspace pane for the agents of every workspace of its project,
--- closing the agents of a single workspace if open.
H.show_project_agents = function()
  H.close_agents()
  H.open_agents_pane(H.workspaces.project)
end

--- Returns to the pane the agent pane opened from, closing it.
H.back_from_agents = function()
  local parent = H.agents.parent
  if H.is_open(parent) then H.focus(parent) end
  H.close_agents()
end

--- Returns to the project pane, closing the workspace pane.
H.back = function()
  if H.is_open(H.projects.win) then H.focus(H.projects.win) end
  H.close_workspaces()
end

--- True when `buf` still shows exactly the `listed` lines, so a redraw drops
--- no edits. 'modified' is never set in a scratch buffer.
--- @param listed string[]
H.is_unedited = function(buf, listed)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  -- an empty pane still has its one empty line
  if #listed == 0 then return #lines == 1 and lines[1] == '' end
  return vim.deep_equal(lines, listed)
end

--- True when `pane` is open and has no unsynced edits.
--- @param listed string[]
H.is_untouched = function(pane, listed)
  return H.is_open(pane.win) and H.is_unedited(pane.buf, listed)
end

--- Re-reads the agents in the background and redraws every pane with them
--- when they arrive, so tallies, states and times stay current. Never waits
--- on the servers, so a slow or hung one can't freeze the editor, and starts
--- no read while one is still out.
H.refresh = function()
  if not H.is_open(H.projects.win) then return H.close() end
  if H.reading then return end
  H.reading = true
  H.reads = H.reads + 1
  local read = H.reads
  agents.list(function(list)
    H.reading = false
    -- closed meanwhile, or overtaken by a newer read
    if read ~= H.reads or not H.is_open(H.projects.win) then return end
    H.all = list
    H.status_count = #list
    H.redraw()
  end, H.servers())
end

--- Redraws every pane from the agents last read. Waits while a pane is being
--- typed in or has unsynced edits, so they are never dropped. The agent pane
--- keeps the cursor on the agent it was on.
H.redraw = function()
  if vim.api.nvim_get_mode().mode:sub(1, 1) ~= 'n' then return end
  if H.is_untouched(H.projects, H.projects.names) then H.mark_projects() end
  if H.is_untouched(H.workspaces, H.workspaces.names) then H.mark_workspaces() end

  local a = H.agents
  if not H.is_untouched(a, H.agent_lines(a)) then return end
  local was = H.agent_under_cursor()
  H.render_agents()
  for i, g in ipairs(was and a.agents or {}) do
    if g.server.addr == was.server.addr and g.bufnr == was.bufnr then
      vim.api.nvim_win_set_cursor(a.win, { i, 0 })
    end
  end
end

--- Opens the project pane in the top left corner, with the cursor on the
--- current project. Focuses it when it is already open.
HueyExplorer.open = function()
  if H.is_open(H.projects.win) then
    -- an open agent pane would keep it hidden
    H.close_agents()
    -- it may have been hidden to make room for panes right of it
    H.focus(H.projects.win)
    return H.layout()
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, 'huey://projects')
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].filetype = 'hueyexplorer'
  H.fetch()
  local width = H.render_projects(buf)
  local count = #H.projects.names

  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = 1,
    col = 0,
    width = 20,
    height = 1,
    title = ' Projects ',
  })
  H.projects.win = win
  H.resize(win, width, count)
  H.style(win)
  vim.api.nvim_win_set_cursor(
    win,
    { math.min(H.current_index() or 1, math.max(count, 1)), 0 }
  )

  H.map(buf, '<CR>', H.connect, 'Connect to project')
  H.map(buf, '=', H.synchronize, 'Synchronize')
  H.map(buf, 'l', H.open_workspaces, 'Workspaces')
  H.map(buf, 'J', H.vcs_ui_project, 'jjui or lazygit in default workspace')
  H.map(buf, '<Tab>', H.show_all_agents, 'Agents of every project')
  H.map(buf, 'q', H.close, 'Close')
  H.map(buf, '<Esc>', H.close, 'Close')
  H.grow_with_edits(H.projects)
  H.close_on_leave(buf)
  vim.api.nvim_create_autocmd('VimResized', {
    group = vim.api.nvim_create_augroup('HueyExplorerLayout', { clear = true }),
    desc = 'Lay out the explorer panes again',
    callback = H.layout,
  })

  H.timer = assert(vim.uv.new_timer())
  H.timer:start(refresh_ms, refresh_ms, vim.schedule_wrap(H.refresh))
end

--- Opens the explorer on the agents of every project, with the project pane
--- hidden behind them. Reopens it when it is already open.
HueyExplorer.open_agents = function()
  H.close()
  HueyExplorer.open()
  H.open_agents_pane()
end

--- Opens the explorer on the workspaces of the current project, with the
--- cursor on the current workspace. Outside a project it only says so.
--- Reopens it when it is already open.
HueyExplorer.open_workspaces = function()
  if not H.current_index() then
    return vim.notify(
      'explorer: not in a project: start nvim in a project folder, or add this one with :HueyProjectAdd',
      vim.log.levels.WARN
    )
  end
  H.close()
  HueyExplorer.open()
  H.open_workspaces()
  local ws = H.workspaces
  if not H.is_open(ws.win) then return end
  local current = projects.current().workspace
  for i, name in ipairs(ws.names) do
    if name == current then vim.api.nvim_win_set_cursor(ws.win, { i, 0 }) end
  end
end

--- Agent count shown by `HueyExplorer.statusline()`, and the timer that re-reads
--- it. The explorer also updates the count while it is open.
H.status_count = 0
H.status_timer = nil

local status_refresh_ms = 5000

-- Async so a hung or slow server never freezes the editor; skips a round
-- while the previous one is still waiting on answers.
H.status_fetching = false

H.status_fetch = function()
  if H.status_fetching then return end
  H.status_fetching = true
  agents.list(function(list)
    H.status_fetching = false
    local n = #list
    if n == H.status_count then return end
    H.status_count = n
    vim.cmd.redrawstatus({ bang = true })
  end, H.servers())
end

--- Statusline section: an icon and the number of agents in every running
--- server, e.g. '󰚩 3'. Empty when there are none. The count is read in the
--- background every few seconds, so this is cheap to call on every redraw.
--- @return string
HueyExplorer.statusline = function()
  if not H.status_timer then
    H.status_timer = assert(vim.uv.new_timer())
    H.status_timer:start(0, status_refresh_ms, vim.schedule_wrap(H.status_fetch))
  end
  if H.status_count == 0 then return '' end
  return '󰚩 ' .. H.status_count
end

--- Module setup
---
--- Only creates the global table `HueyExplorer`; the explorer works without
--- it. See |huey.explorer| for what to set up first.
---
---@usage >lua
---   require('huey.explorer').setup()
--- <
HueyExplorer.setup = function() _G.HueyExplorer = HueyExplorer end

HueyExplorer.H = H

return HueyExplorer
