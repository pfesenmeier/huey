--- *huey.projects* One nvim server per jj workspace
---
--- Needs no other huey module and no 'mini.nvim'. The pickers
--- (|HueyProjects.pick()|, |HueyProjects.pick_add()|, |HueyProjects.pick_bots()|)
--- use 'mini.pick' when it is set up, and |vim.ui.select()| otherwise. With
--- |vim.ui.select()| the agent picker has no preview and does not refresh while
--- open. Agents get their state from |huey.term| in each server.
---
--- Needs `jj` for workspaces: without it, or in a folder that is not a jj repo,
--- a project has only its `default` workspace. |HueyProjects.pick_add()| lists
--- folders with `fd`; without it, it asks for a path. `jjui` is needed only to
--- open it from the explorer.
---
--- Picker + commands for swapping the current nvim UI between headless servers
--- via the 0.12 built-in `:connect`. The lib spawns a server with
--- `nvim --listen <sock> --headless` on demand and runs `:connect <sock>` from the
--- TUI.
---
--- There is one server per jj workspace of each project, listening on
--- `<server_dir>/<project>/<workspace>.sock`. The project's own folder is the
--- `default` workspace, so a project that is not a jj repo has just that one.
--- Moving between workspaces is a `:connect` to another server, not a `:cd`. A
--- server is shown and typed as its project name for `default`, and as
--- `<project>/<workspace>` otherwise (`nvim/feature`).
---
--- # Setup ~
---
--- >lua
--- require("huey.projects").setup({
---   -- store = vim.fn.stdpath("data") .. "/projects.json",  -- default
---   -- pinned = {},  -- default; e.g. { { name = "nvim", path = "~/nvim" } }
---   -- server_dir = vim.fn.stdpath("run") .. "/projects",     -- default
---   -- workspace_dir = vim.fn.stdpath("data") .. "/workspaces", -- default
---   -- agent_cmd = { "claude" },  -- default; the prompt is appended
--- })
--- <
---
--- The list is `pinned` followed by the entries in `store`, a JSON array of
--- `{ "name": ..., "path": ... }` that `<leader>pa` appends to. Pinned projects
--- always come first and can't be removed. A stored path that is already listed is skipped. The file can be
--- edited by hand; every server re-reads it when it changes, so a project added in
--- one server shows up in the others.
---
--- # Mappings ~
---
--- The module creates the `:Project*` commands and no mappings. The keys named
--- below are suggestions: >lua
---   local p = require('huey.projects')
---   vim.keymap.set('n', '<Leader>pa', p.pick_add, { desc = 'Add project' })
---   vim.keymap.set('n', '<Leader>fw', p.pick, { desc = 'Workspaces' })
---   vim.keymap.set('n', '<Leader>fB', p.pick_bots, { desc = 'Agents' })
---   vim.keymap.set('n', '<Leader>wq', p.quit, { desc = 'Quit server' })
---   for _, d in ipairs({ 'backward', 'forward', 'first', 'last' }) do
---     local lhs = ({ backward = '[w', forward = ']w', first = '[W', last = ']W' })[d]
---     vim.keymap.set('n', lhs, function() p.workspace_bracketed(d) end)
---   end
--- <
--- # Surface ~
---
--- - `<leader>pa` / `:ProjectAdd [dir]` — pick a folder under home (`fd`, up to 4
---   levels deep, skipping hidden folders, `Library`, `node_modules` and anything
---   gitignored) and add it as a project named after the folder. A name already in
---   use gets its parent folder prefixed (`work-api`). With `dir`, adds that folder
---   without a picker. Without `fd` and 'mini.pick', it asks for a path.
--- - `<leader>fw` — pick a workspace of any project, `●` when its
---   server is running. Confirming spawns the server if needed, then `:connect`s
---   the current UI.
--- - `[w` / `]w` — `:connect` to the server of the previous / next jj workspace of
---   this project, `default` first, spawning it if needed. From an nvim that is no
---   project server and whose cwd is in no workspace, `]w` goes to the first and
---   `[w` to the last. `[W` / `]W` go to the first / last workspace. Counts
---   and wrap-around work as in 'mini.bracketed'. If you use 'mini.bracketed',
---   move its own `window` target off `w`.
--- - The current project and workspace are the ones whose socket this server
---   listens on, whatever its cwd. An nvim that is no project server (the TUI's
---   own) goes by cwd: a project's folder or a workspace under
---   `<workspace_dir>/<project>/`.
--- - `<leader>wq` / `:ProjectQuit` — stop **this** server and land on the next
---   running one (project order, then workspace order, wrapping); from an nvim
---   that is no project server, the first running one. One `:connect!`, whose bang
---   stops the server it detaches from; ordering rules out anything else, since the
---   mapping runs *inside* the server being closed. Quits outright when no other
---   server is running.
--- - `:ProjectConnect <name>[/<workspace>]` — same flow as picker confirm.
--- - `<leader>fB` / `:ProjectBots` — pick a terminal that has a status icon (the
---   same OSC 7501 icon the tabline shows, from `huey/term.lua`) in any **running**
---   server. Rows are labelled with the server, read live from each one, and
---   refresh every second while the picker is open, so they never show a cached status. A terminal whose
---   process exits loses its working/blocked/idle icon; done and error stay until the
---   buffer is wiped. A running terminal that has reported a status before stays
---   listed with an idle `·` after it clears its status with `state=clear`. Each row shows the terminal's title (`b:term_title`, set by
---   OSC 0/2) in place of its buffer name, minus a leading state glyph; Claude Code
---   titles itself with a short topic summary. Terminals with no useful title fall
---   back to the buffer name. Preview shows the buffer's lines as they are in its own
---   server; confirming switches that server to the buffer, then `:connect`s to it.
--- - `:ProjectStop <name>[/<workspace>]` — RPC-quit a workspace's server and
---   clean up the socket; a bare project name stops all of the project's servers.
---   Unlike `<leader>wq`, this can target a server other than the current one, and
---   leaves the UI where it is.
---
--- - `<leader>ea` — the explorer opened straight to the agents of every workspace
---   of the current project, as `<Tab>` in its workspace pane shows them, or of
---   every project outside one.
---
--- - `<leader>ew` — the explorer opened straight to the workspaces of the current
---   project, with the cursor on the current workspace. Outside a project it
---   does nothing but say so.
---
--- - `<leader>ep` — project explorer (`lua/huey/explorer.lua`), a floating pane
---   in the style of 'mini.files'. Ahead of each project is the state of its
---   most urgent agent (e.g. `⏸` blocked, `∿` working, `●` done), `·` when a
---   server runs with no agents, and nothing when none runs. `<CR>` connects to the default workspace of the project under the
---   cursor; delete its line and press `=` to drop it from the list, after a
---   confirm prompt. Its servers stop, taking their agents with them, but nothing
---   on disk is touched. A pinned project and the one this nvim is in stay. `l` opens its jj workspaces in a pane to the right (`default` first,
---   marked the same way from their own agents), and `h` goes back. `<CR>` on a workspace connects to its
---   server, starting it if needed. The workspace pane is editable: add a line and press `=`
---   to create a workspace by that name, after a confirm prompt. Each one is a
---   `jj workspace add` at `<workspace_dir>/<project>/<name>`, outside the repo,
---   sharing the parent of the project's working copy. Deleting a line and
---   pressing `=` removes that workspace: its server stops, taking its agents with
---   it, then `jj workspace forget` and its folder is deleted. `default` and the
---   workspace this nvim is in are never removed. Renaming a line deletes the old
---   workspace and creates the new one.
---
---   Edits stay with their pane when you move to another one, until the explorer
---   closes, and `=` in any pane applies the edits of every pane after one prompt,
---   as in 'mini.files'. So you can delete a workspace in two projects, go back to
---   the project pane and press `=` once for both.
---
---   `l` on a workspace opens a third pane: the agent terminals in that
---   workspace's server, the same ones `<leader>fB` lists (empty when the server
---   is stopped). Each line shows what the agent's terminal title says it is
---   working on. Ahead of it come its status icon and state (with why it is
---   blocked or how far along it is, e.g. `blocked(permission)` or `working 40%`,
---   colored by state), how long it has been in that state, and how long it has
---   been running. After it come the message it is blocked on and the prompt it
---   started with, dimmed, once that differs from the line, each in a column that
---   lines up from agent to agent. The pane re-reads its
---   agents every second, keeping the cursor on the same agent, except while it
---   has unsynced edits. Long lines and prompts are cut short with `…`. `<CR>` switches that server to the agent's terminal and
---   connects to it. Add a line and press `=` to start `agent_cmd` with the line
---   as its prompt, after a confirm prompt; it starts the server if needed and
---   runs in a new terminal buffer there without changing what that server shows.
---   It is listed with its prompt until it reports a status. Deleting a line and
---   pressing `=` deletes that agent's terminal buffer, which stops it; `h` goes back.
---
---   `<Tab>` in the project pane swaps it for the agents of every running server;
---   in the workspace pane, for those of every workspace of the project. Each row
---   also names the workspace it runs in, in a column ahead of the line. These
---   panes span several servers, so they can only stop agents: start them from a
---   single workspace's pane. `<Tab>` or `h` there swaps back to the pane it
---   replaced. `<Tab>` in a single workspace's agent pane does nothing.
---
---   Every project and workspace line counts its agents by state after its name,
---   most urgent first and coloured by state, e.g. `⏸1 ∿2` for one agent waiting
---   on the user and two working; an agent with no status yet counts as idle.
---   Each state's count and the path after the tally sit in columns that line up
---   from line to line, with a blank where a line has none of a state.
---   While the explorer is open it re-reads the agents every second and redraws
---   the tallies and the agent pane. A pane with unsynced edits, or one being
---   typed in, is left alone until they are synced.
---
---   An agent pane hides every pane left of it while it is open, however wide
---   the screen, and its title names what it lists: `Agents - cloud/default` for
---   one workspace, `Agents - cloud/*` for every workspace of a project, and
---   just `Agents` for every project. When the other panes don't all fit across
---   the screen, the ones on the left are hidden until there is room again, as in
---   'mini.files'.
---
--- `:detach` (built-in) drops the UI off a project without stopping it.
---
--- There is no `home` entry. The TUI's own server is not registered in
--- `server_dir`, so it is not reachable through this module: connecting to the
--- project whose path matches the TUI's startup directory spawns a *separate*
--- headless server for it and leaves the TUI's original session idle in the
--- background.
---

local HueyProjects = {}

-- A stable, per-user socket directory shared by every nvim process (the TUI
-- and all headless project servers). It MUST be identical across processes
-- so they can discover each other's sockets via probe().
--
-- On Linux, stdpath("run") is $XDG_RUNTIME_DIR/nvim.user and is stable. On
-- macOS, XDG_RUNTIME_DIR is unset and stdpath("run") falls back to a temp dir
-- that is *unique per process* -- so each process would look in a different
-- place, never reuse a server, and keep spawning competing duplicates. Use a
-- stable TMPDIR-based path there instead.
--
-- On Windows, nvim can only listen on named pipes, so the "directory" is a
-- pipe-name prefix. Pipe names may contain '/', so `<dir>/<name>.sock` works.
local is_win = vim.fn.has('win32') == 1
local function default_server_dir()
  if is_win then
    return [[\\.\pipe\nvim-projects-]] .. (vim.env.USERNAME or 'user')
  end
  if vim.env.XDG_RUNTIME_DIR and vim.env.XDG_RUNTIME_DIR ~= '' then
    return vim.fn.stdpath('run') .. '/projects'
  end
  local tmp = (vim.env.TMPDIR or '/tmp'):gsub('/+$', '')
  return tmp .. '/nvim-projects-' .. (vim.env.USER or vim.env.LOGNAME or 'user')
end

local defaults = {
  -- JSON list of { name = string, path = string }; `<Leader>wa` appends to it
  store = vim.fn.stdpath('data') .. '/projects.json',
  -- Always listed first, whatever the store holds
  pinned = {},
  server_dir = default_server_dir(),
  -- New jj workspaces go in `<workspace_dir>/<project>/<workspace>`, outside
  -- the repo, so they never show up in its own file listings
  workspace_dir = vim.fn.stdpath('data') .. '/workspaces',
  -- What `HueyProjects.add_agent()` runs, with the prompt appended as the last argument
  agent_cmd = { 'claude' },
}

local opts = defaults

-- Each jj workspace of a project gets its own server, at
-- `<server_dir>/<project>/<workspace>.sock`. The project's own folder is the
-- `default` workspace, jj repo or not.
local function sock_for(name, ws)
  return opts.server_dir .. '/' .. name .. '/' .. (ws or 'default') .. '.sock'
end

--- How a server is shown and typed: the project name for its default
--- workspace, `<project>/<workspace>` otherwise.
--- @param name string
--- @param ws string?
--- @return string
function HueyProjects.label(name, ws)
  if not ws or ws == 'default' then return name end
  return name .. '/' .. ws
end

-- Splits a label back into project and workspace.
local function parse_label(label)
  local name, ws = label:match('^([^/]+)/(.+)$')
  if name then return name, ws end
  return label, 'default'
end

local function same_path(a, b) return vim.fn.resolve(a) == vim.fn.resolve(b) end

-- 'mini.pick' when it is set up, else `vim.ui.select()`
local function has_pick() return rawget(_G, 'MiniPick') ~= nil end

-- Asks for one of `items` (each with a `text`) with `vim.ui.select()`, and
-- passes it to `choose`, unless nothing was picked.
local function select(items, prompt, choose)
  if #items == 0 then return vim.notify(('projects: nothing to pick for %s'):format(prompt)) end
  vim.ui.select(items, {
    prompt = prompt,
    format_item = function(item) return item.text end,
  }, function(item)
    if item then choose(item) end
  end)
end

-- Folders under home that could be projects, as `pick_add()` lists them.
-- `on_done` gets nil when `fd` is not installed.
local fd_cmd = { 'fd', '--type=directory', '--max-depth=4', '--exclude=Library', '--exclude=node_modules' }

local function fd_items(lines)
  local home = vim.uv.os_homedir()
  local items = {}
  for _, l in ipairs(lines) do
    if l ~= '' then
      local rel = l:gsub('/$', '')
      items[#items + 1] = { text = '~/' .. rel, path = vim.fs.joinpath(home, rel) }
    end
  end
  return items
end

-- Where `n` steps in `direction` lands in a list of `count` from index `state`
-- (0 when in none), as 'mini.bracketed' moves: `first` and `last` count from
-- the ends, `forward` and `backward` from `state`. Nil for an empty list.
local function advance(state, count, direction, n, wrap)
  if count == 0 then return nil end
  local step = (direction == 'forward' or direction == 'first') and 1 or -1
  local i = direction == 'first' and 0 or direction == 'last' and count + 1 or state
  for _ = 1, n do
    local nxt = i + step
    if nxt < 1 or nxt > count then
      if not wrap then break end
      nxt = step == 1 and 1 or count
    end
    i = nxt
  end
  if i < 1 or i > count then return nil end
  return i
end

-- The store is re-read only when the file changes. Every server reads it, so a
-- project added in one shows up in the others.
local cache = {}

local function read_store()
  local stat = vim.uv.fs_stat(opts.store)
  if not stat then return {} end
  local key = ('%d:%d:%d'):format(stat.mtime.sec, stat.mtime.nsec, stat.size)
  if cache.key == key then return cache.list end
  local ok, decoded =
    pcall(vim.json.decode, table.concat(vim.fn.readfile(opts.store), '\n'))
  if not ok or type(decoded) ~= 'table' then
    vim.notify('projects: failed to decode ' .. opts.store, vim.log.levels.WARN)
    decoded = {}
  end
  cache.key, cache.list = key, decoded
  return decoded
end

local function write_store(list)
  vim.fn.mkdir(vim.fs.dirname(opts.store), 'p')
  local json = vim.json.encode(list, { indent = '  ' })
  vim.fn.writefile(vim.split(json, '\n'), opts.store)
  cache = {}
end

--- Pinned projects, then stored ones, skipping any path already listed.
--- @return { name: string, path: string }[]
local function list()
  local out = {}
  local add = function(p)
    local path = vim.fs.normalize(p.path)
    for _, o in ipairs(out) do
      if same_path(o.path, path) then return end
    end
    out[#out + 1] = { name = p.name, path = path }
  end
  vim.iter(opts.pinned):each(add)
  vim.iter(read_store()):each(add)
  return out
end

local function find(name)
  for _, p in ipairs(list()) do
    if p.name == name then return p end
  end
end

-- A named pipe can't be stat'ed, so on Windows only connecting tells.
local function may_exist(sock) return is_win or vim.loop.fs_stat(sock) ~= nil end

local function probe(sock)
  if not may_exist(sock) then return false end
  local ok, chan = pcall(vim.fn.sockconnect, 'pipe', sock, { rpc = true })
  if not ok or chan == 0 then return false end
  pcall(vim.fn.chanclose, chan)
  return true
end

-- How long a call into another server may take before it is given up on
local rpc_timeout_ms = 2000

-- Run a Lua chunk in the server at `sock` without blocking, and call
-- `on_done(result)` once, on the main loop. The result is nil when the server
-- is unreachable, too slow, or the chunk errors.
--
-- Not `vim.rpcrequest`: it has no timeout and handles nothing else while it
-- waits. Two servers that call each other at the same moment (the agent count
-- in the statusline polls every server) then wait on each other forever, and
-- every nvim that polls either one freezes too. This sends the msgpack-rpc
-- request over a plain pipe and gives up after `rpc_timeout_ms`.
local function rpc_lua_async(sock, code, args, on_done)
  local pipe = may_exist(sock) and vim.uv.new_pipe(false)
  if not pipe then return vim.schedule(function() on_done(nil) end) end
  local timer = assert(vim.uv.new_timer())

  local buf, finished = '', false
  local finish = function(reply)
    if finished then return end
    finished = true
    if not pipe:is_closing() then pipe:close() end
    if not timer:is_closing() then timer:close() end
    -- reply is { 1, msgid, error, result }
    local res
    if type(reply) == 'table' and reply[3] == vim.NIL and reply[4] ~= vim.NIL then res = reply[4] end
    vim.schedule(function() on_done(res) end)
  end

  timer:start(rpc_timeout_ms, 0, function() finish(nil) end)
  pipe:connect(sock, function(cerr)
    if cerr then return finish(nil) end
    pipe:write(vim.mpack.encode({ 0, 1, 'nvim_exec_lua', { code, args or {} } }))
    pipe:read_start(function(rerr, chunk)
      if rerr or not chunk then return finish(nil) end
      buf = buf .. chunk
      -- a reply split across reads fails to decode until the rest arrives
      local ok, msg = pcall(vim.mpack.decode, buf)
      if ok then finish(msg) end
    end)
  end)
end

-- Same as `rpc_lua_async`, but waits for the result and returns it. The wait
-- keeps the event loop running, so requests from other servers are still
-- answered meanwhile.
local function rpc_lua(sock, code, args)
  local done, res = false, nil
  rpc_lua_async(sock, code, args, function(r) done, res = true, r end)
  vim.wait(rpc_timeout_ms + 500, function() return done end, 10)
  return res
end

-- True when `sock` is one of this process's own listen addresses.
local function is_self(sock) return vim.tbl_contains(vim.fn.serverlist(), sock) end

--- Project and workspace this process serves, or nil when it is no project
--- server (the TUI's own nvim).
--- @return string? name, string? ws
local function self_server()
  local prefix = opts.server_dir .. '/'
  for _, addr in ipairs(vim.fn.serverlist()) do
    if addr:sub(1, #prefix) == prefix then
      local name, ws = addr:sub(#prefix + 1):match('^([^/]+)/([^/]+)%.sock$')
      if name and find(name) then return name, ws end
    end
  end
end

-- `default` first, then by name, the order `jj workspace list` gives
local function ws_before(a, b)
  if a == 'default' or b == 'default' then return a == 'default' and b ~= a end
  return a < b
end

--- Workspaces of project `name` whose server is running, `default` first.
--- @param name string
--- @return string[]
local function running_workspaces(name)
  local candidates
  if is_win then
    -- named pipes can't be listed by folder, so ask jj what there could be
    candidates = vim.tbl_map(
      function(w) return w.name end,
      HueyProjects.workspaces(name) or { { name = 'default' } }
    )
  else
    candidates = {}
    local dir = opts.server_dir .. '/' .. name
    for _, f in ipairs(vim.fn.isdirectory(dir) == 1 and vim.fn.readdir(dir) or {}) do
      local ws = f:match('^(.+)%.sock$')
      if ws then candidates[#candidates + 1] = ws end
    end
  end
  local out = vim.tbl_filter(
    function(ws) return probe(sock_for(name, ws)) end,
    candidates
  )
  table.sort(out, ws_before)
  return out
end

--- 'running' when the server of workspace `ws` of project `name` is up. With
--- no `ws`, when any of the project's servers is.
--- @param name string
--- @param ws string?
--- @return 'running'|'stopped'
function HueyProjects.status(name, ws)
  local up
  if ws then
    up = probe(sock_for(name, ws))
  else
    up = #running_workspaces(name) > 0
  end
  return up and 'running' or 'stopped'
end

--- Every running server, in configuration order and then workspace order.
--- @return { project: string, workspace: string }[]
function HueyProjects.servers()
  local out = {}
  for _, p in ipairs(list()) do
    for _, ws in ipairs(running_workspaces(p.name)) do
      out[#out + 1] = { project = p.name, workspace = ws }
    end
  end
  return out
end

local function spawn(sock, path)
  if not is_win then
    -- macOS caps a socket path at 104 bytes; nvim would fail to listen
    if #sock > 103 then
      vim.notify(
        ('projects: socket path is too long: %s'):format(sock),
        vim.log.levels.ERROR
      )
      return false
    end
    vim.fn.mkdir(vim.fs.dirname(sock), 'p')
  end
  -- progpath, not 'nvim': run the same nvim binary as this one
  vim.fn.jobstart({
    vim.v.progpath ~= '' and vim.v.progpath or 'nvim',
    '--listen',
    sock,
    '--headless',
    '--cmd',
    'cd ' .. vim.fn.fnameescape(path),
    -- A headless server has no terminal to ask for its background color, so
    -- it would default to dark. Copy this one's, which came from the terminal.
    '--cmd',
    'set background=' .. vim.o.background,
  }, { detach = true })
  if not vim.wait(2000, function() return probe(sock) end, 50) then
    vim.notify(
      ('projects: timed out waiting for %s'):format(sock),
      vim.log.levels.ERROR
    )
    return false
  end
  return true
end

--- Address of the server of workspace `ws` (default `default`) of project
--- `name`, starting it when it isn't running. Nil when the project or
--- workspace is unknown or the server didn't come up.
--- @param name string
--- @param ws string?
--- @return string?
function HueyProjects.ensure(name, ws)
  ws = ws or 'default'
  local project = find(name)
  if not project then
    vim.notify(("projects: unknown name '%s'"):format(name), vim.log.levels.ERROR)
    return
  end
  local addr = sock_for(name, ws)
  if probe(addr) then return addr end

  local path = project.path
  if ws ~= 'default' then
    local found = vim
      .iter(HueyProjects.workspaces(name) or {})
      :find(function(w) return w.name == ws end)
    if not found then
      vim.notify(
        ("projects: %s has no workspace '%s'"):format(name, ws),
        vim.log.levels.ERROR
      )
      return
    end
    path = found.path
  end
  if not spawn(addr, path) then return end
  return addr
end

--- Connect the UI to the server of workspace `ws` (default `default`) of
--- project `name`, starting it if needed.
--- @param name string
--- @param ws string?
--- @param stop_current boolean? use `:connect!`, stopping the server left behind
function HueyProjects.connect(name, ws, stop_current)
  local addr = HueyProjects.ensure(name, ws)
  if not addr then return end
  vim.cmd((stop_current and 'connect! ' or 'connect ') .. vim.fn.fnameescape(addr))
end

local function stop_one(sock)
  local ok, chan = pcall(vim.fn.sockconnect, 'pipe', sock, { rpc = true })
  if not ok or chan == 0 then return end
  pcall(vim.rpcnotify, chan, 'nvim_command', 'qa!')
  pcall(vim.fn.chanclose, chan)
  vim.wait(1000, function() return not probe(sock) end, 50)
  if not is_win then pcall(os.remove, sock) end
end

--- Stop the server of workspace `ws` of project `name`, or every server of
--- the project when `ws` is nil.
--- @param name string
--- @param ws string?
function HueyProjects.stop(name, ws)
  local all = ws and { ws } or running_workspaces(name)
  local socks =
    vim.tbl_filter(probe, vim.tbl_map(function(w) return sock_for(name, w) end, all))
  if #socks == 0 then
    vim.notify(
      ('projects: %s is not running'):format(HueyProjects.label(name, ws)),
      vim.log.levels.WARN
    )
    return
  end
  vim.iter(socks):each(stop_one)
end

--- Every workspace of every project, in configuration order and then
--- workspace order. A project that is not a jj repo has only `default`.
--- @return { project: string, workspace: string, path: string }[]
function HueyProjects.targets()
  local out = {}
  for _, p in ipairs(list()) do
    for _, w in
      ipairs(HueyProjects.workspaces(p.name) or { { name = 'default', path = p.path } })
    do
      out[#out + 1] = { project = p.name, workspace = w.name, path = w.path }
    end
  end
  return out
end

--- Pick a workspace of any project, each with its own server.
function HueyProjects.pick()
  local items = {}
  for _, t in ipairs(HueyProjects.targets()) do
    local running = HueyProjects.status(t.project, t.workspace) == 'running'
    items[#items + 1] = {
      project = t.project,
      workspace = t.workspace,
      text = ('%s  %-24s  %s'):format(
        running and '●' or '○',
        HueyProjects.label(t.project, t.workspace),
        vim.fn.fnamemodify(t.path, ':~')
      ),
    }
  end
  local choose = function(item)
    if not item then return end
    vim.schedule(function() HueyProjects.connect(item.project, item.workspace) end)
  end
  if not has_pick() then return select(items, 'Projects', choose) end
  MiniPick.start({ source = { name = 'Projects', items = items, choose = choose } })
end

--- Add the folder at `path` to the stored projects, named after the folder. A
--- name already in use gets the parent folder prefixed, e.g. 'work-api'.
--- @param path string
--- @return string? name of the new or existing project
function HueyProjects.add(path)
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ':p'))
  for _, p in ipairs(list()) do
    if same_path(p.path, path) then
      vim.notify(("projects: '%s' is already a project"):format(p.name))
      return p.name
    end
  end

  local name = vim.fs.basename(path)
  if find(name) then name = vim.fs.basename(vim.fs.dirname(path)) .. '-' .. name end
  if find(name) then
    vim.notify(("projects: name '%s' is taken"):format(name), vim.log.levels.ERROR)
    return
  end

  local stored = vim.deepcopy(read_store())
  stored[#stored + 1] = { name = name, path = path }
  write_store(stored)
  vim.notify(("projects: added '%s'"):format(name))
  return name
end

--- Remove project `name` from the store, stopping every server it has running
--- first; once it is gone they could no longer be found. Nothing on disk is
--- touched. Pinned projects are not in the store, so they stay, and the
--- project this nvim is in stays too.
--- @param name string
--- @return boolean? true when removed
function HueyProjects.remove(name)
  if vim.iter(opts.pinned):any(function(p) return p.name == name end) then
    vim.notify(("projects: '%s' is pinned"):format(name), vim.log.levels.ERROR)
    return
  end
  local stored = read_store()
  local kept = vim.tbl_filter(function(p) return p.name ~= name end, stored)
  if #kept == #stored then
    vim.notify(("projects: unknown name '%s'"):format(name), vim.log.levels.ERROR)
    return
  end
  local i = HueyProjects.current_index()
  if i and list()[i].name == name then
    vim.notify(
      ("projects: can't remove %s: this nvim is in it"):format(name),
      vim.log.levels.ERROR
    )
    return
  end
  for _, ws in ipairs(running_workspaces(name)) do
    stop_one(sock_for(name, ws))
  end
  write_store(kept)
  return true
end

--- Pick a folder under home and add it as a project. Hidden folders, Library
--- and anything gitignored are left out.
function HueyProjects.pick_add()
  local home = vim.uv.os_homedir()
  local choose = function(item)
    if not item then return end
    vim.schedule(function() HueyProjects.add(item.path) end)
  end

  if not has_pick() then
    if vim.fn.executable('fd') == 0 then
      -- no folder list to pick from: ask for one
      return vim.ui.input({ prompt = 'Add project: ', completion = 'dir', default = home .. '/' }, function(dir)
        if dir and dir ~= '' then HueyProjects.add(dir) end
      end)
    end
    return vim.system(fd_cmd, { cwd = home, text = true }, function(out)
      local items = fd_items(vim.split(out.stdout or '', '\n'))
      vim.schedule(function() select(items, 'Add project', choose) end)
    end)
  end

  MiniPick.builtin.cli({
    command = fd_cmd,
    postprocess = fd_items,
    spawn_opts = { cwd = home },
  }, {
    source = { name = 'Add project', cwd = home, choose = choose },
  })
end

--- Run a Lua chunk in every running server, in `HueyProjects.servers()` order. This
--- server runs it in-process rather than over RPC.
--- @param code string Lua chunk; receives `args` as `...`
--- @param args any[]?
--- @return { project: string, workspace: string, result: any }[] nil results are skipped
function HueyProjects.collect(code, args)
  args = args or {}
  local out = {}
  for _, s in ipairs(HueyProjects.servers()) do
    local sock = sock_for(s.project, s.workspace)
    local res
    if is_self(sock) then
      res = assert(loadstring(code))(unpack(args))
    else
      res = rpc_lua(sock, code, args)
    end
    if res ~= nil then
      out[#out + 1] = { project = s.project, workspace = s.workspace, result = res }
    end
  end
  return out
end

--- Run a Lua chunk in the server of workspace `ws` of project `name`, in
--- process when that is this one. Nil when the server is unreachable or the
--- chunk errors.
--- @param name string
--- @param ws string
--- @param code string Lua chunk; receives `args` as `...`
--- @param args any[]?
--- @return any
local function run_in(name, ws, code, args)
  args = args or {}
  local sock = sock_for(name, ws)
  if not is_self(sock) then return rpc_lua(sock, code, args) end
  local ok, res = pcall(assert(loadstring(code)), unpack(args))
  if ok then return res end
end

-- Terminals with a tabline status icon (see 'huey/term.lua'), plus running ones
-- that reported a status before but have none now, shown as idle, and running
-- ones `HueyProjects.add_agent()` started that have not reported yet. Runs of the
-- nvim-run skill report a status too, but they are not agents, so they are left out.
local list_bots = [[
  local term = rawget(_G, 'HueyTerm')
  local out = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buftype == 'terminal' and not vim.b[b].nvim_run then
      local prompt = vim.b[b].huey_prompt
      local running = vim.fn.jobwait({ vim.bo[b].channel }, 0)[1] == -1
      local icon = term and (term.get_icon(b) or (term.is_bot and term.is_bot(b) and '·'))
        or (prompt and running and '·')
      if icon then
        out[#out + 1] = {
          bufnr = b,
          name = vim.api.nvim_buf_get_name(b),
          icon = icon,
          title = vim.b[b].term_title,
          prompt = prompt,
          status = term and term.get_status and term.get_status(b),
        }
      end
    end
  end
  return out
]]

--- What a terminal's title says it is working on, or nil when it says nothing
--- useful. Claude Code titles are "<state glyph> <topic summary>"; the glyph
--- repeats the status icon, so it is dropped.
--- @param title string? `b:term_title`
--- @return string?
local function summary(title)
  if not title or title:match('^term://') then return nil end
  title = vim.trim((title:gsub('^[\128-\255]+%s+', '')))
  -- Claude Code's title before the first prompt
  if title == '' or title == 'Claude Code' then return nil end
  return title
end

--- Picker rows for every terminal with a status in a running server. Read
--- live from each server on every call; nothing is cached.
--- @return table[]
function HueyProjects.bot_items()
  local items = {}
  for _, r in ipairs(HueyProjects.collect(list_bots)) do
    for _, b in ipairs(r.result) do
      items[#items + 1] = {
        project = r.project,
        workspace = r.workspace,
        -- not `bufnr`: MiniPick would treat it as a buffer in this process
        remote_buf = b.bufnr,
        name = b.name,
        text = ('%s  %-12s %s'):format(
          b.icon,
          HueyProjects.label(r.project, r.workspace),
          summary(b.title) or b.prompt or vim.fn.fnamemodify(b.name, ':~')
        ),
      }
    end
  end
  return items
end

local refresh_ms = 1000

--- Pick a terminal with a status from any running server. Rows refresh
--- while the picker is open so the icons track the terminals.
function HueyProjects.pick_bots()
  local items = HueyProjects.bot_items()
  local choose = function(item)
    if not item then return end
    vim.schedule(
      function() HueyProjects.open_agent(item.project, item.workspace, item.remote_buf) end
    )
  end
  -- a plain list: no preview, and it does not refresh while open
  if not has_pick() then return select(items, 'Agents', choose) end

  local texts = function(list)
    return table.concat(vim.tbl_map(function(i) return i.text end, list), '\n')
  end
  local shown = texts(items)

  local timer = assert(vim.uv.new_timer())
  local stop = function()
    if timer:is_closing() then return end
    timer:stop()
    timer:close()
  end
  timer:start(
    refresh_ms,
    refresh_ms,
    vim.schedule_wrap(function()
      if not MiniPick.is_picker_active() then return stop() end
      local fresh = HueyProjects.bot_items()
      -- only on change: setting items moves the cursor back to the top
      if texts(fresh) == shown then return end
      shown = texts(fresh)
      MiniPick.set_picker_items(fresh)
    end)
  )
  vim.api.nvim_create_autocmd('User', {
    pattern = 'MiniPickStop',
    once = true,
    callback = stop,
  })

  MiniPick.start({
    source = {
      name = 'Bots (projects)',
      items = items,
      preview = function(buf_id, item)
        local lines = HueyProjects.agent_lines(item.project, item.workspace, item.remote_buf)
        vim.api.nvim_buf_set_lines(buf_id, 0, -1, false, lines)
        -- the latest output is the interesting part of a terminal
        local win = vim.fn.bufwinid(buf_id)
        if win ~= -1 then
          pcall(vim.api.nvim_win_set_cursor, win, { math.max(#lines, 1), 0 })
        end
      end,
      choose = choose,
    },
  })
end

--- @class huey.ProjectAgent
--- @field project string
--- @field workspace string
--- @field bufnr integer terminal buffer in that workspace's server
--- @field icon string
--- @field text string what it says it is working on, else its prompt
--- @field prompt string? what `HueyProjects.add_agent()` started it with
--- @field state string? idle | working | done | blocked | error; nil before
---   its first status or once it clears it
--- @field kind string? permission | question | auth, when blocked
--- @field progress integer? 0-100, when working
--- @field msg string? why it is blocked
--- @field started integer? epoch seconds of its first status
--- @field changed integer? epoch seconds its state last changed

--- Appends the agents `list_bots` found in a server to `out`.
--- @return huey.ProjectAgent[]
local function add_agent_rows(out, name, ws, bots)
  for _, b in ipairs(bots) do
    local status = b.status or {}
    out[#out + 1] = {
      project = name,
      workspace = ws,
      bufnr = b.bufnr,
      icon = b.icon,
      text = summary(b.title) or b.prompt or vim.fn.fnamemodify(b.name, ':~'),
      prompt = b.prompt,
      state = status.state,
      kind = status.kind,
      progress = status.progress,
      msg = status.msg,
      started = status.started,
      changed = status.changed,
    }
  end
  return out
end

--- Agent terminals in the server of workspace `ws` of project `name`, as
--- `HueyProjects.pick_bots()` lists them. Empty when the server is not running.
--- @param name string
--- @param ws string
--- @return huey.ProjectAgent[]
function HueyProjects.agents(name, ws)
  if not probe(sock_for(name, ws)) then return {} end
  return add_agent_rows({}, name, ws, run_in(name, ws, list_bots) or {})
end

--- Agent terminals in every running server of project `name`, or of every
--- project when `name` is nil, in `HueyProjects.servers()` order.
--- @param name string?
--- @return huey.ProjectAgent[]
function HueyProjects.all_agents(name)
  local out = {}
  for _, s in ipairs(HueyProjects.servers()) do
    if not name or s.project == name then
      add_agent_rows(out, s.project, s.workspace, run_in(s.project, s.workspace, list_bots) or {})
    end
  end
  return out
end

--- Same as `HueyProjects.all_agents()`, but asks every server at once without blocking
--- and passes the rows to `on_done` when all have answered or timed out. For
--- background polling, where a hung server must not freeze the editor.
--- @param on_done fun(agents: huey.ProjectAgent[])
--- @param name string?
function HueyProjects.all_agents_async(on_done, name)
  local servers = vim.tbl_filter(
    function(s) return not name or s.project == name end,
    HueyProjects.servers()
  )
  local results, pending = {}, #servers
  local finish = function()
    local out = {}
    for i, s in ipairs(servers) do
      add_agent_rows(out, s.project, s.workspace, results[i] or {})
    end
    on_done(out)
  end
  if pending == 0 then return vim.schedule(finish) end

  for i, s in ipairs(servers) do
    local got = function(res)
      results[i] = res
      pending = pending - 1
      if pending == 0 then finish() end
    end
    local sock = sock_for(s.project, s.workspace)
    if is_self(sock) then
      local ok, res = pcall(assert(loadstring(list_bots)))
      vim.schedule(function() got(ok and res or nil) end)
    else
      rpc_lua_async(sock, list_bots, {}, got)
    end
  end
end

-- Starts `cmd` in a new terminal buffer without showing it, so the UI on that
-- server stays where it is. The prompt is kept so the agent can be listed
-- before it reports a status.
local start_agent = [[
  local cmd, prompt = ...
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_call(buf, function() vim.fn.jobstart(cmd, { term = true }) end)
  vim.b[buf].huey_prompt = prompt
  return buf
]]

--- Starts an agent (`agent_cmd` with `prompt`) in a terminal of the server of
--- workspace `ws` of project `name`, starting the server if needed.
--- @param name string
--- @param ws string
--- @param prompt string
--- @return integer? bufnr of the terminal in that server
function HueyProjects.add_agent(name, ws, prompt)
  if not HueyProjects.ensure(name, ws) then return end
  local cmd = vim.list_extend(vim.deepcopy(opts.agent_cmd), { prompt })
  local buf = run_in(name, ws, start_agent, { cmd, prompt })
  if not buf then
    vim.notify(
      ('projects: failed to start an agent in %s'):format(HueyProjects.label(name, ws)),
      vim.log.levels.ERROR
    )
  end
  return buf
end

--- Deletes terminal `bufnr` in the server of workspace `ws` of project `name`,
--- which stops the agent in it.
--- @param name string
--- @param ws string
--- @param bufnr integer
--- @return boolean? true when the terminal is gone
function HueyProjects.remove_agent(name, ws, bufnr)
  local ok = run_in(
    name,
    ws,
    [[
      local buf = ...
      if not vim.api.nvim_buf_is_valid(buf) then return true end
      -- Neovim quietly keeps a buffer that is in the last regular window
      -- while a float is focused, as when the explorer is open, so move
      -- every window off it first
      for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        local alt = vim.api.nvim_win_call(win, function() return vim.fn.bufnr('#') end)
        if alt <= 0 or alt == buf or vim.fn.buflisted(alt) == 0 then
          alt = vim.api.nvim_create_buf(true, false)
        end
        vim.api.nvim_win_set_buf(win, alt)
      end
      vim.api.nvim_buf_delete(buf, { force = true })
      return not vim.api.nvim_buf_is_valid(buf)
    ]],
    { bufnr }
  )
  if not ok then
    vim.notify(
      ('projects: failed to stop an agent in %s'):format(HueyProjects.label(name, ws)),
      vim.log.levels.ERROR
    )
  end
  return ok
end

--- Lines of terminal `bufnr` in the server of workspace `ws` of project
--- `name`, without the blank lines a terminal pads its end with.
--- @param name string
--- @param ws string
--- @param bufnr integer
--- @return string[]
function HueyProjects.agent_lines(name, ws, bufnr)
  local lines = run_in(
    name,
    ws,
    'return vim.api.nvim_buf_get_lines(..., 0, -1, false)',
    { bufnr }
  ) or {}
  while #lines > 0 and lines[#lines] == '' do
    lines[#lines] = nil
  end
  return lines
end

--- Switches the server of workspace `ws` of project `name` to terminal
--- `bufnr`, then connects the UI to it when it is another server.
--- @param name string
--- @param ws string
--- @param bufnr integer
function HueyProjects.open_agent(name, ws, bufnr)
  run_in(name, ws, 'vim.cmd.buffer(...)', { bufnr })
  if not is_self(sock_for(name, ws)) then HueyProjects.connect(name, ws) end
end

-- Shows the first running jjui terminal. Failing that, it shows a jjui
-- terminal a session restored but nobody has entered yet: such a buffer
-- keeps its `term://` name but is not a terminal until shown, and showing it
-- starts jjui. Starts a new one when there is neither. Matches names ending
-- in `:jjui`, as `:term jjui` makes, or `/jjui`, as a full path to it makes.
local show_jjui = [[
  local function is_jjui(b) return vim.api.nvim_buf_get_name(b):match('^term://.*[:/]jjui$') end
  local bufs = vim.api.nvim_list_bufs()
  for _, b in ipairs(bufs) do
    if vim.bo[b].buftype == 'terminal'
      and is_jjui(b)
      and vim.fn.jobwait({ vim.bo[b].channel }, 0)[1] == -1
    then
      vim.cmd.buffer(b)
      return b
    end
  end
  for _, b in ipairs(bufs) do
    if vim.bo[b].buftype == '' and vim.bo[b].buflisted and is_jjui(b) then
      vim.cmd.buffer(b)
      return b
    end
  end
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_call(buf, function() vim.fn.jobstart('jjui', { term = true }) end)
  vim.cmd.buffer(buf)
  return buf
]]

--- Switches the server of workspace `ws` (default `default`) of project
--- `name` to its first running jjui terminal, starting one if there is none,
--- then connects the UI to it when it is another server.
--- @param name string
--- @param ws string?
function HueyProjects.open_jjui(name, ws)
  ws = ws or 'default'
  if not HueyProjects.ensure(name, ws) then return end
  if not run_in(name, ws, show_jjui) then
    vim.notify(
      ('projects: failed to open jjui in %s'):format(HueyProjects.label(name, ws)),
      vim.log.levels.ERROR
    )
    return
  end
  if not is_self(sock_for(name, ws)) then HueyProjects.connect(name, ws) end
end

-- Runs jj in `cwd`. Returns stdout, or nil and the error when it fails or
-- jj is not installed.
local function jj(cwd, args)
  local cmd = vim.list_extend({ 'jj', '--no-pager' }, args)
  local ok, out = pcall(
    function() return vim.system(cmd, { cwd = cwd, text = true }):wait() end
  )
  if not ok then return nil, out end
  if out.code ~= 0 then return nil, vim.trim(out.stderr) end
  return out.stdout
end

local function jj_failed(args, err)
  vim.notify(('projects: jj %s: %s'):format(args[1], err), vim.log.levels.ERROR)
end

--- jj workspaces of project `name`, the default one first. Nil when the
--- project is unknown or not a jj repo.
--- @param name string
--- @return { name: string, path: string }[]?
function HueyProjects.workspaces(name)
  local project = find(name)
  if not project then return end
  -- quietly nil for a plain folder or git repo
  if not jj(project.path, { 'root' }) then return end
  -- --ignore-working-copy: listing should not snapshot the working copy
  local args = {
    'workspace',
    'list',
    '--ignore-working-copy',
    '-T',
    -- stringify: a bare name is quoted when it holds spaces or symbols
    [[stringify(name) ++ "\t" ++ self.root() ++ "\n"]],
  }
  local out, err = jj(project.path, args)
  if not out then return jj_failed(args, err) end
  local list = {}
  for line in vim.gsplit(out, '\n', { trimempty = true }) do
    local ws, path = line:match('^(.-)\t(.*)$')
    if ws then
      local entry = { name = ws, path = vim.fs.normalize(path) }
      table.insert(list, ws == 'default' and 1 or #list + 1, entry)
    end
  end
  return list
end

--- Creates jj workspace `ws` for project `name` at
--- `<workspace_dir>/<name>/<ws>`. Its working copy sits on the same parent as
--- the project's own.
--- @param name string
--- @param ws string
--- @return string? path of the new workspace
function HueyProjects.add_workspace(name, ws)
  local project = find(name)
  if not project then
    vim.notify(("projects: unknown name '%s'"):format(name), vim.log.levels.ERROR)
    return
  end
  -- the name is also a folder name, so it can't nest or hide
  if ws == '' or ws:find('[/\\]') or ws:find('^%.') then
    vim.notify(
      ("projects: '%s' is not a valid workspace name"):format(ws),
      vim.log.levels.ERROR
    )
    return
  end
  local path = vim.fs.joinpath(opts.workspace_dir, name, ws)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local args = { 'workspace', 'add', '--name', ws, path }
  local out, err = jj(project.path, args)
  if not out then return jj_failed(args, err) end
  return path
end

--- Deletes jj workspace `ws` of project `name`: stops its server, and the
--- agents in it, then forgets it in jj and deletes its folder. Refuses
--- `default`, which is the project's own folder, and the workspace this nvim
--- is in.
--- @param name string
--- @param ws string
--- @return boolean? true when removed
function HueyProjects.remove_workspace(name, ws)
  local refuse = function(why)
    vim.notify(
      ("projects: can't remove %s: %s"):format(HueyProjects.label(name, ws), why),
      vim.log.levels.ERROR
    )
  end
  if ws == 'default' then return refuse('it is the project folder') end
  if HueyProjects.current_name() == name and HueyProjects.current_workspace() == ws then
    return refuse('this nvim is in it')
  end
  local found = vim
    .iter(HueyProjects.workspaces(name) or {})
    :find(function(w) return w.name == ws end)
  if not found then
    vim.notify(
      ("projects: %s has no workspace '%s'"):format(name, ws),
      vim.log.levels.ERROR
    )
    return
  end
  -- never delete the project folder or a folder holding it
  local real = function(p) return vim.fs.normalize(vim.fn.resolve(p)) .. '/' end
  if vim.startswith(real(find(name).path), real(found.path)) then
    return refuse('its folder holds the project')
  end

  local sock = sock_for(name, ws)
  if probe(sock) then stop_one(sock) end
  local args = { 'workspace', 'forget', ws }
  local out, err = jj(find(name).path, args)
  if not out then return jj_failed(args, err) end
  -- the folder may already be gone, which is fine
  local exists = vim.uv.fs_stat(found.path) ~= nil
  if exists and vim.fn.delete(found.path, 'rf') ~= 0 then
    vim.notify(
      ('projects: forgot %s but failed to delete %s'):format(HueyProjects.label(name, ws), found.path),
      vim.log.levels.ERROR
    )
    return
  end
  return true
end

--- Position of this server's project in `HueyProjects.names()`, or nil when it is none.
--- A project server knows by its own socket, whatever its cwd. Any other nvim
--- goes by cwd: a project's folder, or one of its workspaces under
--- `workspace_dir`.
--- @return number?
function HueyProjects.current_index()
  local all = list()
  local self = self_server()
  for i, p in ipairs(all) do
    if p.name == self then return i end
  end
  local cwd = vim.fn.resolve(vim.fn.getcwd())
  for i, p in ipairs(all) do
    if vim.fn.resolve(p.path) == cwd then return i end
    local ws_root = vim.fn.resolve(vim.fs.joinpath(opts.workspace_dir, p.name))
    if vim.fs.dirname(cwd) == ws_root then return i end
  end
end

function HueyProjects.current_name()
  local i = HueyProjects.current_index()
  if i then return list()[i].name end
  return vim.fn.fnamemodify(vim.fn.getcwd(), ':t')
end

--- Name of the jj workspace this nvim is in. A project server knows by its own
--- socket. Any other nvim goes by cwd: 'default' in the project's own folder,
--- the folder name under `workspace_dir` otherwise. Nil outside a project or a
--- jj repo. Read from the filesystem rather than jj, so it is cheap enough for
--- the statusline.
--- @return string?
function HueyProjects.current_workspace()
  local i = HueyProjects.current_index()
  if not i then return end
  local p = list()[i]
  local has_jj = vim.uv.fs_stat(vim.fs.joinpath(p.path, '.jj')) ~= nil
  local _, self_ws = self_server()
  if self_ws then
    if self_ws ~= 'default' or has_jj then return self_ws end
    return
  end
  local cwd = vim.fn.resolve(vim.fn.getcwd())
  local ws_root = vim.fn.resolve(vim.fs.joinpath(opts.workspace_dir, p.name))
  if vim.fs.dirname(cwd) == ws_root then return vim.fs.basename(cwd) end
  if cwd == vim.fn.resolve(p.path) and has_jj then return 'default' end
end

--- `HueyProjects.current_name()`, with the workspace after a slash unless it is
--- `default`, e.g. 'nvim/feature'.
--- @return string
function HueyProjects.current_label() return HueyProjects.label(HueyProjects.current_name(), HueyProjects.current_workspace()) end

function HueyProjects.starter_items()
  local items = {}
  for _, p in ipairs(list()) do
    items[#items + 1] = {
      name = p.name,
      action = ("lua require('huey.projects').connect('%s')"):format(p.name),
      section = 'Projects',
    }
  end
  return items
end

--- Project names: pinned first, then in the order they were added.
--- @return string[]
function HueyProjects.names()
  return vim.tbl_map(function(p) return p.name end, list())
end

--- Project paths, in the same order as `HueyProjects.names()`.
--- @return string[]
function HueyProjects.paths()
  return vim.tbl_map(function(p) return p.path end, list())
end

--- `:connect` to the server of the next/previous jj workspace of this
--- project, in `HueyProjects.workspaces()` order, starting it if needed; bound to `[w` /
--- `]w` / `[W` / `]W`. Shaped after `MiniBracketed.window()`.
--- @param direction string 'first' | 'backward' | 'forward' | 'last'
--- @param o table? { n_times = v:count1, wrap = true }
function HueyProjects.workspace_bracketed(direction, o)
  o = vim.tbl_deep_extend('force', { n_times = vim.v.count1, wrap = true }, o or {})

  local i = HueyProjects.current_index()
  if not i then
    return vim.notify('projects: not in a project', vim.log.levels.WARN)
  end
  local name = list()[i].name
  local all = HueyProjects.workspaces(name)
  if not all then
    return vim.notify(
      ('projects: %s is not a jj repo'):format(name),
      vim.log.levels.WARN
    )
  end

  -- a server is in the workspace it serves; any other nvim, the one its cwd is in
  local _, self_ws = self_server()
  local cwd = vim.fn.resolve(vim.fn.getcwd())
  local state = 0
  for j, w in ipairs(all) do
    local here
    if self_ws then
      here = w.name == self_ws
    else
      here = vim.fn.resolve(w.path) == cwd
    end
    if here then state = j end
  end
  local res = advance(state, #all, direction, o.n_times, o.wrap)
  if res == state or not all[res] then return end
  HueyProjects.connect(name, all[res].name)
end

--- Close this server, moving the UI to the next running one (`HueyProjects.servers()`
--- order, wrapping) when there is one: `:connect!` stops the server it
--- detaches from. With no other server running there is nowhere to land, so
--- just quit. An nvim that is no project server starts from the first.
function HueyProjects.quit()
  local all = HueyProjects.servers()
  local self_name, self_ws = self_server()
  local state = 0
  for j, s in ipairs(all) do
    if s.project == self_name and s.workspace == self_ws then state = j end
  end
  -- The next one, wrapping to the first. One step, whatever the count: this
  -- closes a server, so a stray count must not skip past others.
  local res = state < #all and state + 1 or 1
  local target = res ~= state and all[res]
  if not target then return vim.cmd('qa') end
  HueyProjects.connect(target.project, target.workspace, true)
end

function HueyProjects.setup(user)
  opts = vim.tbl_extend('force', defaults, user or {})
  cache = {}
  if not is_win then vim.fn.mkdir(opts.server_dir, 'p') end

  vim.api.nvim_create_user_command('ProjectConnect', function(o)
    local name, ws = parse_label(o.args)
    HueyProjects.connect(name, ws)
  end, {
    nargs = 1,
    complete = function()
      return vim.tbl_map(
        function(t) return HueyProjects.label(t.project, t.workspace) end,
        HueyProjects.targets()
      )
    end,
    desc = "Connect UI to a project workspace's nvim server (spawn if needed)",
  })

  vim.api.nvim_create_user_command('ProjectStop', function(o)
    -- a bare project name stops all of its servers
    local name, ws = parse_label(o.args)
    HueyProjects.stop(name, o.args:find('/') and ws or nil)
  end, {
    nargs = 1,
    complete = function()
      local out = HueyProjects.names()
      for _, s in ipairs(HueyProjects.servers()) do
        if s.workspace ~= 'default' then
          out[#out + 1] = HueyProjects.label(s.project, s.workspace)
        end
      end
      return out
    end,
    desc = "Stop a project's nvim servers, or one workspace's",
  })

  vim.api.nvim_create_user_command('ProjectQuit', HueyProjects.quit, {
    desc = 'Stop this server, connecting the UI to the next running one',
  })

  vim.api.nvim_create_user_command('ProjectBots', HueyProjects.pick_bots, {
    desc = 'Pick a terminal with a status from any running server',
  })

  vim.api.nvim_create_user_command(
    'ProjectAdd',
    function(o) return o.args == '' and HueyProjects.pick_add() or HueyProjects.add(o.args) end,
    {
      nargs = '?',
      complete = 'dir',
      desc = 'Add a folder as a project; picks one under home when none is given',
    }
  )
end

return HueyProjects
