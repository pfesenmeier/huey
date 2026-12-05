--- *huey.projects* One nvim server per workspace
---
--- MIT License Copyright (c) 2026 Paul Fesenmeier
---
--- ==============================================================================
---
--- Features:
---
--- - A list of projects: folders you work in, each with a name, added with
---   `:HueyProjectAdd` to a JSON file every nvim shares.
---
--- - One headless nvim server per workspace of each project, started when
---   needed. A workspace is a jj workspace or a git worktree; the project's
---   own folder is its `default` workspace, so a folder in no repo has just
---   that one.
---
--- - Moves your UI between workspaces with the built-in `:connect`, rather
---   than `:cd`, so every workspace keeps its own buffers, windows and
---   terminals.
---
--- - Creates and removes workspaces outside the repo, in
---   `<workspace_dir>/<project>/<workspace>`.
---
--- - Starts, lists, opens and stops agents in any workspace. The agent is
---   whatever `agent_cmd` runs; one that reports through OSC 7501 (see
---   |HueyTerm-protocol|) is listed with its state. |huey.explorer| is built
---   on this.
---
--- - Pickers for workspaces and for folders to add.
---
--- # Concepts ~
---
--- - Label: how a workspace is shown and typed. The project name for its
---   `default` workspace, `<project>/<workspace>` otherwise (`nvim/feature`).
--- - Current project and workspace: the ones this nvim serves. The nvim you
---   started yourself serves none, so it goes by its cwd: a project's folder,
---   or a workspace under `<workspace_dir>/<project>/`.
--- - Connecting to a project whose folder is where you started nvim starts a
---   separate server for it, and leaves your own session idle behind it.
--- - `:detach` (built-in) drops the UI off a server without stopping it.
---
--- # Dependencies ~
---
--- Needs no other huey module and no other plugin.
---
--- - 'mini.pick', when set up, for the pickers. Otherwise they use
---   |vim.ui.select()|.
--- - `jj` or `git` for workspaces. A jj repo uses jj workspaces, any other
---   git repo git worktrees. In a folder in neither, a project has only its
---   `default` workspace.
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
---     items = { HueyProjects.starter_items },
---   })
--- <
--- # Commands ~
---
--- - `:HueyProjectAdd [dir]` - add `dir` as a project named after its folder,
---   or pick a folder under home (`fd`, up to 4 levels deep, skipping hidden
---   folders, `Library`, `node_modules` and anything gitignored). A name
---   already in use gets its parent folder prefixed (`work-api`).
--- - `:HueyProjectConnect <label>` - move the UI to that workspace, starting
---   its server if needed.
--- - `:HueyProjectStop <label>` - stop that workspace's server, or every one
---   of a project given by name, and leave the UI where it is.
--- - `:HueyProjectQuit` - stop this server and move to the next running one,
---   or quit when there is none. See |HueyProjects.quit()|.
---
--- # Mappings ~
---
--- The module creates no mappings. Suggested ones: >lua
---
---   vim.keymap.set('n', '<Leader>pa', function() HueyProjects.pick_add() end, { desc = 'Add project' })
---   vim.keymap.set('n', '<Leader>fw', function() HueyProjects.pick() end, { desc = 'Workspaces' })
---   vim.keymap.set('n', '<Leader>wq', function() HueyProjects.quit() end, { desc = 'Quit workspace' })
--- <
--- # Limitations ~
---
--- - Not supported on Windows, where agent statuses can't reach nvim.
--- - On macOS a socket path is capped at 104 bytes, so long project and
---   workspace names can fail to start a server.
---@tag HueyProjects

local HueyProjects = {}
local H = {}

--- Module setup
---
---@param config table|nil Module config table. See |HueyProjects.config|.
---
---@usage >lua
---   require('huey.projects').setup() -- use default config
---   -- OR
---   require('huey.projects').setup({}) -- replace {} with your config table
--- <
HueyProjects.setup = function(config)
  _G.HueyProjects = HueyProjects
  HueyProjects.config = vim.tbl_extend('force', H.default_config, config or {})
  H.store_cache = {}
  vim.fn.mkdir(HueyProjects.config.server_dir, 'p')
  H.create_commands()
end

--- Module config
---
--- Default values:
---@eval return MiniDoc.afterlines_to_code(MiniDoc.current.eval_section)
---
--- # Options ~
---
--- `store` - JSON file holding a list of `{ "name": ..., "path": ... }`.
--- `:HueyProjectAdd` appends to it, and it can be edited by hand. Every
--- server re-reads it when it changes, so a project added in one shows up in
--- all. Point it at a file in your dotfiles to keep the list with them.
---
--- `server_dir` - where servers listen, as `<server_dir>/<project>/<ws>.sock`.
--- It must be the same in every nvim. Without `$XDG_RUNTIME_DIR` (e.g. on
--- macOS) `stdpath('run')` differs per process, so `$TMPDIR` is used instead.
---
--- `workspace_dir` - new workspaces go in
--- `<workspace_dir>/<project>/<workspace>`, outside the repo, so they never
--- show up in its own file listings.
---
--- `agent_cmd` - the agent |HueyProjects.add_agent()| starts in a new
--- terminal. A command list, to which the prompt is appended as the last
--- argument, or a function that takes the prompt and returns the command
--- list, for an agent that takes it after a flag. One agent at a time: any
--- program works, and only one that reports through OSC 7501 (see
--- |HueyTerm-protocol|) shows a state. Examples: >lua
---   -- Codex: the prompt is its last argument
---   require('huey.projects').setup({ agent_cmd = { 'codex' } })
---
---   -- OpenCode: the prompt goes after a flag
---   require('huey.projects').setup({
---     agent_cmd = function(prompt) return { 'opencode', '--prompt', prompt } end,
---   })
--- <
HueyProjects.config = {
  -- JSON list of projects that `:HueyProjectAdd` appends to
  --minidoc_replace_start store = <stdpath('data')>/projects.json,
  store = vim.fn.stdpath('data') .. '/projects.json',
  --minidoc_replace_end

  -- Where servers listen
  --minidoc_replace_start server_dir = <stdpath('run')>/projects, -- $TMPDIR/nvim-projects-<user> without $XDG_RUNTIME_DIR
  server_dir = (function()
    if vim.env.XDG_RUNTIME_DIR and vim.env.XDG_RUNTIME_DIR ~= '' then
      return vim.fn.stdpath('run') .. '/projects'
    end
    local tmp = (vim.env.TMPDIR or '/tmp'):gsub('/+$', '')
    return tmp .. '/nvim-projects-' .. (vim.env.USER or vim.env.LOGNAME or 'user')
  end)(),
  --minidoc_replace_end

  -- Where new workspaces go
  --minidoc_replace_start workspace_dir = <stdpath('data')>/workspaces,
  workspace_dir = vim.fn.stdpath('data') .. '/workspaces',
  --minidoc_replace_end

  -- The agent: a command the prompt is appended to, or a function from the
  -- prompt to a command
  agent_cmd = { 'claude' },
}
--minidoc_afterlines_end

-- Projects -------------------------------------------------------------------

--- Every project, in the order it was added.
---@return { name: string, path: string }[]
HueyProjects.list = function()
  local out = {}
  for _, p in ipairs(H.read_store()) do
    local path = vim.fs.normalize(p.path)
    local seen = vim.iter(out):any(function(o) return H.same_path(o.path, path) end)
    if not seen then out[#out + 1] = { name = p.name, path = path } end
  end
  return out
end

--- The project and workspace this nvim is in, or nil outside any project.
--- A project server knows by its own socket, whatever its cwd. Any other nvim
--- goes by cwd: a project's folder, or one of its workspaces under
--- `workspace_dir`. Read from the filesystem rather than jj or git, so it is
--- cheap enough for a statusline.
---@return { index: integer, name: string, path: string, workspace: string? }?
---   `index` is its place in |HueyProjects.list()|. `workspace` is nil in a
---   project whose folder is in no jj or git repo.
HueyProjects.current = function()
  local all = HueyProjects.list()
  local self_name, self_ws = H.self_server()
  local cwd = vim.fn.resolve(vim.fn.getcwd())
  for i, p in ipairs(all) do
    local out = { index = i, name = p.name, path = p.path }
    local has_repo = vim.uv.fs_stat(p.path .. '/.jj') or vim.uv.fs_stat(p.path .. '/.git')
    local ws_root = vim.fn.resolve(vim.fs.joinpath(HueyProjects.config.workspace_dir, p.name))
    if self_name then
      if p.name == self_name then
        if self_ws ~= 'default' or has_repo then out.workspace = self_ws end
        return out
      end
    elseif vim.fs.dirname(cwd) == ws_root then
      out.workspace = vim.fs.basename(cwd)
      return out
    elseif cwd == vim.fn.resolve(p.path) then
      if has_repo then out.workspace = 'default' end
      return out
    end
  end
end

--- Adds the folder at `path` to the projects, named after the folder. A name
--- already in use gets the parent folder prefixed, e.g. 'work-api'.
---@param path string
---@return string? name of the new or existing project
HueyProjects.add = function(path)
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ':p'))
  for _, p in ipairs(HueyProjects.list()) do
    if H.same_path(p.path, path) then
      H.notify(("'%s' is already a project"):format(p.name))
      return p.name
    end
  end

  local name = vim.fs.basename(path)
  if H.find(name) then name = vim.fs.basename(vim.fs.dirname(path)) .. '-' .. name end
  if H.find(name) then
    return H.notify(("name '%s' is taken: rename it in %s"):format(name, HueyProjects.config.store), 'ERROR')
  end

  local stored = vim.deepcopy(H.read_store())
  stored[#stored + 1] = { name = name, path = path }
  H.write_store(stored)
  H.notify(("added '%s'"):format(name))
  return name
end

--- Removes project `name`, stopping every server it has running first; once
--- it is gone they could no longer be found. Nothing on disk is touched. The
--- project this nvim is in stays.
---@param name string
---@return boolean? true when removed
HueyProjects.remove = function(name)
  local stored = H.read_store()
  local kept = vim.tbl_filter(function(p) return p.name ~= name end, stored)
  if #kept == #stored then return H.no_project(name) end
  local current = HueyProjects.current()
  if current and current.name == name then
    return H.notify(("can't remove %s: this nvim is in it. Connect to another project first"):format(name), 'ERROR')
  end
  for _, ws in ipairs(H.running_workspaces(name)) do
    H.stop_one(H.sock_for(name, ws))
  end
  H.write_store(kept)
  return true
end

--- How a workspace is shown and typed: the project name for its `default`
--- workspace, `<project>/<workspace>` otherwise.
---@param name string
---@param ws string?
---@return string
HueyProjects.label = function(name, ws)
  if not ws or ws == 'default' then return name end
  return name .. '/' .. ws
end

-- Servers --------------------------------------------------------------------

--- 'running' when the server of workspace `ws` of project `name` is up. With
--- no `ws`, when any of the project's servers is.
---@param name string
---@param ws string?
---@return 'running'|'stopped'
HueyProjects.status = function(name, ws)
  local up
  if ws then
    up = H.probe(H.sock_for(name, ws))
  else
    up = #H.running_workspaces(name) > 0
  end
  return up and 'running' or 'stopped'
end

--- Every running server, in project order and then workspace order.
---@return { project: string, workspace: string }[]
HueyProjects.servers = function()
  local out = {}
  for _, p in ipairs(HueyProjects.list()) do
    for _, ws in ipairs(H.running_workspaces(p.name)) do
      out[#out + 1] = { project = p.name, workspace = ws }
    end
  end
  return out
end

--- Address of the server of workspace `ws` (default `default`) of project
--- `name`, starting it when it isn't running. Nil when the project or
--- workspace is unknown or the server didn't come up.
---@param name string
---@param ws string?
---@return string?
HueyProjects.ensure = function(name, ws)
  ws = ws or 'default'
  local project = H.find(name)
  if not project then return H.no_project(name) end
  local addr = H.sock_for(name, ws)
  if H.probe(addr) then return addr end

  local path = project.path
  if ws ~= 'default' then
    local found = H.find_workspace(name, ws)
    if not found then return end
    path = found.path
  end
  if not H.spawn(addr, path) then return end
  return addr
end

--- Moves the UI to the server of workspace `ws` (default `default`) of
--- project `name`, starting it if needed.
---@param name string
---@param ws string?
---@param stop_current boolean? use `:connect!`, stopping the server left behind
HueyProjects.connect = function(name, ws, stop_current)
  local addr = HueyProjects.ensure(name, ws)
  if not addr then return end
  vim.cmd((stop_current and 'connect! ' or 'connect ') .. vim.fn.fnameescape(addr))
end

--- Stops the server of workspace `ws` of project `name`, or every server of
--- the project when `ws` is nil.
---@param name string
---@param ws string?
HueyProjects.stop = function(name, ws)
  local all = ws and { ws } or H.running_workspaces(name)
  local socks = vim.tbl_filter(H.probe, vim.tbl_map(function(w) return H.sock_for(name, w) end, all))
  if #socks == 0 then return H.notify(('%s is not running'):format(HueyProjects.label(name, ws)), 'WARN') end
  vim.iter(socks):each(H.stop_one)
end

--- Closes this server, moving the UI to the next running one (in
--- |HueyProjects.servers()| order, wrapping) when there is one: `:connect!`
--- stops the server it leaves. With no other server running there is
--- nowhere to go, so it just quits. An nvim that is no project server moves
--- to the first.
HueyProjects.quit = function()
  local all = HueyProjects.servers()
  local self_name, self_ws = H.self_server()
  local here = 0
  for i, s in ipairs(all) do
    if s.project == self_name and s.workspace == self_ws then here = i end
  end
  -- One step, whatever the count: this closes a server, so a stray count must
  -- not skip past others
  local to = here < #all and here + 1 or 1
  local target = to ~= here and all[to]
  if not target then return vim.cmd('qa') end
  HueyProjects.connect(target.project, target.workspace, true)
end

-- Workspaces -----------------------------------------------------------------

--- Version control system of project `name`: 'jj' when it is in a jj repo,
--- else 'git' when it is in a git repo, else nil. A colocated jj repo, which
--- is a git repo too, is 'jj'.
---@param name string
---@return 'jj'|'git'|nil
HueyProjects.vcs = function(name)
  local project = H.find(name)
  if not project then return end
  for _, kind in ipairs({ 'jj', 'git' }) do
    if H.vcs[kind].is_repo(project.path) then return kind end
  end
end

--- Workspaces of project `name`, the `default` one first: jj workspaces or
--- git worktrees. Nil when the project is unknown or in no repo.
---@param name string
---@return { name: string, path: string }[]?
HueyProjects.workspaces = function(name)
  local kind = HueyProjects.vcs(name)
  -- quietly nil for a plain folder
  if not kind then return end
  local list, err = H.vcs[kind].list(H.find(name).path)
  if not list then return H.notify(err, 'ERROR') end
  return list
end

--- Creates workspace `ws` for project `name` at
--- `<workspace_dir>/<name>/<ws>`. With jj, its working copy sits on the same
--- parent as the project's own. With git, it is a worktree on branch `ws`
--- (spaces become dashes), made from the project's HEAD unless it exists.
---@param name string
---@param ws string
---@return string? path of the new workspace
HueyProjects.add_workspace = function(name, ws)
  local project = H.find(name)
  if not project then return H.no_project(name) end
  -- the name is also a folder name, so it can't nest or hide
  if ws == '' or ws == 'default' or ws:find('[/\\]') or ws:find('^%.') then
    local why = "use a name with no '/' that doesn't start with '.' and isn't 'default'"
    return H.notify(("'%s' is not a valid workspace name: %s"):format(ws, why), 'ERROR')
  end
  local kind = HueyProjects.vcs(name)
  if not kind then
    local fix = ('run `jj git init` or `git init` in %s'):format(vim.fn.fnamemodify(project.path, ':~'))
    return H.notify(('%s is not in a jj or git repo, so it has no workspaces: %s'):format(name, fix), 'ERROR')
  end
  local path = vim.fs.joinpath(HueyProjects.config.workspace_dir, name, ws)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local ok, err = H.vcs[kind].add(project.path, ws, path)
  if not ok then return H.notify(err, 'ERROR') end
  return path
end

--- Deletes workspace `ws` of project `name`: stops its server, and the
--- agents in it, then forgets it and deletes its folder. With jj its commit
--- is kept; with git its branch is, and a worktree with uncommitted changes
--- is refused before anything stops. Refuses `default`, which is the
--- project's own folder, and the workspace this nvim is in.
---@param name string
---@param ws string
---@return boolean? true when removed
HueyProjects.remove_workspace = function(name, ws)
  local refuse = function(why)
    H.notify(("can't remove %s: %s"):format(HueyProjects.label(name, ws), why), 'ERROR')
  end
  if ws == 'default' then return refuse('it is the project folder') end
  local current = HueyProjects.current()
  if current and current.name == name and current.workspace == ws then
    return refuse('this nvim is in it. Connect to another workspace first')
  end
  local found = H.find_workspace(name, ws)
  if not found then return end
  -- never delete the project folder or a folder holding it
  local real = function(p) return vim.fs.normalize(vim.fn.resolve(p)) .. '/' end
  if vim.startswith(real(H.find(name).path), real(found.path)) then
    return refuse('its folder holds the project')
  end
  local kind = HueyProjects.vcs(name)
  if kind == 'git' and vim.uv.fs_stat(found.path) then
    local changes = H.git(found.path, { 'status', '--porcelain' })
    if changes == nil then return refuse('`git status` failed in it') end
    if changes ~= '' then return refuse('it has uncommitted changes. Commit or stash them first') end
  end

  local sock = H.sock_for(name, ws)
  if H.probe(sock) then H.stop_one(sock) end
  local ok, err = H.vcs[kind].remove(H.find(name).path, ws, found.path)
  if not ok then return H.notify(err, 'ERROR') end
  -- the folder may already be gone, which is fine
  local exists = vim.uv.fs_stat(found.path) ~= nil
  if exists and vim.fn.delete(found.path, 'rf') ~= 0 then
    local msg = 'forgot %s but failed to delete %s: delete it by hand'
    return H.notify(msg:format(HueyProjects.label(name, ws), found.path), 'ERROR')
  end
  return true
end

--- Switches the server of workspace `ws` (default `default`) of project
--- `name` to its first running `jjui` terminal (`lazygit` in a git repo),
--- starting one if there is none, then moves the UI there.
---@param name string
---@param ws string?
HueyProjects.open_vcs_ui = function(name, ws)
  ws = ws or 'default'
  local kind = HueyProjects.vcs(name)
  if not kind then
    return H.notify(('%s is not in a jj or git repo, so there is nothing for jjui or lazygit to show'):format(name), 'WARN')
  end
  local prog = H.vcs[kind].ui
  if vim.fn.executable(prog) == 0 then return H.notify(('`%s` is not installed'):format(prog), 'WARN') end
  if not HueyProjects.ensure(name, ws) then return end
  if not H.run_in(name, ws, H.code_show_ui, { prog }) then
    return H.notify(('failed to open %s in %s'):format(prog, HueyProjects.label(name, ws)), 'ERROR')
  end
  if not H.is_self(H.sock_for(name, ws)) then HueyProjects.connect(name, ws) end
end

-- Agents ---------------------------------------------------------------------

---@class huey.ProjectAgent
---@field project string
---@field workspace string
---@field bufnr integer terminal buffer in that workspace's server
---@field icon string
---@field text string what it says it is working on, else its prompt
---@field prompt string? what |HueyProjects.add_agent()| started it with
---@field app string? who reports its status, e.g. `claude-code`
---@field state string? idle | working | done | blocked | error; nil before
---   its first status or once it clears it
---@field kind string? permission | question | auth, when blocked
---@field progress integer? 0-100, when working
---@field msg string? why it is blocked
---@field started integer? epoch seconds of its first status
---@field changed integer? epoch seconds its state last changed

--- Agents in every running server of project `name`, or of every project
--- when `name` is nil, in |HueyProjects.servers()| order. Every server is
--- asked at once, and one that does not answer within 2 seconds is left out.
---
--- With `on_done`, returns at once and passes the agents to it later, for
--- polling in the background. Without, waits and returns them.
---@param name string?
---@param on_done fun(agents: huey.ProjectAgent[])?
---@return huey.ProjectAgent[]?
HueyProjects.agents = function(name, on_done)
  local servers = vim.tbl_filter(function(s) return not name or s.project == name end, HueyProjects.servers())
  local results, pending, out = {}, #servers, nil
  local finish = function()
    out = {}
    for i, s in ipairs(servers) do
      H.add_agent_rows(out, s.project, s.workspace, results[i] or {})
    end
    if on_done then on_done(out) end
  end

  if pending == 0 then
    if on_done then return vim.schedule(finish) end
    finish()
    return out
  end
  for i, s in ipairs(servers) do
    local got = function(res)
      results[i] = res
      pending = pending - 1
      if pending == 0 then finish() end
    end
    local sock = H.sock_for(s.project, s.workspace)
    if H.is_self(sock) then
      local ok, res = pcall(assert(loadstring(H.code_list_agents)))
      vim.schedule(function() got(ok and res or nil) end)
    else
      H.rpc_lua_async(sock, H.code_list_agents, {}, got)
    end
  end
  if on_done then return end
  vim.wait(H.rpc_timeout_ms + 500, function() return out ~= nil end, 10)
  return out or {}
end

--- Starts the agent (`agent_cmd` of |HueyProjects.config| with `prompt`) in
--- a terminal of the server of workspace `ws` of project `name`, starting
--- the server if needed. The server's windows stay as they are.
---@param name string
---@param ws string
---@param prompt string
---@return integer? bufnr of the terminal in that server
HueyProjects.add_agent = function(name, ws, prompt)
  local cmd, err = H.agent_cmd(prompt)
  if not cmd then return H.notify(err, 'ERROR') end
  if not HueyProjects.ensure(name, ws) then return end
  local buf = H.run_in(name, ws, H.code_start_agent, { cmd, prompt })
  if not buf then H.notify(('failed to start an agent in %s'):format(HueyProjects.label(name, ws)), 'ERROR') end
  return buf
end

--- Deletes terminal `bufnr` in the server of workspace `ws` of project `name`,
--- which stops the agent in it.
---@param name string
---@param ws string
---@param bufnr integer
---@return boolean? true when the terminal is gone
HueyProjects.remove_agent = function(name, ws, bufnr)
  local ok = H.run_in(name, ws, H.code_remove_agent, { bufnr })
  if not ok then H.notify(('failed to stop an agent in %s'):format(HueyProjects.label(name, ws)), 'ERROR') end
  return ok
end

--- Shows terminal `bufnr` in the server of workspace `ws` of project `name`,
--- then moves the UI there when it is another server.
---@param name string
---@param ws string
---@param bufnr integer
HueyProjects.open_agent = function(name, ws, bufnr)
  H.run_in(name, ws, 'vim.cmd.buffer(...)', { bufnr })
  if not H.is_self(H.sock_for(name, ws)) then HueyProjects.connect(name, ws) end
end

-- Pickers --------------------------------------------------------------------

--- Picks a workspace of any project and moves the UI to it.
HueyProjects.pick = function()
  local items = {}
  for _, p in ipairs(HueyProjects.list()) do
    for _, w in ipairs(HueyProjects.workspaces(p.name) or { { name = 'default', path = p.path } }) do
      local running = HueyProjects.status(p.name, w.name) == 'running'
      local text = ('%s  %-24s  %s'):format(
        running and '●' or '○',
        HueyProjects.label(p.name, w.name),
        vim.fn.fnamemodify(w.path, ':~')
      )
      items[#items + 1] = { project = p.name, workspace = w.name, text = text }
    end
  end
  local choose = function(item)
    if item then vim.schedule(function() HueyProjects.connect(item.project, item.workspace) end) end
  end
  if not H.has_pick() then return H.ui_select(items, 'Workspaces', choose) end
  MiniPick.start({ source = { name = 'Workspaces', items = items, choose = choose } })
end

--- Picks a folder under home and adds it as a project. Hidden folders,
--- Library and anything gitignored are left out.
HueyProjects.pick_add = function()
  local home = vim.uv.os_homedir()
  local choose = function(item)
    if item then vim.schedule(function() HueyProjects.add(item.path) end) end
  end

  if H.has_pick() then
    local source = { name = 'Add project', cwd = home, choose = choose }
    return MiniPick.builtin.cli(
      { command = H.fd_cmd, postprocess = H.fd_items, spawn_opts = { cwd = home } },
      { source = source }
    )
  end
  if vim.fn.executable('fd') == 0 then
    -- no folder list to pick from: ask for one
    local input = { prompt = 'Add project: ', completion = 'dir', default = home .. '/' }
    return vim.ui.input(input, function(dir)
      if dir and dir ~= '' then HueyProjects.add(dir) end
    end)
  end
  vim.system(H.fd_cmd, { cwd = home, text = true }, function(out)
    local items = H.fd_items(vim.split(out.stdout or '', '\n'))
    vim.schedule(function() H.ui_select(items, 'Add project', choose) end)
  end)
end

--- Items for 'mini.starter', one per project in the `Projects` section,
--- moving the UI to its `default` workspace.
---@return table[]
HueyProjects.starter_items = function()
  return vim.tbl_map(
    function(p)
      return {
        name = p.name,
        action = function() HueyProjects.connect(p.name) end,
        section = 'Projects',
      }
    end,
    HueyProjects.list()
  )
end

-- Helper data ================================================================

H.default_config = vim.deepcopy(HueyProjects.config)

-- How long a call into another server may take before it is given up on
H.rpc_timeout_ms = 2000

-- The store as last read, keyed by its mtime and size
H.store_cache = {}

-- Folders under home that could be projects, as |HueyProjects.pick_add()|
-- lists them
H.fd_cmd = { 'fd', '--type=directory', '--max-depth=4', '--exclude=Library', '--exclude=node_modules' }

-- Lua run inside a server. Each gets its arguments as `...`.

-- Terminals with a status icon (see |huey.term|), plus running ones that
-- reported a status before but have none now, and running ones
-- `HueyProjects.add_agent()` started that have not reported yet. Runs of the
-- nvim-run skill report a status too, but they are no agents.
H.code_list_agents = [[
  local term = rawget(_G, 'HueyTerm')
  local out = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buftype == 'terminal' and not vim.b[b].nvim_run then
      local prompt = vim.b[b].huey_prompt
      local running = vim.fn.jobwait({ vim.bo[b].channel }, 0)[1] == -1
      local icon = term and (term.get_icon(b) or (term.is_agent(b) and '·'))
        or (prompt and running and '·')
      if icon then
        out[#out + 1] = {
          bufnr = b,
          name = vim.api.nvim_buf_get_name(b),
          icon = icon,
          title = vim.b[b].term_title,
          prompt = prompt,
          program = vim.b[b].huey_program,
          status = term and term.get_status(b),
        }
      end
    end
  end
  return out
]]

-- Starts `cmd` in a new terminal buffer without showing it. The prompt is kept
-- so the agent can be listed before it reports a status.
H.code_start_agent = [[
  local cmd, prompt = ...
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_call(buf, function() vim.fn.jobstart(cmd, { term = true }) end)
  vim.b[buf].huey_prompt = prompt
  -- a terminal title that is only this says nothing
  vim.b[buf].huey_program = vim.fs.basename(cmd[1])
  return buf
]]

-- Neovim quietly keeps a buffer that is in the last regular window while a
-- float is focused, as when the explorer is open, so every window moves off it
-- first.
H.code_remove_agent = [[
  local buf = ...
  if not vim.api.nvim_buf_is_valid(buf) then return true end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local alt = vim.api.nvim_win_call(win, function() return vim.fn.bufnr('#') end)
    if alt <= 0 or alt == buf or vim.fn.buflisted(alt) == 0 then alt = vim.api.nvim_create_buf(true, false) end
    vim.api.nvim_win_set_buf(win, alt)
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  return not vim.api.nvim_buf_is_valid(buf)
]]

-- Shows the first running terminal of program `prog`. Failing that, one a
-- session restored but nobody has entered yet: such a buffer keeps its
-- `term://` name but is no terminal until shown, and showing it starts the
-- program. Starts a new one when there is neither. Matches names ending in
-- `:<prog>`, as `:term <prog>` makes, or `/<prog>`, as a full path makes.
H.code_show_ui = [[
  local prog = ...
  local function is_ui(b)
    return vim.api.nvim_buf_get_name(b):match('^term://.*[:/]' .. vim.pesc(prog) .. '$')
  end
  local bufs = vim.api.nvim_list_bufs()
  for _, b in ipairs(bufs) do
    if vim.bo[b].buftype == 'terminal' and is_ui(b) and vim.fn.jobwait({ vim.bo[b].channel }, 0)[1] == -1 then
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

-- Helper functionality =======================================================

-- Settings -------------------------------------------------------------------
H.create_commands = function()
  local command = function(name, rhs, opts) vim.api.nvim_create_user_command(name, rhs, opts) end

  command('HueyProjectAdd', function(o)
    if o.args == '' then return HueyProjects.pick_add() end
    HueyProjects.add(o.args)
  end, { nargs = '?', complete = 'dir', desc = 'Add a folder as a project; picks one under home when none is given' })

  command('HueyProjectConnect', function(o) HueyProjects.connect(H.parse_label(o.args)) end, {
    nargs = 1,
    complete = function()
      local out = {}
      for _, p in ipairs(HueyProjects.list()) do
        for _, w in ipairs(HueyProjects.workspaces(p.name) or { { name = 'default' } }) do
          out[#out + 1] = HueyProjects.label(p.name, w.name)
        end
      end
      return out
    end,
    desc = 'Move the UI to a workspace, starting its server if needed',
  })

  command('HueyProjectStop', function(o)
    -- a bare project name stops all of its servers
    local name, ws = H.parse_label(o.args)
    HueyProjects.stop(name, o.args:find('/') and ws or nil)
  end, {
    nargs = 1,
    complete = function()
      local out = vim.tbl_map(function(p) return p.name end, HueyProjects.list())
      for _, s in ipairs(HueyProjects.servers()) do
        if s.workspace ~= 'default' then out[#out + 1] = HueyProjects.label(s.project, s.workspace) end
      end
      return out
    end,
    desc = "Stop a project's servers, or one workspace's",
  })

  command('HueyProjectQuit', function() HueyProjects.quit() end, {
    desc = 'Stop this server, moving the UI to the next running one',
  })
end

-- Projects -------------------------------------------------------------------
H.find = function(name)
  return vim.iter(HueyProjects.list()):find(function(p) return p.name == name end)
end

H.no_project = function(name)
  H.notify(("no project named '%s'. Add it with :HueyProjectAdd"):format(name), 'ERROR')
end

H.same_path = function(a, b) return vim.fn.resolve(a) == vim.fn.resolve(b) end

-- The store is re-read only when the file changes
H.read_store = function()
  local store = HueyProjects.config.store
  local stat = vim.uv.fs_stat(store)
  if not stat then return {} end
  local key = ('%d:%d:%d'):format(stat.mtime.sec, stat.mtime.nsec, stat.size)
  if H.store_cache.key == key then return H.store_cache.list end
  local ok, decoded = pcall(vim.json.decode, table.concat(vim.fn.readfile(store), '\n'))
  if not ok or type(decoded) ~= 'table' then
    H.notify(('%s is not a JSON list of projects: fix or delete it'):format(store), 'WARN')
    decoded = {}
  end
  H.store_cache = { key = key, list = decoded }
  return decoded
end

H.write_store = function(list)
  local store = HueyProjects.config.store
  vim.fn.mkdir(vim.fs.dirname(store), 'p')
  vim.fn.writefile(vim.split(vim.json.encode(list, { indent = '  ' }), '\n'), store)
  H.store_cache = {}
end

-- Splits a label into project and workspace
H.parse_label = function(label)
  local name, ws = label:match('^([^/]+)/(.+)$')
  if name then return name, ws end
  return label, 'default'
end

-- Servers --------------------------------------------------------------------
H.sock_for = function(name, ws)
  return HueyProjects.config.server_dir .. '/' .. name .. '/' .. (ws or 'default') .. '.sock'
end

H.probe = function(sock)
  if not vim.uv.fs_stat(sock) then return false end
  local ok, chan = pcall(vim.fn.sockconnect, 'pipe', sock, { rpc = true })
  if not ok or chan == 0 then return false end
  pcall(vim.fn.chanclose, chan)
  return true
end

-- True when `sock` is one of this process's own listen addresses
H.is_self = function(sock) return vim.tbl_contains(vim.fn.serverlist(), sock) end

-- Project and workspace this process serves, or nil when it is no project
-- server (the nvim you started yourself)
H.self_server = function()
  local prefix = HueyProjects.config.server_dir .. '/'
  for _, addr in ipairs(vim.fn.serverlist()) do
    if vim.startswith(addr, prefix) then
      local name, ws = addr:sub(#prefix + 1):match('^([^/]+)/([^/]+)%.sock$')
      if name and H.find(name) then return name, ws end
    end
  end
end

-- Workspaces of project `name` whose server is running, `default` first
H.running_workspaces = function(name)
  local dir = HueyProjects.config.server_dir .. '/' .. name
  local out = {}
  for _, f in ipairs(vim.fn.isdirectory(dir) == 1 and vim.fn.readdir(dir) or {}) do
    local ws = f:match('^(.+)%.sock$')
    if ws and H.probe(H.sock_for(name, ws)) then out[#out + 1] = ws end
  end
  table.sort(out, function(a, b)
    if a == 'default' or b == 'default' then return a == 'default' and b ~= a end
    return a < b
  end)
  return out
end

H.spawn = function(sock, path)
  -- macOS caps a socket path at 104 bytes; nvim would fail to listen
  if #sock > 103 then
    local fix = 'use a shorter project or workspace name, or a shorter `server_dir`'
    H.notify(('socket path is too long (%d bytes): %s'):format(#sock, fix), 'ERROR')
    return false
  end
  vim.fn.mkdir(vim.fs.dirname(sock), 'p')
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
  if not vim.wait(2000, function() return H.probe(sock) end, 50) then
    local fix = ('run `nvim --headless --listen %s` in %s to see why'):format(sock, path)
    H.notify(('the server did not start in 2 seconds: %s'):format(fix), 'ERROR')
    return false
  end
  return true
end

H.stop_one = function(sock)
  local ok, chan = pcall(vim.fn.sockconnect, 'pipe', sock, { rpc = true })
  if not ok or chan == 0 then return end
  pcall(vim.rpcnotify, chan, 'nvim_command', 'qa!')
  pcall(vim.fn.chanclose, chan)
  vim.wait(1000, function() return not H.probe(sock) end, 50)
  pcall(os.remove, sock)
end

-- Runs a Lua chunk in the server at `sock` without blocking, and calls
-- `on_done(result)` once, on the main loop. The result is nil when the server
-- is unreachable, too slow, or the chunk errors.
--
-- Not `vim.rpcrequest`: it has no timeout and handles nothing else while it
-- waits. Two servers that call each other at the same moment then wait on
-- each other forever, and every nvim that polls either one freezes too. This
-- sends the msgpack-rpc request over a plain pipe and gives up after
-- `H.rpc_timeout_ms`.
H.rpc_lua_async = function(sock, code, args, on_done)
  local pipe = vim.uv.fs_stat(sock) and vim.uv.new_pipe(false)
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

  timer:start(H.rpc_timeout_ms, 0, function() finish(nil) end)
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

-- Runs a Lua chunk in the server of workspace `ws` of project `name`, in
-- process when that is this one, and returns its result. Nil when the server
-- is unreachable or the chunk errors. The wait keeps the event loop running,
-- so requests from other servers are still answered meanwhile.
H.run_in = function(name, ws, code, args)
  args = args or {}
  local sock = H.sock_for(name, ws)
  if H.is_self(sock) then
    local ok, res = pcall(assert(loadstring(code)), unpack(args))
    return ok and res or nil
  end
  local done, res = false, nil
  H.rpc_lua_async(sock, code, args, function(r) done, res = true, r end)
  vim.wait(H.rpc_timeout_ms + 500, function() return done end, 10)
  return res
end

-- Workspaces -----------------------------------------------------------------

-- Runs `cmd` in `cwd`. Returns stdout, or nil and the error when it fails or
-- its program is not installed.
H.exec = function(cwd, cmd)
  local ok, out = pcall(function() return vim.system(cmd, { cwd = cwd, text = true }):wait() end)
  if not ok then return nil, out end
  if out.code ~= 0 then return nil, vim.trim(out.stderr) end
  return out.stdout
end

H.jj = function(root, args) return H.exec(root, vim.list_extend({ 'jj', '--no-pager' }, args)) end

H.git = function(root, args) return H.exec(root, vim.list_extend({ 'git' }, args)) end

-- Runs `prog args` in `root`; on failure returns nil and a message naming the
-- command, e.g. 'jj workspace add: ...'
H.run_vcs = function(prog, root, args)
  local out, err = H[prog](root, args)
  if out then return out end
  return nil, ('%s %s %s: %s'):format(prog, args[1], args[2] or '', err)
end

-- What each version control system does for workspaces. Every function runs
-- in the project's folder `root`; on failure it returns nil and why.
H.vcs = {}

H.vcs.jj = {
  ui = 'jjui',

  is_repo = function(root) return H.jj(root, { 'root' }) ~= nil end,

  list = function(root)
    -- --ignore-working-copy: listing should not snapshot the working copy.
    -- stringify: a bare name is quoted when it holds spaces or symbols.
    local template = [[stringify(name) ++ "\t" ++ self.root() ++ "\n"]]
    local out, err = H.run_vcs('jj', root, { 'workspace', 'list', '--ignore-working-copy', '-T', template })
    if not out then return nil, err end
    local list = {}
    for line in vim.gsplit(out, '\n', { trimempty = true }) do
      local ws, path = line:match('^(.-)\t(.*)$')
      if ws then table.insert(list, ws == 'default' and 1 or #list + 1, { name = ws, path = vim.fs.normalize(path) }) end
    end
    return list
  end,

  add = function(root, ws, path) return H.run_vcs('jj', root, { 'workspace', 'add', '--name', ws, path }) end,

  -- jj keeps the working copy's commit, so nothing is lost
  remove = function(root, ws) return H.run_vcs('jj', root, { 'workspace', 'forget', ws }) end,
}

-- A git worktree's name is its folder's name: worktrees made here live at
-- `<workspace_dir>/<project>/<name>`. The main worktree is `default`.
H.vcs.git = {
  ui = 'lazygit',

  is_repo = function(root) return H.git(root, { 'rev-parse', '--show-toplevel' }) ~= nil end,

  list = function(root)
    local out, err = H.run_vcs('git', root, { 'worktree', 'list', '--porcelain' })
    if not out then return nil, err end
    local list = {}
    -- one block per worktree, separated by blank lines
    for block in vim.gsplit(out, '\n\n', { plain = true, trimempty = true }) do
      local path = block:match('^worktree (.-)\n') or block:match('^worktree (.*)$')
      if path and not block:find('\nbare') then
        path = vim.fs.normalize(path)
        list[#list + 1] = { name = #list == 0 and 'default' or vim.fs.basename(path), path = path }
      end
    end
    return list
  end,

  -- Checks out branch `ws`, made from the project's HEAD when it does not exist
  -- yet. Branch names can't hold spaces, so those become dashes.
  add = function(root, ws, path)
    local branch = ws:gsub('%s+', '-')
    local exists = H.git(root, { 'show-ref', '--verify', '--quiet', 'refs/heads/' .. branch }) ~= nil
    local args = exists and { 'worktree', 'add', path, branch } or { 'worktree', 'add', '-b', branch, path }
    return H.run_vcs('git', root, args)
  end,

  -- Keeps the branch. A worktree whose folder is gone is only pruned.
  remove = function(root, _, path)
    if not vim.uv.fs_stat(path) then return H.run_vcs('git', root, { 'worktree', 'prune' }) end
    return H.run_vcs('git', root, { 'worktree', 'remove', path })
  end,
}

-- Workspace `ws` of project `name`, or nil after saying it has none
H.find_workspace = function(name, ws)
  local found = vim.iter(HueyProjects.workspaces(name) or {}):find(function(w) return w.name == ws end)
  if not found then H.notify(("%s has no workspace '%s'"):format(name, ws), 'ERROR') end
  return found
end

-- Agents ---------------------------------------------------------------------

-- The command that starts the agent with `prompt`, or nil and why not
H.agent_cmd = function(prompt)
  local spec = HueyProjects.config.agent_cmd
  if type(spec) == 'function' then
    local ok, cmd = pcall(spec, prompt)
    if not ok then return nil, 'agent_cmd failed: ' .. cmd end
    if type(cmd) ~= 'table' or #cmd == 0 then return nil, 'agent_cmd returned no command' end
    return cmd
  end
  if type(spec) ~= 'table' or #spec == 0 then
    return nil, "agent_cmd is not set: set it in require('huey.projects').setup()"
  end
  return vim.list_extend(vim.deepcopy(spec), { prompt })
end

-- What an agent says it is working on, or nil when it says nothing useful:
-- the `title` of its status, else its terminal title. A title that leads with
-- a state glyph, as Claude Code's do, has the glyph dropped, since it repeats
-- the status icon. A title that is only the program's name says nothing.
H.summary = function(b)
  local status = b.status or {}
  if status.title and vim.trim(status.title) ~= '' then return vim.trim(status.title) end
  local title = b.title
  if not title or title:match('^term://') then return nil end
  title = vim.trim((title:gsub('^[\128-\255]+%s+', '')))
  for _, n in pairs({ '', 'Claude Code', b.program, status.app }) do
    if title:lower() == n:lower() then return nil end
  end
  return title
end

-- Appends the agents `H.code_list_agents` found in a server to `out`
H.add_agent_rows = function(out, name, ws, agents)
  for _, b in ipairs(agents) do
    local status = b.status or {}
    out[#out + 1] = {
      project = name,
      workspace = ws,
      bufnr = b.bufnr,
      icon = b.icon,
      text = H.summary(b) or b.prompt or vim.fn.fnamemodify(b.name, ':~'),
      prompt = b.prompt,
      app = status.app,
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

-- Pickers --------------------------------------------------------------------

-- 'mini.pick' when it is set up, else `vim.ui.select()`
H.has_pick = function() return rawget(_G, 'MiniPick') ~= nil end

-- Asks for one of `items` (each with a `text`) with `vim.ui.select()`, and
-- passes it to `choose`, unless nothing was picked
H.ui_select = function(items, prompt, choose)
  if #items == 0 then return H.notify(('nothing to pick for %s'):format(prompt)) end
  local opts = { prompt = prompt, format_item = function(item) return item.text end }
  vim.ui.select(items, opts, function(item)
    if item then choose(item) end
  end)
end

H.fd_items = function(lines)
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

-- Utilities ------------------------------------------------------------------
H.notify = function(msg, level) vim.notify('projects: ' .. msg, vim.log.levels[level or 'INFO']) end

--- @private exported for 'tests/test_projects.lua'
HueyProjects.H = H

return HueyProjects
