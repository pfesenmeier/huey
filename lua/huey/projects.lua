--- *huey.projects* One nvim server per workspace
---
--- MIT License Copyright (c) 2026 Paul Fesenmeier
---
--- ==============================================================================
---
--- Features:
---
--- - A list of projects: folders you work in, each with a name. Pinned in the
---   config, or added with `:ProjectAdd` to a JSON file every nvim shares.
---
--- - One headless nvim server per workspace of each project, started on
---   demand and listening on `<server_dir>/<project>/<workspace>.sock`.
---   Workspaces are jj workspaces or git worktrees. The project's own folder
---   is its `default` workspace, so a folder in no repo has just that one.
---
--- - Moves your UI between servers with the built-in `:connect`, rather than
---   `:cd`, so every workspace keeps its own buffers, windows and terminals.
---
--- - Creates and removes workspaces outside the repo, in
---   `<workspace_dir>/<project>/<workspace>`.
---
--- - Starts, lists, opens and stops agents in any server over RPC. Any
---   program in `agents` can be started; any program that reports through
---   OSC 7501 (see |HueyTerm-protocol|) is listed with its state. |huey.explorer| is built on this.
---
--- - Pickers for workspaces, folders to add and agents.
---
--- # Concepts ~
---
--- - Label: how a server is shown and typed. The project name for its
---   `default` workspace, `<project>/<workspace>` otherwise (`nvim/feature`).
--- - Current project and workspace: the ones whose socket this server listens
---   on, whatever its cwd. An nvim that is no project server (the UI's own)
---   goes by cwd: a project's folder, or a workspace under
---   `<workspace_dir>/<project>/`.
--- - The UI's own nvim is no project server, and is not reachable through
---   this module. Connecting to a project whose path is the UI's startup
---   directory starts a separate server for it, and leaves the UI's own
---   session idle in the background.
--- - `:detach` (built-in) drops the UI off a server without stopping it.
---
--- # Dependencies ~
---
--- Needs no other huey module and no other plugin.
---
--- - 'mini.pick', when set up, for the pickers. Otherwise they use
---   |vim.ui.select()|, and the agent picker has no preview and does not
---   refresh while open.
--- - `jj` or `git` for workspaces. A jj repo uses jj workspaces, any other
---   git repo git worktrees (see `vcs` in |HueyProjects.config|). In a folder
---   that is in neither, a project has only its `default` workspace.
--- - `fd` for the folder list of |HueyProjects.pick_add()|. Without it and
---   'mini.pick', it asks for a path.
--- - |huey.term| in each server, for agent states.
---
--- # Setup ~
---
--- This module needs a setup with `require('huey.projects').setup({})`
--- (replace `{}` with your `config` table). It creates the global Lua table
--- `HueyProjects`, which you can use for scripting or manually (with
--- `:lua HueyProjects.*`), and the commands below.
---
--- See |HueyProjects.config| for `config` structure and default values.
---
--- Set it up early (not lazily) when a start screen lists projects: >lua
---
---   require('mini.starter').setup({
---     header = function() return 'Project: ' .. HueyProjects.current_name() end,
---     items = { HueyProjects.starter_items },
---   })
--- <
--- # Commands ~
---
--- - `:ProjectAdd [dir]` - add `dir` as a project named after its folder, or
---   pick a folder under home (`fd`, up to 4 levels deep, skipping hidden
---   folders, `Library`, `node_modules` and anything gitignored). A name
---   already in use gets its parent folder prefixed (`work-api`).
--- - `:ProjectConnect <label>` - connect the UI to that server, starting it if
---   needed.
--- - `:ProjectStop <label>` - stop that server, or every server of a project
---   given by name, and leave the UI where it is.
--- - `:ProjectQuit` - stop this server and land on the next running one
---   (project order, then workspace order, wrapping), or quit when there is
---   none. See |HueyProjects.quit()|.
--- - `:ProjectBots` - pick an agent in any running server. See
---   |HueyProjects.pick_bots()|.
---
--- # Mappings ~
---
--- The module creates no mappings. Suggested ones: >lua
---
---   local p = require('huey.projects')
---   vim.keymap.set('n', '<Leader>pa', p.pick_add, { desc = 'Add project' })
---   vim.keymap.set('n', '<Leader>fw', p.pick, { desc = 'Workspaces' })
---   vim.keymap.set('n', '<Leader>fB', p.pick_bots, { desc = 'Agents' })
---   vim.keymap.set('n', '<Leader>wq', p.quit, { desc = 'Quit server' })
--- <
--- # Limitations ~
---
--- - Not supported on Windows, where agent statuses can't reach nvim.
--- - On macOS a socket path is capped at 104 bytes, so long project and
---   workspace names can fail to start a server.
---@tag HueyProjects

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

--- Module config
---
--- Default values:
---@eval return MiniDoc.afterlines_to_code(MiniDoc.current.eval_section)
---
--- # Options ~
---
--- `store` - JSON file holding a list of `{ "name": ..., "path": ... }`.
--- `:ProjectAdd` appends to it, and it can be edited by hand. Every server
--- re-reads it when it changes, so a project added in one shows up in all.
---
--- `pinned` - projects always listed first, whatever the store holds, as
--- `{ name = ..., path = ... }`. They can't be removed. A stored project with
--- the same path is skipped. Example: >lua
---   require('huey.projects').setup({
---     pinned = { { name = 'nvim', path = '~/nvim' } },
---   })
--- <
--- `server_dir` - where servers listen, as `<server_dir>/<project>/<ws>.sock`.
--- It must be the same in every nvim. Without `$XDG_RUNTIME_DIR` (e.g. on
--- macOS) `stdpath('run')` differs per process, so `$TMPDIR` is used instead.
---
--- `vcs` - version control systems that give a project workspaces, tried in
--- this order: `'jj'` (jj workspaces) and `'git'` (git worktrees). A repo
--- that is both, as jj's colocated repos are, uses the first. Use `{ 'git' }`
--- to ignore jj, or `{}` for no workspaces besides `default`.
---
--- `vcs_ui` - program the explorer's `J` runs in a terminal, by version
--- control system. A key left out keeps its default.
---
--- `workspace_dir` - new workspaces go in
--- `<workspace_dir>/<project>/<workspace>`, outside the repo, so they never
--- show up in its own file listings.
---
--- `agents` - programs |HueyProjects.add_agent()| can start, by name. Each is
--- a command list, to which the prompt is appended as the last argument, or
--- a function that takes the prompt and returns the command list. Any
--- program works; only those that report through OSC 7501 (see
--- |HueyTerm-protocol|) show a state. Example: >lua
---   require('huey.projects').setup({
---     agents = {
---       claude = { 'claude' },
---       codex = { 'codex' },
---       -- the prompt after a flag
---       aider = function(prompt) return { 'aider', '--message', prompt } end,
---     },
---     agent = 'claude',
---   })
--- <
--- Names given are added to the defaults, so `claude` stays unless you
--- replace it.
---
--- `agent` - name in `agents` started when a prompt names none. A prompt
--- starting with `@<name> ` starts that agent instead, e.g.
--- `@codex fix the tests`.
HueyProjects.config = {
  -- JSON list of projects that `:ProjectAdd` appends to
  --minidoc_replace_start store = <stdpath('data')>/projects.json,
  store = vim.fn.stdpath('data') .. '/projects.json',
  --minidoc_replace_end

  -- Projects always listed first
  pinned = {},

  -- Where servers listen
  --minidoc_replace_start server_dir = <stdpath('run')>/projects, -- $TMPDIR/nvim-projects-<user> without $XDG_RUNTIME_DIR
  server_dir = default_server_dir(),
  --minidoc_replace_end

  -- Version control systems for workspaces, in order of preference
  vcs = { 'jj', 'git' },

  -- What |HueyProjects.open_vcs_ui()| runs, by version control system
  vcs_ui = { jj = 'jjui', git = 'lazygit' },

  -- Where new workspaces go
  --minidoc_replace_start workspace_dir = <stdpath('data')>/workspaces,
  workspace_dir = vim.fn.stdpath('data') .. '/workspaces',
  --minidoc_replace_end

  -- Programs that can be started as agents, by name
  agents = { claude = { 'claude' } },

  -- Agent started when a prompt names none
  agent = 'claude',
}
--minidoc_afterlines_end

local defaults = HueyProjects.config
local opts = defaults

-- Each workspace of a project gets its own server, at
-- `<server_dir>/<project>/<workspace>.sock`. The project's own folder is the
-- `default` workspace, in a repo or not.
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
local function ui_select(items, prompt, choose)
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

-- `default` first, then by name, as workspace lists are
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
    -- named pipes can't be listed by folder, so ask what there could be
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
--- workspace order. A project in no repo has only `default`.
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
  if not has_pick() then return ui_select(items, 'Projects', choose) end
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
      vim.schedule(function() ui_select(items, 'Add project', choose) end)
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
          agent = vim.b[b].huey_agent,
          status = term and term.get_status and term.get_status(b),
        }
      end
    end
  end
  return out
]]

--- What an agent says it is working on, or nil when it says nothing useful:
--- the `title` of its status, else its terminal title. A title that leads
--- with a state glyph, as Claude Code's do, has the glyph dropped, since it
--- repeats the status icon. A title that is only the program's name says
--- nothing.
--- @param b table a row of `list_bots`
--- @return string?
local function summary(b)
  local status_title = b.status and b.status.title
  if status_title and vim.trim(status_title) ~= '' then return vim.trim(status_title) end
  local title = b.title
  if not title or title:match('^term://') then return nil end
  title = vim.trim((title:gsub('^[\128-\255]+%s+', '')))
  local app = b.status and b.status.app
  local names = { '', 'Claude Code', b.agent, app }
  for _, n in pairs(names) do
    if title:lower() == n:lower() then return nil end
  end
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
          summary(b) or b.prompt or vim.fn.fnamemodify(b.name, ':~')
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
  if not has_pick() then return ui_select(items, 'Agents', choose) end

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
--- @field agent string? name in `agents` it was started as, else the `app`
---   of its status (e.g. `claude-code`)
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
      text = summary(b) or b.prompt or vim.fn.fnamemodify(b.name, ':~'),
      prompt = b.prompt,
      agent = b.agent or status.app,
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
  local cmd, prompt, agent = ...
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_call(buf, function() vim.fn.jobstart(cmd, { term = true }) end)
  vim.b[buf].huey_prompt = prompt
  vim.b[buf].huey_agent = agent
  return buf
]]

--- Splits a leading `@<agent> ` off `text` when `<agent>` is a name in
--- `agents` of |HueyProjects.config|. Any other `@` is part of the prompt,
--- so file mentions like `@src/main.lua` pass through.
--- @param text string
--- @return string? agent, string prompt
function HueyProjects.parse_prompt(text)
  local agent, rest = text:match('^@(%S+)%s+(.*)$')
  if not agent then agent, rest = text:match('^@(%S+)$'), '' end
  if agent and (opts.agents or {})[agent] then return agent, rest end
  return nil, text
end

--- The command that starts `agent` with `prompt`, or nil and why not.
--- @param agent string
--- @param prompt string
--- @return string[]?, string?
local function agent_cmd(agent, prompt)
  local spec = (opts.agents or {})[agent]
  if type(spec) == 'function' then
    local ok, cmd = pcall(spec, prompt)
    if not ok then return nil, cmd end
    spec = cmd
  end
  if type(spec) ~= 'table' or #spec == 0 then return nil, ("no agent named '%s'"):format(agent) end
  if type(opts.agents[agent]) == 'function' then return spec end
  local cmd = vim.deepcopy(spec)
  if prompt ~= '' then cmd[#cmd + 1] = prompt end
  return cmd
end

--- Starts an agent in a terminal of the server of workspace `ws` of project
--- `name`, starting the server if needed. The agent is `agent`, else the one
--- `prompt` names with a leading `@<name> ` (see
--- |HueyProjects.parse_prompt()|), else `agent` of |HueyProjects.config|.
--- @param name string
--- @param ws string
--- @param prompt string
--- @param agent string? name in `agents` of |HueyProjects.config|
--- @return integer? bufnr of the terminal in that server
function HueyProjects.add_agent(name, ws, prompt, agent)
  if not agent then
    agent, prompt = HueyProjects.parse_prompt(prompt)
    agent = agent or opts.agent
  end
  local cmd, err = agent_cmd(agent, prompt)
  if not cmd then return vim.notify('projects: ' .. err, vim.log.levels.ERROR) end
  if not HueyProjects.ensure(name, ws) then return end
  local buf = run_in(name, ws, start_agent, { cmd, prompt, agent })
  if not buf then
    vim.notify(
      ('projects: failed to start %s in %s'):format(agent, HueyProjects.label(name, ws)),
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

-- Shows the first running terminal of program `...`. Failing that, it shows
-- one a session restored but nobody has entered yet: such a buffer keeps its
-- `term://` name but is not a terminal until shown, and showing it starts the
-- program. Starts a new one when there is neither. Matches names ending in
-- `:<prog>`, as `:term <prog>` makes, or `/<prog>`, as a full path makes.
local show_ui = [[
  local prog = ...
  local function is_ui(b)
    return vim.api.nvim_buf_get_name(b):match('^term://.*[:/]' .. vim.pesc(prog) .. '$')
  end
  local bufs = vim.api.nvim_list_bufs()
  for _, b in ipairs(bufs) do
    if vim.bo[b].buftype == 'terminal'
      and is_ui(b)
      and vim.fn.jobwait({ vim.bo[b].channel }, 0)[1] == -1
    then
      vim.cmd.buffer(b)
      return b
    end
  end
  for _, b in ipairs(bufs) do
    if vim.bo[b].buftype == '' and vim.bo[b].buflisted and is_ui(b) then
      vim.cmd.buffer(b)
      return b
    end
  end
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_call(buf, function() vim.fn.jobstart(prog, { term = true }) end)
  vim.cmd.buffer(buf)
  return buf
]]

--- Switches the server of workspace `ws` (default `default`) of project
--- `name` to its first running terminal of the program for its version
--- control system (`vcs_ui` of |HueyProjects.config|: jjui or lazygit),
--- starting one if there is none, then connects the UI to it when it is
--- another server.
--- @param name string
--- @param ws string?
function HueyProjects.open_vcs_ui(name, ws)
  ws = ws or 'default'
  local kind = HueyProjects.vcs(name)
  if not kind then
    return vim.notify(('projects: %s is not in a jj or git repo'):format(name), vim.log.levels.WARN)
  end
  local prog = (opts.vcs_ui or {})[kind] or defaults.vcs_ui[kind]
  if not HueyProjects.ensure(name, ws) then return end
  if not run_in(name, ws, show_ui, { prog }) then
    vim.notify(
      ('projects: failed to open %s in %s'):format(prog, HueyProjects.label(name, ws)),
      vim.log.levels.ERROR
    )
    return
  end
  if not is_self(sock_for(name, ws)) then HueyProjects.connect(name, ws) end
end

-- Runs `cmd` in `cwd`. Returns stdout, or nil and the error when it fails
-- or its program is not installed.
local function exec(cwd, cmd)
  local ok, out = pcall(function() return vim.system(cmd, { cwd = cwd, text = true }):wait() end)
  if not ok then return nil, out end
  if out.code ~= 0 then return nil, vim.trim(out.stderr) end
  return out.stdout
end

-- What each version control system does for workspaces. Every function runs
-- in the project's folder `root`; on failure it returns nil and a message
-- naming the command that failed.
local backends = {}

local function jj(root, args) return exec(root, vim.list_extend({ 'jj', '--no-pager' }, args)) end

local function git(root, args) return exec(root, vim.list_extend({ 'git' }, args)) end

-- `prog` and `args` as a message prefix, e.g. 'jj workspace add'
local function failed(prog, args, err) return nil, ('%s %s %s: %s'):format(prog, args[1], args[2] or '', err) end

backends.jj = {
  is_repo = function(root) return jj(root, { 'root' }) ~= nil end,

  list = function(root)
    -- --ignore-working-copy: listing should not snapshot the working copy
    local args = {
      'workspace',
      'list',
      '--ignore-working-copy',
      '-T',
      -- stringify: a bare name is quoted when it holds spaces or symbols
      [[stringify(name) ++ "\t" ++ self.root() ++ "\n"]],
    }
    local out, err = jj(root, args)
    if not out then return failed('jj', args, err) end
    local list = {}
    for line in vim.gsplit(out, '\n', { trimempty = true }) do
      local ws, path = line:match('^(.-)\t(.*)$')
      if ws then
        local entry = { name = ws, path = vim.fs.normalize(path) }
        table.insert(list, ws == 'default' and 1 or #list + 1, entry)
      end
    end
    return list
  end,

  add = function(root, ws, path)
    local args = { 'workspace', 'add', '--name', ws, path }
    local out, err = jj(root, args)
    if not out then return failed('jj', args, err) end
    return true
  end,

  -- jj keeps the working copy's commit, so nothing is lost
  remove = function(root, ws)
    local args = { 'workspace', 'forget', ws }
    local out, err = jj(root, args)
    if not out then return failed('jj', args, err) end
    return true
  end,
}

-- A git worktree's name is its folder's name: worktrees made here live at
-- `<workspace_dir>/<project>/<name>`. The main worktree is `default`.
backends.git = {
  is_repo = function(root) return git(root, { 'rev-parse', '--show-toplevel' }) ~= nil end,

  list = function(root)
    local args = { 'worktree', 'list', '--porcelain' }
    local out, err = git(root, args)
    if not out then return failed('git', args, err) end
    local list = {}
    -- one block per worktree, separated by blank lines
    for block in vim.gsplit(out, '\n\n', { plain = true, trimempty = true }) do
      local path = block:match('^worktree (.-)\n') or block:match('^worktree (.*)$')
      local bare = block:find('\nbare') ~= nil
      if path and not bare then
        path = vim.fs.normalize(path)
        local name = #list == 0 and 'default' or vim.fs.basename(path)
        list[#list + 1] = { name = name, path = path }
      end
    end
    return list
  end,

  -- Checks out branch `ws`, made from the project's HEAD when it does not
  -- exist yet. Branch names can't hold spaces, so those become dashes.
  add = function(root, ws, path)
    local branch = ws:gsub('%s+', '-')
    local exists = git(root, { 'show-ref', '--verify', '--quiet', 'refs/heads/' .. branch }) ~= nil
    local args = exists and { 'worktree', 'add', path, branch } or { 'worktree', 'add', '-b', branch, path }
    local out, err = git(root, args)
    if not out then return failed('git', args, err) end
    return true
  end,

  -- Keeps the branch. Refuses a worktree with changes, as git does, since
  -- removing it would lose them.
  remove = function(root, _, path)
    if vim.uv.fs_stat(path) == nil then
      local args = { 'worktree', 'prune' }
      local out, err = git(root, args)
      if not out then return failed('git', args, err) end
      return true
    end
    local args = { 'worktree', 'remove', path }
    local out, err = git(root, args)
    if not out then return failed('git', args, err) end
    return true
  end,
}

--- Version control system of project `name`: the first in `vcs` of
--- |HueyProjects.config| whose program is installed and finds a repo in the
--- project's folder.
--- @param name string
--- @return 'jj'|'git'|nil
function HueyProjects.vcs(name)
  local project = find(name)
  if not project then return end
  for _, kind in ipairs(opts.vcs or {}) do
    local backend = backends[kind]
    if backend and backend.is_repo(project.path) then return kind end
  end
end

--- Workspaces of project `name`, the default one first: jj workspaces or git
--- worktrees, see |HueyProjects.vcs()|. Nil when the project is unknown or
--- in no repo.
--- @param name string
--- @return { name: string, path: string }[]?
function HueyProjects.workspaces(name)
  local kind = HueyProjects.vcs(name)
  -- quietly nil for a plain folder
  if not kind then return end
  local list, err = backends[kind].list(find(name).path)
  if not list then return vim.notify('projects: ' .. err, vim.log.levels.ERROR) end
  return list
end

--- Creates workspace `ws` for project `name` at
--- `<workspace_dir>/<name>/<ws>`. With jj, its working copy sits on the same
--- parent as the project's own. With git, it is a worktree on branch `ws`
--- (spaces become dashes), made from the project's HEAD unless it exists.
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
  if ws == '' or ws == 'default' or ws:find('[/\\]') or ws:find('^%.') then
    vim.notify(("projects: '%s' is not a valid workspace name"):format(ws), vim.log.levels.ERROR)
    return
  end
  local kind = HueyProjects.vcs(name)
  if not kind then
    vim.notify(('projects: %s is not in a jj or git repo'):format(name), vim.log.levels.ERROR)
    return
  end
  local path = vim.fs.joinpath(opts.workspace_dir, name, ws)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local ok, err = backends[kind].add(project.path, ws, path)
  if not ok then return vim.notify('projects: ' .. err, vim.log.levels.ERROR) end
  return path
end

--- Deletes workspace `ws` of project `name`: stops its server, and the
--- agents in it, then forgets it and deletes its folder. With jj its commit
--- is kept; with git its branch is, and a worktree with uncommitted changes
--- is refused before anything stops. Refuses `default`, which is the
--- project's own folder, and the workspace this nvim is in.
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
  local kind = HueyProjects.vcs(name)
  if kind == 'git' and vim.uv.fs_stat(found.path) then
    local changes = git(found.path, { 'status', '--porcelain' })
    if changes ~= '' then return refuse(changes and 'it has uncommitted changes' or 'git status failed in it') end
  end

  local sock = sock_for(name, ws)
  if probe(sock) then stop_one(sock) end
  local ok, err = backends[kind].remove(find(name).path, ws, found.path)
  if not ok then return vim.notify('projects: ' .. err, vim.log.levels.ERROR) end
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

--- Name of the current project, or the cwd's folder name outside one. See
--- the concepts in |huey.projects|.
--- @return string
function HueyProjects.current_name()
  local i = HueyProjects.current_index()
  if i then return list()[i].name end
  return vim.fn.fnamemodify(vim.fn.getcwd(), ':t')
end

--- Name of the workspace this nvim is in. A project server knows by its own
--- socket. Any other nvim goes by cwd: 'default' in the project's own folder,
--- the folder name under `workspace_dir` otherwise. Nil outside a project, or
--- in a project whose folder holds no `.jj` or `.git` of a system in `vcs`.
--- Read from the filesystem rather than jj or git, so it is cheap enough for
--- the statusline.
--- @return string?
function HueyProjects.current_workspace()
  local i = HueyProjects.current_index()
  if not i then return end
  local p = list()[i]
  -- read from the folder rather than jj or git, to stay cheap
  local has_repo = vim.iter(opts.vcs or {}):any(
    function(kind) return vim.uv.fs_stat(vim.fs.joinpath(p.path, '.' .. kind)) ~= nil end
  )
  local _, self_ws = self_server()
  if self_ws then
    if self_ws ~= 'default' or has_repo then return self_ws end
    return
  end
  local cwd = vim.fn.resolve(vim.fn.getcwd())
  local ws_root = vim.fn.resolve(vim.fs.joinpath(opts.workspace_dir, p.name))
  if vim.fs.dirname(cwd) == ws_root then return vim.fs.basename(cwd) end
  if cwd == vim.fn.resolve(p.path) and has_repo then return 'default' end
end

--- `HueyProjects.current_name()`, with the workspace after a slash unless it is
--- `default`, e.g. 'nvim/feature'.
--- @return string
function HueyProjects.current_label()
  return HueyProjects.label(HueyProjects.current_name(), HueyProjects.current_workspace())
end

--- Items for 'mini.starter', one per project in the `Projects` section,
--- connecting to its `default` workspace.
--- @return table[]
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

--- Module setup
---
---@param config table|nil Module config table. See |HueyProjects.config|.
---
---@usage >lua
---   require('huey.projects').setup() -- use default config
---   -- OR
---   require('huey.projects').setup({}) -- replace {} with your config table
--- <
function HueyProjects.setup(config)
  opts = vim.tbl_extend('force', defaults, config or {})
  -- agents add to the defaults, so naming one more keeps `claude`
  opts.agents = vim.tbl_extend('force', defaults.agents, (config or {}).agents or {})
  HueyProjects.config = opts
  _G.HueyProjects = HueyProjects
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
