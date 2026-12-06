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
--- Each line remembers what it was listed as, so a line you move (`ddp`) is
--- still the same project, workspace or agent, and of two lines that read the
--- same, the one you delete is the one that goes.
---
--- Projects pane:
--- - Delete a line: drop the project from the list. Its servers stop, taking
---   their agents with them; nothing on disk is touched. Pinned projects and
---   the current one stay.
--- - Adding projects here is not supported: use `:HueyProjectAdd`.
--- - Renaming one isn't either: an edited line keeps its project. Rename it
---   in the `store` of |HueyProjects.config|.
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
--- - Add `/prompt` to a workspace's line: start an agent in it.
--- - Rename a line: delete the old workspace and create the new one.
---
--- Agents pane of one workspace:
--- - Add a line: start `agent_cmd` (see |HueyAgents.config|) with the line
---   as its prompt, in a new terminal of that workspace's server, starting
---   the server if needed. What the server shows does not change. The agent is listed with its prompt until it reports a
---   status.
--- - Delete a line: delete the agent's terminal buffer, which stops it.
--- - An edited line keeps its agent.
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
---    attached to. To list agents it sends a msgpack-RPC `nvim_exec_lua`
---    request over every socket in `server_dir`. The chunk runs in that server
---    and returns its terminal buffers with their |huey.term| status, terminal
---    title and starting prompt. Requests go out at once without blocking and
---    give up after 2 seconds, so a hung server cannot freeze the editor. A
---    server that does not answer counts as not running.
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

-- Decorations: glyphs, tallies, paths
H.ns = vim.api.nvim_create_namespace('HueyExplorer')
-- One mark per listed line, whose id is the line's place in `pane.rows`: it
-- follows the line through edits, so `H.diff()` knows which line is which
H.id_ns = vim.api.nvim_create_namespace('HueyExplorerIds')

-- Data ------------------------------------------------------------------------

--- What the panes show, read once per refresh rather than once per line.
--- `running` holds the labels (see |HueyProjects.label()|) of the servers
--- that answered the last read, `running_projects` their project names.
--- Agents are indexed by their server's label and by project. `current` is
--- the label of the workspace this nvim is in.
--- @class huey.ExplorerModel
--- @field agents huey.Agent[]
--- @field by_label table<string, huey.Agent[]>
--- @field by_project table<string, huey.Agent[]>
--- @field running table<string, true>
--- @field running_projects table<string, true>
--- @field current { name: string, index: integer, label: string }?
H.model = nil

--- A floating pane. `rows` is what each line stood for when the pane was last
--- listed: `text` the line as listed, `item` the project, workspace or agent.
--- Panes open in levels, left to right: projects, then the workspaces of
--- `project`, then the agents of `workspace` of `project` (every workspace of
--- `project` without `workspace`, every project without either). An agent
--- pane opens from the pane in window `parent` and hides every pane left of
--- it until it closes.
--- @class huey.Pane
--- @field kind 'projects'|'workspaces'|'agents'
--- @field buf integer
--- @field win integer?
--- @field rows { text: string, item: table }[]
--- @field width integer?
--- @field project string?
--- @field workspace string?
--- @field label string? agent panes: what they list, e.g. `beta/*`
--- @field parent integer? agent panes: the window they opened from

--- The pane open at each level, if any.
--- @type table<'projects'|'workspaces'|'agents', huey.Pane>
H.panes = {}
H.levels = { 'projects', 'workspaces', 'agents' }

--- Every workspace pane by project and agent pane by label opened since the
--- explorer opened, shown or not, so edits made in one are not lost when you
--- move to another and the next `=` applies them. Their buffers are deleted
--- when the explorer closes.
H.kept = { workspaces = {}, agents = {} }

--- The timer that re-reads the agents while the explorer is open.
H.timer = nil

--- True while the timer's read is waiting on the servers, so a slow one never
--- stacks up reads. Each read bumps `H.reads`, so a background read that a
--- newer one overtook is dropped.
H.reading = false
H.reads = 0

local refresh_ms = 1000

H.is_open = function(win) return win ~= nil and vim.api.nvim_win_is_valid(win) end

--- The window of the pane at level `kind`, if it is open.
H.win_of = function(kind)
  local pane = H.panes[kind]
  return pane and H.is_open(pane.win) and pane.win or nil
end

--- Windows of the open panes, left to right.
--- @return integer[]
H.wins = function()
  local out = {}
  for _, kind in ipairs(H.levels) do
    out[#out + 1] = H.win_of(kind)
  end
  return out
end

-- Model -----------------------------------------------------------------------

--- The servers to look for agents in: those of |huey.projects|, which name
--- the project and workspace each agent is in, whatever `servers` of
--- |HueyAgents.config| says. Not probed: the read itself says which answer.
--- @return { project: string, workspace: string, addr: string, label: string }[]
H.servers = function() return projects.servers({ probe = false }) end

--- Builds `H.model` from a read of `servers`.
--- @param list huey.Agent[]
--- @param answered table<string, true>? addresses that answered
H.set_model = function(servers, list, answered)
  answered = answered or {}
  local m = {
    agents = list,
    by_label = {},
    by_project = {},
    running = {},
    running_projects = {},
  }
  for _, s in ipairs(servers) do
    if answered[s.addr] then
      m.running[s.label] = true
      m.running_projects[s.project] = true
    end
  end
  for _, g in ipairs(list) do
    local label = g.server.label or g.server.addr
    m.by_label[label] = m.by_label[label] or {}
    table.insert(m.by_label[label], g)
    if g.server.project then
      m.by_project[g.server.project] = m.by_project[g.server.project] or {}
      table.insert(m.by_project[g.server.project], g)
    end
  end
  local current = projects.current()
  if current then
    m.current = {
      name = current.name,
      index = current.index,
      label = projects.label(current.name, current.workspace),
    }
  end
  H.model = m
  H.status_count = #list
end

--- Re-reads every agent from the servers, waiting for them. For what you just
--- did; the timer reads in the background (`H.refresh()`).
H.fetch = function()
  H.reads = H.reads + 1
  local servers = H.servers()
  local list, answered = agents.list(nil, servers)
  H.set_model(servers, list or {}, answered)
end

--- Agents of `project` from the last read, only those in `workspace` when
--- given, or of every project when `project` is nil.
--- @param project string?
--- @param workspace string?
--- @return huey.Agent[]
H.agents_in = function(project, workspace)
  local m = H.model
  if not project then return m.agents end
  if not workspace then return m.by_project[project] or {} end
  return m.by_label[projects.label(project, workspace)] or {}
end

--- Place of the current project in `projects.list()`, or nil outside one.
--- @return integer?
H.current_index = function() return H.model.current and H.model.current.index end

--- True when workspace `ws` of project `name` is the one this nvim is in.
H.is_current = function(name, ws)
  local current = H.model.current
  return current ~= nil and current.label == projects.label(name, ws)
end

-- Layout ----------------------------------------------------------------------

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
  local wins = H.wins()
  local agents_win = H.win_of('agents')
  if agents_win then
    for _, win in ipairs(wins) do
      if win ~= agents_win then vim.api.nvim_win_set_config(win, { hide = true }) end
    end
    wins = { agents_win }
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

--- Closes the pane at level `kind` and every one right of it. Workspace and
--- agent panes stay in `H.kept`, with their edits.
--- @param kind 'projects'|'workspaces'|'agents'
H.close_from = function(kind)
  local closing = false
  for _, k in ipairs(H.levels) do
    closing = closing or k == kind
    local pane = H.panes[k]
    if closing and pane then
      if H.is_open(pane.win) then vim.api.nvim_win_close(pane.win, true) end
      pane.win = nil
      H.panes[k] = nil
    end
  end
  H.layout()
end

H.close_agents = function() H.close_from('agents') end
H.close_workspaces = function() H.close_from('workspaces') end

H.close = function()
  H.close_from('projects')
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
  H.timer, H.model = nil, nil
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

--- A new pane at level `kind` over a scratch buffer named `name`. The
--- projects pane is wiped with its window; the others are kept, for their
--- edits (see `H.kept`).
--- @return huey.Pane
H.new_pane = function(kind, name, fields)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, name)
  vim.bo[buf].bufhidden = kind == 'projects' and 'wipe' or 'hide'
  vim.bo[buf].filetype = 'hueyexplorer'
  return vim.tbl_extend('force', { kind = kind, buf = buf, rows = {} }, fields or {})
end

--- Opens `pane` in a float on the row of window `left` (the top row without
--- one) and makes it the pane of its level.
H.show = function(pane, left, title)
  local row = left and vim.api.nvim_win_get_config(left).row or 1
  pane.win = vim.api.nvim_open_win(pane.buf, true, {
    relative = 'editor',
    row = row,
    -- `H.layout()` moves it right of the panes left of it
    col = 0,
    width = 20,
    height = 1,
    title = title,
  })
  H.panes[pane.kind] = pane
  H.fit(pane)
  H.style(pane.win)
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
        if not vim.tbl_contains(H.wins(), vim.api.nvim_get_current_win()) then
          H.close()
        end
      end)
    end,
  })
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

--- Fits the window of `pane` to its lines as they are now, edits included.
H.fit = function(pane)
  if not H.is_open(pane.win) then return end
  local width = pane.width or 0
  for _, l in ipairs(vim.api.nvim_buf_get_lines(pane.buf, 0, -1, false)) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  H.resize(pane.win, width, vim.api.nvim_buf_line_count(pane.buf))
end

H.grow_with_edits = function(pane)
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    buffer = pane.buf,
    callback = function() H.fit(pane) end,
  })
end

-- Lines -----------------------------------------------------------------------

--- Lists `rows` in `pane`, one line each, dropping any unsynced edits, and
--- marks each line with its row (see `H.id_ns`). A re-list is not an edit to
--- undo.
--- @param rows { text: string, item: table }[]
H.set_rows = function(pane, rows)
  local buf = pane.buf
  pane.rows = rows
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  vim.api.nvim_buf_clear_namespace(buf, H.id_ns, 0, -1)
  vim.api.nvim_buf_set_lines(
    buf,
    0,
    -1,
    false,
    vim.tbl_map(function(r) return r.text end, rows)
  )
  for i = 1, #rows do
    vim.api.nvim_buf_set_extmark(
      buf,
      H.id_ns,
      i - 1,
      0,
      { id = i, invalidate = true }
    )
  end
  vim.bo[buf].undolevels = undolevels
  vim.bo[buf].modified = false
end

--- Matches the lines of `pane` to the rows it listed. A line is its row's
--- while it carries the row's mark, whatever its text now. A line with no
--- mark that reads as a row whose own line is gone is that row put back, as
--- `ddp` does: a deleted line takes its mark with it.
---
--- Returns, by line, the row each is (nil for a new one) and its trimmed text,
--- and the rows no line is, which were deleted. A blank line is no row.
--- @return { row: { text: string, item: table }?, text: string }[] lines
--- @return { text: string, item: table }[] removed
H.diff = function(pane)
  local lines =
    vim.tbl_map(vim.trim, vim.api.nvim_buf_get_lines(pane.buf, 0, -1, false))
  local out, claimed = {}, {}
  for i, text in ipairs(lines) do
    out[i] = { text = text }
  end
  local marks =
    vim.api.nvim_buf_get_extmarks(pane.buf, H.id_ns, 0, -1, { details = true })
  for _, m in ipairs(marks) do
    local row, line = pane.rows[m[1]], out[m[2] + 1]
    if row and line and not m[4].invalid and line.text ~= '' then
      if not line.row and not claimed[row] then
        line.row, claimed[row] = row, true
      end
    end
  end
  for _, line in ipairs(out) do
    if not line.row and line.text ~= '' then
      for _, row in ipairs(pane.rows) do
        if not claimed[row] and row.text == line.text then
          line.row, claimed[row] = row, true
          break
        end
      end
    end
  end
  local removed = vim.tbl_filter(function(r) return not claimed[r] end, pane.rows)
  return out, removed
end

--- The new lines of a diff, without blanks and repeats.
--- @return string[]
H.added = function(lines)
  local out = {}
  for _, line in ipairs(lines) do
    if not line.row and line.text ~= '' and not vim.tbl_contains(out, line.text) then
      out[#out + 1] = line.text
    end
  end
  return out
end

--- The row on the cursor line of `pane`, unless the line was edited since it
--- was listed.
H.row_under_cursor = function(pane)
  if not pane or not H.is_open(pane.win) then return end
  local lines = H.diff(pane)
  local line = lines[vim.api.nvim_win_get_cursor(pane.win)[1]]
  if line and line.row and line.row.text == line.text then return line.row end
end

--- True when `pane` still shows the lines it listed.
H.is_unedited = function(pane)
  local lines = vim.api.nvim_buf_get_lines(pane.buf, 0, -1, false)
  -- an empty pane still has its one empty line
  if #pane.rows == 0 then return #lines == 1 and lines[1] == '' end
  return vim.deep_equal(lines, vim.tbl_map(function(r) return r.text end, pane.rows))
end

--- True when `pane` is open and shows the lines it listed.
H.is_untouched = function(pane)
  return pane ~= nil and H.is_open(pane.win) and H.is_unedited(pane)
end

-- Decorations -----------------------------------------------------------------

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

--- Marks every line of a project or workspace pane from the model, as
--- `H.decorate()` does, and fits the pane to the result. `describe` gives
--- what a row's line shows. Returns the width of the widest line.
--- @param pane huey.Pane
--- @param describe fun(item: table): { running: boolean, current: boolean, agents: huey.Agent[] }
--- @return integer
H.mark_pane = function(pane, describe)
  local rows = {}
  for i, r in ipairs(pane.rows) do
    rows[i] = vim.tbl_extend('force', describe(r.item), {
      text = r.text,
      path = vim.fn.fnamemodify(r.item.path or '', ':~'),
    })
  end
  pane.width = H.mark_rows(pane.buf, rows)
  if H.is_open(pane.win) then H.resize(pane.win, pane.width, #pane.rows) end
  return pane.width
end

-- Project pane ---------------------------------------------------------------

--- Connects to the default workspace of the project under the cursor. The
--- pane closes first, so it is not still open when the UI comes back to this
--- server. An edited line names no project, so it does nothing.
H.connect = function()
  local name = H.project_under_cursor()
  if not name then return end
  local here = H.model.current and H.model.current.name == name
  H.close()
  -- already here; `:connect` to our own server would go nowhere
  if here then return end
  vim.schedule(function() projects.connect(name) end)
end

--- The project on the cursor line, unless the line was edited since it was
--- listed.
--- @return string?
H.project_under_cursor = function()
  local row = H.row_under_cursor(H.panes.projects)
  return row and row.item.name
end

--- Lists the projects from the store, dropping any unsynced edits.
--- @return integer width widest line, glyph and path included
H.render_projects = function()
  local pane = H.panes.projects
  H.set_rows(
    pane,
    vim.tbl_map(function(p) return { text = p.name, item = p } end, projects.list())
  )
  return H.mark_projects()
end

--- Marks every line of the project pane, as `H.decorate()` does, from the
--- model. Fits the pane to the result.
--- @return integer width widest line, glyph and details included
H.mark_projects = function()
  local m = H.model
  return H.mark_pane(
    H.panes.projects,
    function(p)
      return {
        running = m.running_projects[p.name] == true,
        current = m.current ~= nil and m.current.name == p.name,
        agents = H.agents_in(p.name),
      }
    end
  )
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
--- add; that takes a folder, which `:HueyProjectAdd` picks. A project whose
--- line was edited stays as it is: rename it in the store.
--- @return huey.Plan
H.plan_projects = function()
  local lines, removed_rows = H.diff(H.panes.projects)
  local removed = vim.tbl_map(function(r) return r.item.name end, removed_rows)
  local current = H.model.current and H.model.current.name
  if vim.tbl_contains(removed, current) then
    vim.notify(
      "explorer: can't remove the current project; kept " .. current,
      vim.log.levels.WARN
    )
    removed = vim.tbl_filter(function(n) return n ~= current end, removed)
  end
  local added = H.added(lines)
  if #added > 0 then
    vim.notify(
      'explorer: adding projects is not supported, use :HueyProjectAdd; ignored '
        .. table.concat(added, ', '),
      vim.log.levels.WARN
    )
  end
  local renamed = {}
  for _, line in ipairs(lines) do
    if line.row and line.row.text ~= line.text then
      renamed[#renamed + 1] = line.row.text
    end
  end
  if #renamed > 0 then
    vim.notify(
      ('explorer: renaming projects is not supported, edit %s; kept %s'):format(
        projects.config.store,
        table.concat(renamed, ', ')
      ),
      vim.log.levels.WARN
    )
  end
  local apply = function()
    for _, name in ipairs(removed) do
      projects.remove(name)
    end
    -- panes right of this one may show a project that is gone
    local a, ws = H.panes.agents, H.panes.workspaces
    if a and vim.tbl_contains(removed, a.project) then H.close_agents() end
    if ws and vim.tbl_contains(removed, ws.project) then H.close_workspaces() end
  end
  return {
    what = 'projects',
    changes = vim.tbl_map(function(n) return { 'DELETE', n } end, removed),
    apply = apply,
  }
end

--- Applies the edits of every pane, kept ones included, after one prompt.
--- Then re-lists every open pane.
H.synchronize = function()
  local plans = {}
  for _, kind in ipairs({ 'agents', 'workspaces' }) do
    for key in vim.spairs(H.kept[kind]) do
      local pane = H.kept_pane(kind, key)
      if pane then
        plans[#plans + 1] = kind == 'agents' and H.plan_agents(pane)
          or H.plan_workspaces(pane)
      end
    end
  end
  plans[#plans + 1] = H.plan_projects()
  if not H.confirm(plans) then return end
  for _, plan in ipairs(plans) do
    plan.apply()
  end
  -- applying may close the focused pane, e.g. the agents of a removed workspace
  local wins = H.wins()
  if not vim.tbl_contains(wins, vim.api.nvim_get_current_win()) then
    local win = wins[#wins]
    if win then H.focus(win) end
  end

  -- kept panes off screen have nothing left to keep
  for _, kind in pairs(H.kept) do
    for key, pane in pairs(kind) do
      if pane ~= H.panes.workspaces and pane ~= H.panes.agents then
        H.forget(pane)
        kind[key] = nil
      end
    end
  end
  -- the tallies count the new agents, and a server may have just started
  H.fetch()
  H.render_projects()
  if H.win_of('workspaces') then H.render_workspaces() end
  if H.win_of('agents') then H.render_agents() end
end

-- Workspace pane -------------------------------------------------------------

--- Lists the workspaces of the workspace pane's project, dropping any
--- unsynced edits. False when the project is in no repo.
--- @return boolean
H.render_workspaces = function(pane)
  pane = pane or H.panes.workspaces
  local list = projects.workspaces(pane.project)
  if not list then return false end
  H.set_rows(
    pane,
    vim.tbl_map(function(w) return { text = w.name, item = w } end, list)
  )
  H.mark_workspaces(pane)
  return true
end

--- Marks every line of the workspace pane, as `H.decorate()` does, from the
--- model. Fits the pane to the result.
H.mark_workspaces = function(pane)
  pane = pane or H.panes.workspaces
  local m = H.model
  H.mark_pane(
    pane,
    function(w)
      return {
        running = m.running[w.label] == true,
        current = H.is_current(w.project, w.name),
        agents = H.agents_in(w.project, w.name),
      }
    end
  )
end

--- Splits a workspace line `name/prompt` into the workspace name and the
--- prompt, nil when there is none. Every later `/` is part of the prompt.
H.split_workspace_line = function(line)
  local name, prompt = line:match('^([^/]*)/(.*)$')
  if not name then return vim.trim(line), nil end
  prompt = vim.trim(prompt)
  return vim.trim(name), prompt ~= '' and prompt or nil
end

--- Plans the edits of workspace pane `ws`: deleted lines remove their
--- workspace, new lines `name` create one, and `name/prompt` (new, or a
--- workspace's own line with a prompt added) starts an agent in it, creating
--- it first when needed. A workspace's line renamed to another name removes
--- it and creates the new one. The default and current workspaces are never
--- removed.
--- @param ws huey.Pane
--- @return huey.Plan
H.plan_workspaces = function(ws)
  local lines, removed_rows = H.diff(ws)
  local names = vim.tbl_map(function(r) return r.text end, ws.rows)

  -- workspaces to remove and create, and the agents to start, as
  -- `{ workspace, prompt }`
  local removed = vim.tbl_map(function(r) return r.text end, removed_rows)
  local create, start = {}, {}
  for _, line in ipairs(lines) do
    if line.text ~= '' and (not line.row or line.row.text ~= line.text) then
      local name, prompt = H.split_workspace_line(line.text)
      if line.row and name ~= line.row.text then
        -- renamed
        removed[#removed + 1] = line.row.text
      end
      if
        not vim.tbl_contains(names, name) and not vim.tbl_contains(create, name)
      then
        create[#create + 1] = name
      end
      if prompt then start[#start + 1] = { name, prompt } end
    end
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
    local a = H.panes.agents
    if a and a.project == ws.project and vim.tbl_contains(delete, a.workspace) then
      H.close_agents()
    end
  end
  return { what = 'workspaces of ' .. ws.project, changes = changes, apply = apply }
end

--- The workspace on the cursor line, unless the line was edited since it was
--- listed.
--- @return string?
H.workspace_under_cursor = function()
  local row = H.row_under_cursor(H.panes.workspaces)
  return row and row.item.name
end

--- Connects to the workspace under the cursor, starting its server if needed.
H.connect_workspace = function()
  local project, name = H.panes.workspaces.project, H.workspace_under_cursor()
  if not name then return end
  local here = H.is_current(project, name)
  H.close()
  -- already here; `:connect` to our own server would go nowhere
  if here then return end
  vim.schedule(function() projects.connect(project, name) end)
end

H.vcs_ui_in = function(project, ws)
  H.close()
  vim.schedule(function() projects.open_vcs_ui(project, ws) end)
end

H.vcs_ui_project = function()
  local name = H.project_under_cursor()
  if name then H.vcs_ui_in(name, 'default') end
end

H.vcs_ui_workspace = function()
  local name = H.workspace_under_cursor()
  if name then H.vcs_ui_in(H.panes.workspaces.project, name) end
end

--- A new workspace pane for project `name`, listed and mapped, or nil after
--- saying why when the project is in no repo.
--- @return huey.Pane?
H.new_workspaces = function(name)
  local pane =
    H.new_pane('workspaces', 'huey://workspaces/' .. name, { project = name })
  if not H.render_workspaces(pane) then
    vim.api.nvim_buf_delete(pane.buf, { force = true })
    vim.notify(
      ('explorer: %s is not in a jj or git repo'):format(name),
      vim.log.levels.WARN
    )
    return
  end
  H.kept.workspaces[name] = pane

  local buf = pane.buf
  H.map(buf, '<CR>', H.connect_workspace, 'Connect to workspace')
  H.map(buf, '=', H.synchronize, 'Synchronize')
  H.map(buf, 'l', H.open_agents, 'Agents')
  H.map(buf, 'J', H.vcs_ui_workspace, 'jjui or lazygit in workspace')
  H.map(buf, '<Tab>', H.show_project_agents, 'Agents of the project')
  H.map(buf, 'h', H.back, 'Back to projects')
  H.map(buf, 'q', H.close, 'Close')
  H.grow_with_edits(pane)
  H.close_on_leave(buf)
  return pane
end

--- Opens the workspaces of the project under the cursor right of the project
--- pane, with any edits made in it before.
H.open_workspaces = function()
  local name = H.project_under_cursor()
  if not name then return end
  H.close_workspaces()

  local pane = H.kept_pane('workspaces', name)
  if pane then
    if H.is_unedited(pane) then H.render_workspaces(pane) end
  else
    pane = H.new_workspaces(name)
    if not pane then return end
  end
  H.show(pane, H.panes.projects.win, ' Workspaces ')
end

-- Agent pane -----------------------------------------------------------------

--- Starts an agent with `prompt` in workspace `ws` of `project`, starting its
--- server first if needed.
H.start_agent = function(project, ws, prompt)
  local addr = projects.ensure(project, ws)
  if addr then agents.add(addr, prompt) end
end

--- Longest an agent's line and its dimmed prompt get, so a long title or
--- prompt does not stretch the pane across the screen
local agent_max_width = 50
local prompt_max_width = 30

H.truncate = function(text, max)
  if vim.fn.strdisplaywidth(text) <= max then return text end
  local cut = text
  while vim.fn.strdisplaywidth(cut) > max - 1 do
    cut = vim.fn.strcharpart(cut, 0, vim.fn.strchars(cut) - 1)
  end
  return cut .. '…'
end

--- Virtual text ahead of agent `g`'s line: its icon, then, when some agent in
--- the pane has a state, its state and how long it has been in it and
--- running, then the workspace it is in when the pane spans workspaces.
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

--- What agent `g` is blocked on, on one line, or ''.
H.blocked_msg = function(g)
  local st = g.status
  if not st or st.state ~= 'blocked' or not st.msg then return '' end
  return (st.msg:gsub('%c', ' '))
end

--- Virtual text after the line `row` of an agent: what it is blocked on, then
--- dimmed the prompt it started with, when that is not the line itself.
H.agent_details = function(row, widths)
  local g = row.item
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
    local pad = widths.line - vim.fn.strdisplaywidth(row.text)
    chunks[1][1] = (' '):rep(pad) .. chunks[1][1]
  end
  return chunks
end

--- Lists the agents of the agent pane from the model, dropping any unsynced
--- edits, with their columns lined up.
H.render_agents = function(pane)
  pane = pane or H.panes.agents
  local single = pane.workspace ~= nil
  local now = os.time()
  local rows = vim.tbl_map(
    function(g) return { text = H.truncate(g.text, agent_max_width), item = g } end,
    H.agents_in(pane.project, pane.workspace)
  )
  -- `line` and `msg` are the widest agent line and blocked reason, so what
  -- follows them lines up
  local widths =
    { state = 0, workspace = not single and 0 or nil, line = 0, msg = 0 }
  for _, r in ipairs(rows) do
    local g = r.item
    widths.line = math.max(widths.line, vim.fn.strdisplaywidth(r.text))
    widths.msg = math.max(widths.msg, vim.fn.strdisplaywidth(H.blocked_msg(g)))
    if g.status then
      widths.state = math.max(widths.state, #status.state(g.status))
    end
    if widths.workspace then
      widths.workspace =
        math.max(widths.workspace, vim.fn.strdisplaywidth(g.server.label))
    end
  end

  vim.api.nvim_buf_clear_namespace(pane.buf, H.ns, 0, -1)
  H.set_rows(pane, rows)

  local width = 0
  for i, r in ipairs(rows) do
    local columns = H.agent_columns(r.item, widths, now)
    vim.api.nvim_buf_set_extmark(pane.buf, H.ns, i - 1, 0, {
      virt_text = columns,
      virt_text_pos = 'inline',
      invalidate = true,
    })
    local chunks = H.agent_details(r, widths)
    if #chunks > 0 then
      vim.api.nvim_buf_set_extmark(pane.buf, H.ns, i - 1, 0, {
        virt_text = chunks,
        virt_text_pos = 'eol',
        invalidate = true,
      })
    end
    local all = vim.list_extend(vim.list_extend({}, columns), chunks)
    local line = table.concat(vim.tbl_map(function(c) return c[1] end, all))
    width = math.max(width, vim.fn.strdisplaywidth(r.text .. line))
  end
  if #rows == 0 and not single then
    vim.api.nvim_buf_set_extmark(pane.buf, H.ns, 0, 0, {
      virt_text = { { 'no agents running', 'Comment' } },
      virt_text_pos = 'eol',
    })
  end
  -- room to type a prompt in an empty pane
  pane.width = math.max(width, 30)
  if H.is_open(pane.win) then H.resize(pane.win, pane.width, math.max(#rows, 1)) end
end

--- The agent on the cursor line of the agent pane, unless the line was
--- edited since it was listed.
--- @return huey.Agent?
H.agent_under_cursor = function()
  local row = H.row_under_cursor(H.panes.agents)
  return row and row.item
end

--- Plans the edits of agent pane `a`: deleted lines stop their agent, and new
--- lines start one with the line as its prompt, in a pane of one workspace.
--- An agent's line that was edited keeps its agent: agents can't be renamed.
--- @param a huey.Pane
--- @return huey.Plan
H.plan_agents = function(a)
  -- a pane over several workspaces has nowhere to start one
  local single = a.workspace ~= nil
  local lines, removed_rows = H.diff(a)
  local removed = vim.tbl_map(function(r) return r.item end, removed_rows)
  local create = H.added(lines)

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

--- Moves the UI to the agent under the cursor, showing its terminal.
H.open_agent = function()
  local agent = H.agent_under_cursor()
  if not agent then return end
  H.close()
  vim.schedule(function() agents.open(agent) end)
end

--- A new agent pane listing the agents of `workspace` of `project` (every
--- workspace of `project` without `workspace`, every project without
--- either), named after `label`, listed and mapped.
--- @return huey.Pane
H.new_agents_pane = function(project, workspace, label)
  local pane = H.new_pane(
    'agents',
    'huey://agents/' .. label,
    { project = project, workspace = workspace, label = label }
  )
  H.kept.agents[label] = pane
  H.render_agents(pane)

  local buf = pane.buf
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
  H.grow_with_edits(pane)
  H.close_on_leave(buf)
  return pane
end

--- Opens the agent pane for `workspace` of `project` (see
--- `H.new_agents_pane()`) from the current window, with any edits made in it
--- before.
H.open_agents_pane = function(project, workspace)
  local parent = vim.api.nvim_get_current_win()
  local label
  if workspace then
    label = projects.label(project, workspace)
  else
    label = (project and project .. '/' or '') .. '*'
  end

  local pane = H.kept_pane('agents', label)
  if pane then
    if H.is_unedited(pane) then H.render_agents(pane) end
  else
    pane = H.new_agents_pane(project, workspace, label)
  end
  pane.parent = parent
  -- names `default` too, unlike `label`
  local title = project and (' Agents - %s/%s '):format(project, workspace or '*')
    or ' Agents '
  H.show(pane, parent, title)
end

H.open_agents = function()
  local name = H.workspace_under_cursor()
  if not name then return end
  H.close_agents()
  H.open_agents_pane(H.panes.workspaces.project, name)
end

H.show_all_agents = function()
  H.close_workspaces()
  H.open_agents_pane()
end

H.show_project_agents = function()
  H.close_agents()
  H.open_agents_pane(H.panes.workspaces.project)
end

H.back_from_agents = function()
  local parent = H.panes.agents.parent
  if H.is_open(parent) then H.focus(parent) end
  H.close_agents()
end

H.back = function()
  local win = H.win_of('projects')
  if win then H.focus(win) end
  H.close_workspaces()
end

-- Refresh --------------------------------------------------------------------

--- Re-reads the agents in the background and redraws once every server has
--- answered or given up. Closes the explorer when its project pane is gone.
H.refresh = function()
  if not H.win_of('projects') then return H.close() end
  if H.reading then return end
  H.reading = true
  H.reads = H.reads + 1
  local read = H.reads
  local servers = H.servers()
  agents.list(function(list, answered)
    H.reading = false
    -- closed meanwhile, or overtaken by a newer read
    if read ~= H.reads or not H.win_of('projects') then return end
    H.set_model(servers, list, answered)
    H.redraw()
  end, servers)
end

--- Redraws every pane from the agents last read. Waits while a pane is being
--- typed in or has unsynced edits, so they are never dropped. The agent pane
--- keeps the cursor on the agent it was on.
H.redraw = function()
  if vim.api.nvim_get_mode().mode:sub(1, 1) ~= 'n' then return end
  if H.is_untouched(H.panes.projects) then H.mark_projects() end
  if H.is_untouched(H.panes.workspaces) then H.mark_workspaces() end

  local a = H.panes.agents
  if not H.is_untouched(a) then return end
  local was = H.agent_under_cursor()
  H.render_agents()
  for i, r in ipairs(was and a.rows or {}) do
    if r.item.server.addr == was.server.addr and r.item.bufnr == was.bufnr then
      vim.api.nvim_win_set_cursor(a.win, { i, 0 })
    end
  end
end

--- Opens the project pane in the top left corner, with the cursor on the
--- current project. Focuses it when it is already open.
HueyExplorer.open = function()
  local open = H.win_of('projects')
  if open then
    -- an open agent pane would keep it hidden
    H.close_agents()
    -- it may have been hidden to make room for panes right of it
    H.focus(open)
    return H.layout()
  end

  local pane = H.new_pane('projects', 'huey://projects')
  local buf = pane.buf
  H.panes.projects = pane
  H.fetch()
  H.render_projects()
  local count = #pane.rows

  H.show(pane, nil, ' Projects ')
  local win = pane.win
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
  H.grow_with_edits(pane)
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
  if not projects.current() then
    return vim.notify(
      'explorer: not in a project: start nvim in a project folder, or add this one with :HueyProjectAdd',
      vim.log.levels.WARN
    )
  end
  H.close()
  HueyExplorer.open()
  H.open_workspaces()
  local ws = H.panes.workspaces
  if not ws or not H.is_open(ws.win) then return end
  for i, r in ipairs(ws.rows) do
    if H.is_current(r.item.project, r.item.name) then
      vim.api.nvim_win_set_cursor(ws.win, { i, 0 })
    end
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
