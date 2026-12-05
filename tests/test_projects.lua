local helpers = dofile('tests/helpers.lua')

local child = helpers.new_child_neovim()
local eq = helpers.expect.equality
local new_set = MiniTest.new_set

local project_names = { 'alpha', 'beta', 'gamma', 'delta' }

local temp_roots = {}
--- Real directories, so `M.current()` can resolve a cwd against them,
--- listed in a store file at `<root>/projects.json`.
local new_projects = function()
  local root = vim.fn.tempname()
  local spec = {}
  for _, name in ipairs(project_names) do
    local path = root .. '/' .. name
    vim.fn.mkdir(path, 'p')
    spec[#spec + 1] = { name = name, path = path }
  end
  vim.fn.mkdir(root .. '/elsewhere', 'p')
  vim.fn.writefile({ vim.json.encode(spec) }, root .. '/projects.json')
  table.insert(temp_roots, root)
  return root
end

--- Options for `setup()` that read the store of `new_projects()`.
local setup_opts = function(root)
  return {
    store = root .. '/projects.json',
    server_dir = root .. '/servers',
    -- an agent that prints its prompt and stays running
    agent_cmd = { 'sh', '-c', 'echo "$0"; sleep 30' },
  }
end

local cleanup_temp_roots = function()
  for _, root in ipairs(temp_roots) do
    vim.fn.delete(root, 'rf')
  end
  temp_roots = {}
end

--- Loads the module in the child with a synthetic project list, stubbing
--- `status` and `servers` (so no sockets are probed) and `connect` (so no
--- `:connect` runs). `_G.connected` records each target as a label.
--- @param running string[] labels of the running servers, in `servers()` order
--- @param cwd string? directory to chdir into first
local setup_ws = function(running, cwd)
  local root = new_projects()
  child.lua(
    [[
    local o, running = ...
    _G.projects = require('huey.projects')
    _G.projects.setup(o)
    _G.projects.status = function(name, ws)
      local label = _G.projects.label(name, ws)
      for _, r in ipairs(running) do
        if r == label or (not ws and vim.startswith(r, name .. '/')) then
          return 'running'
        end
      end
      return 'stopped'
    end
    _G.projects.servers = function()
      return vim.tbl_map(function(r)
        local name, ws = r:match('^([^/]+)/(.+)$')
        return { project = name or r, workspace = ws or 'default' }
      end, running)
    end
    _G.connected, _G.stop_current = {}, {}
    _G.projects.connect = function(name, ws, stop)
      table.insert(_G.connected, _G.projects.label(name, ws))
      -- `or false`: a nil hole would truncate the list on the way out
      table.insert(_G.stop_current, stop or false)
    end
  ]],
    { setup_opts(root), running }
  )
  if cwd ~= nil then child.fn.chdir(root .. '/' .. cwd) end
  return root
end

local connected = function() return child.lua_get('_G.connected') end
local stop_current = function() return child.lua_get('_G.stop_current') end

--- `M.quit()` falls back to `:qa`, which would take the child down with it.
--- Record commands instead; only module code runs `vim.cmd` during a test.
local stub_cmd = function()
  child.lua('_G.cmds = {}; vim.cmd = function(c) table.insert(_G.cmds, c) end')
end
local cmds = function() return child.lua_get('_G.cmds') end

local servers = {}

--- Socket of the server labelled `label`, e.g. 'beta' or 'beta/feature',
--- with its folder created.
local sock_of = function(root, label)
  local name, ws = label:match('^([^/]+)/(.+)$')
  name, ws = name or label, ws or 'default'
  vim.fn.mkdir(root .. '/servers/' .. name, 'p')
  return root .. '/servers/' .. name .. '/' .. ws .. '.sock'
end

--- Starts a real headless nvim as the server labelled `name` (a project, or
--- `<project>/<workspace>`), with `vim.g.tag` set to `name` and each of `bufs`
--- added (listed unless `listed = false`).
--- @param root string from `setup_live()`
--- @param bufs { name: string, listed: boolean? }[]?
--- @return integer chan RPC channel to the server
local start_server = function(root, name, bufs)
  local sock = sock_of(root, name)
  local job = vim.fn.jobstart({ 'nvim', '--clean', '--headless', '--listen', sock })
  local chan
  local up = vim.wait(5000, function()
    local ok, c = pcall(vim.fn.sockconnect, 'pipe', sock, { rpc = true })
    if ok and c ~= 0 then chan = c end
    return chan ~= nil
  end, 20)
  assert(up, 'server did not start: ' .. sock)
  table.insert(servers, { job = job, chan = chan })
  vim.rpcrequest(
    chan,
    'nvim_exec_lua',
    [[
      local name, bufs = ...
      vim.g.tag = name
      for _, b in ipairs(bufs) do
        vim.bo[vim.fn.bufadd(b.name)].buflisted = b.listed ~= false
      end
    ]],
    { name, bufs or {} }
  )
  return chan
end

local stop_servers = function()
  for _, s in ipairs(servers) do
    pcall(vim.rpcnotify, s.chan, 'nvim_command', 'qa!')
    pcall(vim.fn.chanclose, s.chan)
    pcall(vim.fn.jobstop, s.job)
  end
  servers = {}
end

--- Like `setup_ws()`, but `status` is real so live servers are probed. Only
--- `connect` is stubbed, and `MiniPick.start` records its source in `_G.source`.
--- @return string root
local setup_live = function()
  local root = new_projects()
  child.lua(
    [[
    _G.projects = require('huey.projects')
    _G.projects.setup(...)
    _G.connected = {}
    _G.projects.connect = function(name, ws)
      table.insert(_G.connected, _G.projects.label(name, ws))
    end
    _G.MiniPick = {
      start = function(o) _G.source = o.source end,
    }
  ]],
    { setup_opts(root) }
  )
  return root
end

--- Makes the child itself answer as the server labelled `label`, the way a
--- project server sees its own socket.
local child_listen_as = function(root, label)
  child.fn.serverstart(sock_of(root, label))
end

local T = new_set({
  hooks = {
    pre_case = child.setup,
    post_case = function()
      stop_servers()
      cleanup_temp_roots()
    end,
    post_once = child.stop,
  },
})

--- Names of `M.list()`, in order.
local names = function() return child.lua_get('vim.tbl_map(function(p) return p.name end, _G.projects.list())') end

T['M.list()'] = new_set()

T['M.list()']['returns the stored order'] = function()
  setup_ws({})
  eq(names(), project_names)
end

T['M.list()']['skips a path listed twice'] = function()
  local root = setup_ws({})
  local store = root .. '/projects.json'
  local spec = vim.json.decode(vim.fn.readfile(store)[1])
  spec[#spec + 1] = { name = 'beta-again', path = root .. '/beta/' }
  vim.fn.writefile({ vim.json.encode(spec) }, store)
  eq(names(), project_names)
end

T['M.list()']['is empty without a store file'] = function()
  child.lua('require("huey.projects").setup(...)', { { store = vim.fn.tempname() } })
  eq(child.lua_get('require("huey.projects").list()'), {})
end

T['M.add()'] = new_set()

--- Stored projects as written to disk.
local stored = function(root)
  return vim.json.decode(
    table.concat(vim.fn.readfile(root .. '/projects.json'), '\n')
  )
end

T['M.add()']['appends the folder to the store'] = function()
  local root = setup_ws({})
  vim.fn.mkdir(root .. '/new', 'p')
  eq(child.lua_get('_G.projects.add(...)', { root .. '/new' }), 'new')
  eq(
    names(),
    { 'alpha', 'beta', 'gamma', 'delta', 'new' }
  )
  eq(stored(root)[5], { name = 'new', path = root .. '/new' })
end

T['M.add()']['prefixes the parent folder when the name is taken'] = function()
  local root = setup_ws({})
  vim.fn.mkdir(root .. '/other/alpha', 'p')
  eq(
    child.lua_get('_G.projects.add(...)', { root .. '/other/alpha' }),
    'other-alpha'
  )
end

T['M.add()']['does not add a path twice'] = function()
  local root = setup_ws({})
  -- trailing slash, as a picker or `:HueyProjectAdd` might give it
  eq(child.lua_get('_G.projects.add(...)', { root .. '/beta/' }), 'beta')
  eq(#stored(root), 4)
end

T['M.add()']['sees projects another server added'] = function()
  local root = setup_ws({})
  -- what a second server's `add()` leaves on disk
  local list = stored(root)
  list[#list + 1] = { name = 'elsewhere', path = root .. '/elsewhere' }
  vim.fn.writefile({ vim.json.encode(list) }, root .. '/projects.json')
  eq(names()[5], 'elsewhere')
end

T['M.remove()'] = new_set()

T['M.remove()']['drops the project from the store, not from disk'] = function()
  local root = setup_ws({})
  eq(child.lua_get([[_G.projects.remove('beta')]]), true)
  eq(names(), { 'alpha', 'gamma', 'delta' })
  eq(#stored(root), 3)
  eq(vim.fn.isdirectory(root .. '/beta'), 1)
end

T['M.remove()']['stops every server of the project'] = function()
  local root = setup_live()
  start_server(root, 'beta')
  start_server(root, 'beta/feature')
  start_server(root, 'delta')
  eq(child.lua_get([[_G.projects.remove('beta')]]), true)
  eq(vim.fn.filereadable(sock_of(root, 'beta')), 0)
  eq(vim.fn.filereadable(sock_of(root, 'beta/feature')), 0)
  eq(child.lua_get('_G.projects.servers()'), { { project = 'delta', workspace = 'default' } })
end

T['M.remove()']['refuses the project this nvim is in'] = function()
  local root = setup_ws({}, 'beta')
  child.lua('_G.notes = {}; vim.notify = function(msg) table.insert(_G.notes, msg) end')
  eq(child.lua_get([[_G.projects.remove('beta')]]), vim.NIL)
  eq(#stored(root), 4)
  eq(child.lua_get('_G.notes'), { "projects: can't remove beta: this nvim is in it. Connect to another project first" })
end

T['M.current()'] = new_set()

--- A field of `M.current()`, or vim.NIL outside a project.
local current = function(field)
  return child.lua_get(('(_G.projects.current() or {}).%s'):format(field))
end

T['M.current()']['resolves cwd to its project'] = function()
  local root = setup_ws({}, 'gamma')
  eq(child.lua_get('_G.projects.current()'), { index = 3, name = 'gamma', path = root .. '/gamma' })
end

T['M.current()']['is nil outside any project'] = function()
  setup_ws({}, 'elsewhere')
  eq(child.lua_get('_G.projects.current()'), vim.NIL)
end

T['M.quit()'] = new_set()

--- Like `setup_ws()`, with the child listening as server `here` when given.
local setup_quit = function(running, here)
  local root = setup_ws(running, 'alpha')
  if here then child_listen_as(root, here) end
end

T['M.quit()']['connects to the next running, stopping the current'] = function()
  setup_quit({ 'alpha', 'gamma' }, 'alpha')
  child.lua('_G.projects.quit()')
  eq(connected(), { 'gamma' })
  eq(stop_current(), { true })
end

T['M.quit()']['wraps to the first running'] = function()
  setup_quit({ 'alpha', 'delta' }, 'delta')
  child.lua('_G.projects.quit()')
  eq(connected(), { 'alpha' })
  eq(stop_current(), { true })
end

T['M.quit()']['moves through workspaces of the same project'] = function()
  setup_quit({ 'alpha', 'alpha/one', 'beta' }, 'alpha')
  child.lua('_G.projects.quit()')
  eq(connected(), { 'alpha/one' })
end

T['M.quit()']['moves on from a workspace server'] = function()
  setup_quit({ 'alpha', 'alpha/one', 'beta' }, 'alpha/one')
  child.lua('_G.projects.quit()')
  eq(connected(), { 'beta' })
end

T['M.quit()']['ignores a count'] = function()
  setup_quit({ 'alpha', 'beta', 'gamma', 'delta' }, 'alpha')
  -- `<Space>` rather than `<Leader>`: 'scripts/minimal_init.lua' sets no mapleader
  child.lua([[vim.keymap.set('n', '<Space>wq', '<Cmd>lua _G.projects.quit()<CR>')]])
  child.type_keys('3 wq')
  eq(connected(), { 'beta' })
end

T['M.quit()']['quits when it is the only running one'] = function()
  setup_quit({ 'beta' }, 'beta')
  stub_cmd()
  child.lua('_G.projects.quit()')
  eq(cmds(), { 'qa' })
  eq(connected(), {})
end

T['M.quit()']['quits when none are running'] = function()
  setup_quit({})
  stub_cmd()
  child.lua('_G.projects.quit()')
  eq(cmds(), { 'qa' })
  eq(connected(), {})
end

T['M.quit()']['lands on the first running from an nvim that is no server'] = function()
  setup_quit({ 'gamma', 'delta' })
  child.lua('_G.projects.quit()')
  eq(connected(), { 'gamma' })
  eq(stop_current(), { true })
end

T['M.current()']['is its own project in any cwd'] = function()
  local root = setup_live()
  child_listen_as(root, 'beta')
  child.fn.chdir(root .. '/elsewhere')
  eq(current('index'), 2)
  eq(current('name'), 'beta')
end

T['M.current()']['resolves a cwd in a workspace of the project'] = function()
  local root = new_projects()
  local o = setup_opts(root)
  o.workspace_dir = root .. '/workspaces'
  vim.fn.mkdir(o.workspace_dir .. '/gamma/feature', 'p')
  child.lua('_G.projects = require("huey.projects"); _G.projects.setup(...)', { o })
  child.fn.chdir(o.workspace_dir .. '/gamma/feature')
  eq(current('index'), 3)
  eq(current('workspace'), 'feature')
end

--- Like `setup_ws()`, with `alpha` at a jj repo that has workspaces `one` and
--- `two` under the workspace dir. Notifications go to `_G.notes`.
--- @return string root, string repo
local setup_jj = function()
  helpers.skip_if_no_jj()
  local root = setup_ws({})
  local repo = helpers.new_jj_repo({ ['a.txt'] = { 'a' } })
  table.insert(temp_roots, repo)
  local o = setup_opts(root)
  o.workspace_dir = root .. '/workspaces'
  local spec = vim.json.decode(vim.fn.readfile(o.store)[1])
  spec[1].path = repo
  vim.fn.writefile({ vim.json.encode(spec) }, o.store)
  for _, ws in ipairs({ 'one', 'two' }) do
    vim.fn.mkdir(o.workspace_dir .. '/alpha', 'p')
    helpers.jj(
      repo,
      'workspace',
      'add',
      '--name',
      ws,
      o.workspace_dir .. '/alpha/' .. ws
    )
  end
  child.lua(
    [[
    _G.projects.setup(...)
    _G.notes = {}
    vim.notify = function(msg) table.insert(_G.notes, msg) end
  ]],
    { o }
  )
  return root, repo
end

--- Like `setup_jj()`, with `alpha` at a git repo that has worktrees `one`
--- and `two` under the workspace dir.
--- @return string root, string repo
local setup_git = function()
  helpers.skip_if_no_git()
  local root = setup_ws({})
  local repo = helpers.new_git_repo({ ['a.txt'] = { 'a' } })
  table.insert(temp_roots, repo)
  local o = setup_opts(root)
  o.workspace_dir = root .. '/workspaces'
  local spec = vim.json.decode(vim.fn.readfile(o.store)[1])
  spec[1].path = repo
  vim.fn.writefile({ vim.json.encode(spec) }, o.store)
  vim.fn.mkdir(o.workspace_dir .. '/alpha', 'p')
  for _, ws in ipairs({ 'one', 'two' }) do
    helpers.git(repo, 'worktree', 'add', '--quiet', '-b', ws, o.workspace_dir .. '/alpha/' .. ws)
  end
  child.lua(
    [[
    _G.projects.setup(...)
    _G.notes = {}
    vim.notify = function(msg) table.insert(_G.notes, msg) end
  ]],
    { o }
  )
  return root, repo
end

T['M.current()']['workspace'] = new_set()

T['M.current()']['workspace']['is default in the project folder'] = function()
  local _, repo = setup_jj()
  child.fn.chdir(repo)
  eq(current('workspace'), 'default')
end

T['M.current()']['workspace']['names the workspace cwd is in'] = function()
  local root = setup_jj()
  child.fn.chdir(root .. '/workspaces/alpha/two')
  eq(current('workspace'), 'two')
end

T['M.current()']['workspace']['is the one this server serves, whatever cwd'] = function()
  local root, repo = setup_jj()
  child_listen_as(root, 'alpha/two')
  child.fn.chdir(repo)
  eq(current('workspace'), 'two')
end

T['M.current()']['workspace']['is nil for the server of a project in no repo'] = function()
  local root = setup_jj()
  child_listen_as(root, 'beta')
  eq(current('workspace'), vim.NIL)
end

T['M.current()']['workspace']['is nil in a project in no repo'] = function()
  local root = setup_jj()
  child.fn.chdir(root .. '/beta')
  eq(current('workspace'), vim.NIL)
end

T['M.current()']['workspace']['is nil outside any project'] = function()
  local root = setup_jj()
  child.fn.chdir(root .. '/elsewhere')
  eq(current('workspace'), vim.NIL)
end

T['M.ensure()'] = new_set()

T['M.ensure()']['returns the socket of a running workspace server'] = function()
  local root = setup_live()
  start_server(root, 'beta/feature')
  eq(
    child.lua_get('_G.projects.ensure(...)', { 'beta', 'feature' }),
    root .. '/servers/beta/feature.sock'
  )
end

T['M.ensure()']['refuses a workspace the project does not have'] = function()
  setup_jj()
  eq(child.lua_get('_G.projects.ensure(...)', { 'alpha', 'nope' }), vim.NIL)
  eq(child.lua_get('_G.notes'), { "projects: alpha has no workspace 'nope'" })
end

T['M.status()'] = new_set()

T['M.status()']['is per workspace, or any for the project'] = function()
  local root = setup_live()
  start_server(root, 'beta/feature')
  eq(child.lua_get('_G.projects.status(...)', { 'beta', 'feature' }), 'running')
  eq(child.lua_get('_G.projects.status(...)', { 'beta', 'default' }), 'stopped')
  eq(child.lua_get('_G.projects.status(...)', { 'beta' }), 'running')
  eq(child.lua_get('_G.projects.status(...)', { 'gamma' }), 'stopped')
end

T['M.servers()'] = new_set()

T['M.servers()']['lists running servers by project, default workspace first'] = function()
  local root = setup_live()
  start_server(root, 'delta')
  start_server(root, 'beta/zed')
  start_server(root, 'beta/feature')
  start_server(root, 'beta')
  -- a socket file left by a server that died
  vim.fn.mkdir(root .. '/servers/gamma', 'p')
  vim.fn.writefile({}, root .. '/servers/gamma/default.sock')
  eq(child.lua_get('_G.projects.servers()'), {
    { project = 'beta', workspace = 'default' },
    { project = 'beta', workspace = 'feature' },
    { project = 'beta', workspace = 'zed' },
    { project = 'delta', workspace = 'default' },
  })
end

T['M.stop()'] = new_set()

T['M.stop()']['stops one workspace server, or every one of a project'] = function()
  local root = setup_live()
  start_server(root, 'beta')
  start_server(root, 'beta/feature')
  start_server(root, 'beta/zed')
  child.cmd('HueyProjectStop beta/feature')
  eq(child.lua_get('_G.projects.servers()'), {
    { project = 'beta', workspace = 'default' },
    { project = 'beta', workspace = 'zed' },
  })
  child.cmd('HueyProjectStop beta')
  eq(child.lua_get('_G.projects.servers()'), {})
end

T['M.remove_workspace()'] = new_set()

--- Workspace names jj knows about in `repo`, sorted.
local jj_workspaces = function(repo)
  local out = helpers.jj(repo, 'workspace', 'list', '-T', 'stringify(name) ++ "\\n"')
  local names = vim.split(vim.trim(out), '\n')
  table.sort(names)
  return names
end

T['M.remove_workspace()']['forgets the workspace and deletes its folder'] = function()
  local root, repo = setup_jj()
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'one')]]), true)
  eq(jj_workspaces(repo), { 'default', 'two' })
  eq(vim.fn.isdirectory(root .. '/workspaces/alpha/one'), 0)
  eq(vim.fn.isdirectory(root .. '/workspaces/alpha/two'), 1)
end

T['M.remove_workspace()']['forgets a workspace whose name has spaces'] = function()
  local root, repo = setup_jj()
  local path = root .. '/workspaces/alpha/fix the bug'
  helpers.jj(repo, 'workspace', 'add', '--name', 'fix the bug', path)
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'fix the bug')]]), true)
  eq(jj_workspaces(repo), { 'default', 'one', 'two' })
  eq(vim.fn.isdirectory(path), 0)
end

T['M.remove_workspace()']['forgets a workspace whose folder is already gone'] = function()
  local root, repo = setup_jj()
  vim.fn.delete(root .. '/workspaces/alpha/one', 'rf')
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'one')]]), true)
  eq(jj_workspaces(repo), { 'default', 'two' })
  eq(child.lua_get('_G.notes'), {})
end

T['M.remove_workspace()']['stops its server first'] = function()
  local root = setup_jj()
  -- `status` is stubbed, so ask the socket itself
  local sock = sock_of(root, 'alpha/one')
  local up = function()
    local ok, chan = pcall(vim.fn.sockconnect, 'pipe', sock, { rpc = true })
    if ok and chan ~= 0 then pcall(vim.fn.chanclose, chan) end
    return ok and chan ~= 0
  end
  start_server(root, 'alpha/one')
  eq(up(), true)
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'one')]]), true)
  eq(up(), false)
end

T['M.remove_workspace()']['refuses the default workspace'] = function()
  local _, repo = setup_jj()
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'default')]]), vim.NIL)
  eq(jj_workspaces(repo), { 'default', 'one', 'two' })
  eq(vim.fn.isdirectory(repo), 1)
  eq(child.lua_get('_G.notes'), { "projects: can't remove alpha: it is the project folder" })
end

T['M.remove_workspace()']['refuses the workspace this nvim is in'] = function()
  local root, repo = setup_jj()
  child.fn.chdir(root .. '/workspaces/alpha/one')
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'one')]]), vim.NIL)
  eq(jj_workspaces(repo), { 'default', 'one', 'two' })
  eq(child.lua_get('_G.notes'), { "projects: can't remove alpha/one: this nvim is in it. Connect to another workspace first" })
end

T['M.remove_workspace()']['refuses a workspace the project does not have'] = function()
  setup_jj()
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'nope')]]), vim.NIL)
  eq(child.lua_get('_G.notes'), { "projects: alpha has no workspace 'nope'" })
end

T['M.pick()'] = new_set()

T['M.pick()']['lists every workspace of every project'] = function()
  setup_jj()
  child.lua([[
    _G.MiniPick = { start = function(o) _G.source = o.source end }
    _G.projects.pick()
  ]])
  eq(
    child.lua_get([[vim.tbl_map(
      function(i) return _G.projects.label(i.project, i.workspace) end,
      _G.source.items
    )]]),
    { 'alpha', 'alpha/one', 'alpha/two', 'beta', 'gamma', 'delta' }
  )
  child.lua('_G.source.choose(_G.source.items[2])')
  child.poke_eventloop()
  eq(connected(), { 'alpha/one' })
end

-- Real terminal buffers ('buftype' cannot be set to 'terminal' by hand), with
-- `HueyTerm` stubbed to read icons from `_G.icons` and agents from
-- `_G.agents` so a test can change them.
local add_term_code = [[
  local icon, title, agent = ...
  -- nil args before a non-nil one arrive over RPC as vim.NIL
  if icon == vim.NIL then icon = nil end
  if title == vim.NIL then title = nil end
  _G.icons, _G.agents = _G.icons or {}, _G.agents or {}
  _G.HueyTerm = _G.HueyTerm or {
    get_icon = function(b) return _G.icons[b] end,
    get_status = function() end,
    is_agent = function(b) return _G.agents[b] == true end,
  }
  vim.cmd.enew()
  vim.fn.jobstart({ 'sleep', '30' }, { term = true })
  local b = vim.api.nvim_get_current_buf()
  _G.icons[b] = icon
  _G.agents[b] = agent
  if title then vim.b[b].term_title = title end
  return { bufnr = b, name = vim.api.nvim_buf_get_name(b) }
]]

--- Adds a terminal to server `chan` (or the child when nil) with status `icon`
--- (none when nil) and, when given, terminal `title`. `agent` marks it as
--- having reported a status before.
--- @return { bufnr: integer, name: string }
local add_term = function(chan, icon, title, agent)
  if chan then
    return vim.rpcrequest(chan, 'nvim_exec_lua', add_term_code, { icon, title, agent })
  end
  return child.lua(add_term_code, { icon, title, agent })
end

--- Agents `M.agents()` lists in the server labelled `label`.
local agents_of = function(label)
  local name, ws = label:match('^[^/]+'), label:match('/(.+)$') or 'default'
  return child.lua(
    [[
    local name, ws = ...
    return vim.tbl_filter(function(g) return g.workspace == ws end, _G.projects.agents(name))
  ]],
    { name, ws }
  )
end

--- `{ project, terminal name }` of every agent `M.agents()` lists.
local listed = function()
  return child.lua_get('vim.tbl_map(function(g) return { g.project, g.text } end, _G.projects.agents())')
end

T['M.agents()'] = new_set()

T['M.agents()']['lists terminals with a status from every running project'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local delta = start_server(root, 'delta')
  local working = add_term(delta, '∿')
  add_term(beta, nil) -- a terminal with no status
  local waiting = add_term(beta, '⏸')
  eq(listed(), { { 'beta', waiting.name }, { 'delta', working.name } })
  eq(child.lua_get('vim.tbl_map(function(g) return g.icon end, _G.projects.agents())'), { '⏸', '∿' })
end

T['M.agents()']['lists an agent with no status as idle'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  add_term(beta, '●', nil, true)
  add_term(beta, nil, nil, true) -- it cleared its state
  eq(child.lua_get('vim.tbl_map(function(g) return g.icon end, _G.projects.agents())'), { '●', '·' })
end

T['M.agents()']['shows the terminal title without its state glyph'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  add_term(beta, '∿', '◐ editing init.lua')
  add_term(beta, '⏸', 'plain title')
  eq(listed(), { { 'beta', 'editing init.lua' }, { 'beta', 'plain title' } })
end

T['M.agents()']['falls back to the buffer name without a summary'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local untitled = add_term(beta, '∿') -- title is the default `term://` name
  local fresh = add_term(beta, '⏸', '✳ Claude Code')
  eq(listed(), { { 'beta', untitled.name }, { 'beta', fresh.name } })
end

T['M.agents()']['skips a server without HueyTerm'] = function()
  local root = setup_live()
  start_server(root, 'beta') -- `--clean`, so no HueyTerm
  local delta = start_server(root, 'delta')
  local term = add_term(delta, '∿')
  eq(listed(), { { 'delta', term.name } })
end

T['M.agents()']['passes them to on_done without waiting'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local term = add_term(beta, '∿')
  child.lua('_G.got = nil; _G.projects.agents(nil, function(a) _G.got = a end)')
  eq(child.wait_for('_G.got ~= nil'), true)
  eq(child.lua_get('vim.tbl_map(function(g) return g.bufnr end, _G.got)'), { term.bufnr })
end

T['M.open_agent()'] = new_set()

T['M.open_agent()']['shows a remote terminal in its server, then connects'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local first = add_term(beta, '∿')
  add_term(beta, '⏸') -- now current in beta
  child.lua('_G.projects.open_agent(...)', { 'beta', 'default', first.bufnr })
  eq(vim.rpcrequest(beta, 'nvim_get_current_buf'), first.bufnr)
  eq(connected(), { 'beta' })
end

T['M.open_agent()']['shows a local terminal without connecting'] = function()
  local root = setup_live()
  child_listen_as(root, 'alpha')
  local here = add_term(nil, '∿')
  child.cmd('enew')
  child.lua('_G.projects.open_agent(...)', { 'alpha', 'default', here.bufnr })
  eq(child.api.nvim_get_current_buf(), here.bufnr)
  eq(connected(), {})
end

T['M.add_agent()'] = new_set()

T['M.add_agent()']['starts a terminal in a workspace server, leaving its UI be'] = function()
  local root = setup_live()
  local feature = start_server(root, 'beta/feature')
  local before = vim.rpcrequest(feature, 'nvim_get_current_buf')
  local buf = child.lua_get([[_G.projects.add_agent('beta', 'feature', 'fix the bug')]])
  eq(vim.rpcrequest(feature, 'nvim_get_current_buf'), before)
  eq(
    vim.rpcrequest(feature, 'nvim_exec_lua', 'return vim.bo[...].buftype', { buf }),
    'terminal'
  )
  eq(agents_of('beta/feature'), {
    {
      project = 'beta',
      workspace = 'feature',
      bufnr = buf,
      icon = '·',
      text = 'fix the bug',
      prompt = 'fix the bug',
    },
  })
  eq(
    vim.wait(5000, function()
      return vim.rpcrequest(feature, 'nvim_buf_get_lines', buf, 0, 1, false)[1] == 'fix the bug'
    end, 50),
    true
  )
end

T['M.add_agent()']['starts a terminal in its own server in process'] = function()
  local root = setup_live()
  child_listen_as(root, 'alpha')
  local before = child.api.nvim_get_current_buf()
  local buf = child.lua_get([[_G.projects.add_agent('alpha', 'default', 'hi')]])
  eq(child.api.nvim_get_current_buf(), before)
  eq(child.lua_get('vim.b[...].huey_prompt', { buf }), 'hi')
  eq(#agents_of('alpha'), 1)
end

T['M.add_agent()']['lists no agents of a stopped server'] = function()
  setup_live()
  eq(agents_of('beta'), {})
end

T['M.add_agent()']['shows the title over the prompt once the agent sets one'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local buf = child.lua_get([[_G.projects.add_agent('beta', 'default', 'fix it')]])
  vim.rpcrequest(beta, 'nvim_exec_lua', 'vim.b[...].term_title = "✳ Fixing it"', { buf })
  eq(agents_of('beta')[1].text, 'Fixing it')
  eq(agents_of('beta')[1].prompt, 'fix it')
end

T['M.add_agent()']['reports the status of the agent'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local bot = add_term(beta, '⏸')
  vim.rpcrequest(beta, 'nvim_exec_lua', [[
    local buf = ...
    _G.HueyTerm.get_status = function(b)
      if b ~= buf then return end
      return { state = 'blocked', kind = 'permission', msg = 'run rm?', started = 10, changed = 20 }
    end
  ]], { bot.bufnr })
  local g = agents_of('beta')[1]
  eq(
    { g.state, g.kind, g.progress, g.msg, g.started, g.changed },
    { 'blocked', 'permission', nil, 'run rm?', 10, 20 }
  )
end

T['M.add_agent()']['leaves out nvim-run terminals'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local bot = add_term(beta, '∿')
  vim.rpcrequest(beta, 'nvim_exec_lua', 'vim.b[...].nvim_run = { argv = { "make" } }', { bot.bufnr })
  eq(agents_of('beta'), {})
end

T['M.add_agent()']['drops an agent whose process exited'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local buf = child.lua_get([[_G.projects.add_agent('beta', 'default', 'fix it')]])
  vim.rpcrequest(beta, 'nvim_exec_lua', 'vim.fn.jobstop(vim.bo[...].channel)', { buf })
  eq(child.wait_for([[#_G.projects.agents('beta') == 0]]), true)
end

T['M.add_agent()']['takes a function from the prompt to the command'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  child.lua([[
    _G.projects.setup(vim.tbl_extend('force', HueyProjects.config, {
      agent_cmd = function(p) return { 'sh', '-c', 'echo "flag:$1"; sleep 30', 'sh', p } end,
    }))
  ]])
  local buf = child.lua_get([[_G.projects.add_agent('beta', 'default', 'fix it')]])
  eq(
    vim.wait(5000, function()
      return vim.rpcrequest(beta, 'nvim_buf_get_lines', buf, 0, 1, false)[1] == 'flag:fix it'
    end, 50),
    true
  )
  eq(agents_of('beta')[1].prompt, 'fix it')
end

T['M.add_agent()']['refuses a function that returns no command'] = function()
  setup_live()
  child.lua([[
    _G.projects.setup(vim.tbl_extend('force', HueyProjects.config, { agent_cmd = function() end }))
    _G.notes = {}
    vim.notify = function(m) table.insert(_G.notes, m) end
  ]])
  eq(child.lua_get([[_G.projects.add_agent('beta', 'default', 'hi')]]), vim.NIL)
  eq(child.lua_get('_G.notes'), { 'projects: agent_cmd returned no command' })
end

T['M.add_agent()']['shows the title the status reports over the terminal title'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local bot = add_term(beta, '∿', '✳ Terminal title')
  vim.rpcrequest(beta, 'nvim_exec_lua', [[
    local buf = ...
    _G.HueyTerm.get_status = function(b)
      if b == buf then return { state = 'working', title = 'Status title', app = 'codex' } end
    end
  ]], { bot.bufnr })
  local g = agents_of('beta')[1]
  eq({ g.text, g.app }, { 'Status title', 'codex' })
end

T['M.add_agent()']['ignores a terminal title that is only the program name'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local buf = child.lua_get([[_G.projects.add_agent('beta', 'default', 'fix it')]])
  vim.rpcrequest(beta, 'nvim_exec_lua', 'vim.b[...].term_title = "sh"', { buf })
  eq(agents_of('beta')[1].text, 'fix it')
end

T['M.remove_agent()'] = new_set()

T['M.remove_agent()']['deletes the terminal of an agent in its server'] = function()
  local root = setup_live()
  local beta = start_server(root, 'beta')
  local buf = child.lua_get([[_G.projects.add_agent('beta', 'default', 'fix it')]])
  eq(child.lua_get([[_G.projects.remove_agent('beta', 'default', ...)]], { buf }), true)
  eq(vim.rpcrequest(beta, 'nvim_buf_is_valid', buf), false)
  eq(agents_of('beta'), {})
end

T['M.remove_agent()']['deletes a terminal in its own server in process'] = function()
  local root = setup_live()
  child_listen_as(root, 'alpha')
  local buf = child.lua_get([[_G.projects.add_agent('alpha', 'default', 'hi')]])
  eq(child.lua_get([[_G.projects.remove_agent('alpha', 'default', ...)]], { buf }), true)
  eq(child.api.nvim_buf_is_valid(buf), false)
end

T['M.remove_agent()']['deletes a terminal shown behind a focused float'] = function()
  local root = setup_live()
  child_listen_as(root, 'alpha')
  local buf = child.lua_get([[_G.projects.add_agent('alpha', 'default', 'hi')]])
  -- the terminal fills the only regular window, with the explorer over it
  child.api.nvim_set_current_buf(buf)
  child.cmd('only')
  local float = child.lua_get([[vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), true,
    { relative = 'editor', row = 1, col = 1, width = 10, height = 2 })]])
  eq(child.lua_get([[_G.projects.remove_agent('alpha', 'default', ...)]], { buf }), true)
  eq(child.api.nvim_buf_is_valid(buf), false)
  eq(child.api.nvim_get_current_win(), float)
end

T['M.agents()']['lists agents of every running server, or of one project'] = function()
  local root = setup_live()
  child_listen_as(root, 'alpha')
  start_server(root, 'beta')
  start_server(root, 'beta/feature')
  start_server(root, 'delta')
  local a = child.lua_get([[_G.projects.add_agent('alpha', 'default', 'one')]])
  local f = child.lua_get([[_G.projects.add_agent('beta', 'feature', 'two')]])
  local d = child.lua_get([[_G.projects.add_agent('delta', 'default', 'three')]])
  local where = function(list)
    return vim.tbl_map(function(g) return { g.project, g.workspace, g.bufnr, g.text } end, list)
  end
  eq(where(child.lua_get('_G.projects.agents()')), {
    { 'alpha', 'default', a, 'one' },
    { 'beta', 'feature', f, 'two' },
    { 'delta', 'default', d, 'three' },
  })
  eq(where(child.lua_get([[_G.projects.agents('beta')]])), {
    { 'beta', 'feature', f, 'two' },
  })
end

T['git'] = new_set()

--- Worktree folder names git knows about in `repo`, the main one as
--- `default`, sorted.
local git_worktrees = function(repo)
  local names = {}
  for line in vim.gsplit(helpers.git(repo, 'worktree', 'list', '--porcelain'), '\n') do
    local path = line:match('^worktree (.*)$')
    if path then names[#names + 1] = #names == 0 and 'default' or vim.fs.basename(path) end
  end
  table.sort(names)
  return names
end

T['git']['vcs() is git for a git repo, nil for a plain folder'] = function()
  setup_git()
  eq(child.lua_get([[_G.projects.vcs('alpha')]]), 'git')
  eq(child.lua_get([[_G.projects.vcs('beta')]]), vim.NIL)
end

T['git']['workspaces() lists the worktrees, default first'] = function()
  local root, repo = setup_git()
  -- git reports resolved paths, and the temp dir may sit under a symlink
  root = vim.uv.fs_realpath(root)
  eq(child.lua_get([[_G.projects.workspaces('alpha')]]), {
    { name = 'default', path = repo },
    { name = 'one', path = root .. '/workspaces/alpha/one' },
    { name = 'two', path = root .. '/workspaces/alpha/two' },
  })
end

T['git']['add_workspace() makes a worktree on a new branch'] = function()
  local root, repo = setup_git()
  local path = root .. '/workspaces/alpha/fix the bug'
  eq(child.lua_get([[_G.projects.add_workspace('alpha', 'fix the bug')]]), path)
  eq(git_worktrees(repo), { 'default', 'fix the bug', 'one', 'two' })
  eq(vim.trim(helpers.git(path, 'branch', '--show-current')), 'fix-the-bug')
  eq(vim.fn.filereadable(path .. '/a.txt'), 1)
end

T['git']['add_workspace() checks out a branch that exists'] = function()
  local root, repo = setup_git()
  helpers.git(repo, 'branch', 'feature')
  local path = root .. '/workspaces/alpha/feature'
  eq(child.lua_get([[_G.projects.add_workspace('alpha', 'feature')]]), path)
  eq(vim.trim(helpers.git(path, 'branch', '--show-current')), 'feature')
end

T['git']['remove_workspace() removes the worktree and keeps the branch'] = function()
  local root, repo = setup_git()
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'one')]]), true)
  eq(git_worktrees(repo), { 'default', 'two' })
  eq(vim.fn.isdirectory(root .. '/workspaces/alpha/one'), 0)
  eq(vim.trim(helpers.git(repo, 'branch', '--list', 'one')), 'one')
end

T['git']['remove_workspace() refuses a worktree with changes'] = function()
  local root, repo = setup_git()
  vim.fn.writefile({ 'new' }, root .. '/workspaces/alpha/one/b.txt')
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'one')]]), vim.NIL)
  eq(git_worktrees(repo), { 'default', 'one', 'two' })
  eq(child.lua_get('_G.notes'), { "projects: can't remove alpha/one: it has uncommitted changes. Commit or stash them first" })
end

T['git']['remove_workspace() prunes a worktree whose folder is gone'] = function()
  local root, repo = setup_git()
  vim.fn.delete(root .. '/workspaces/alpha/one', 'rf')
  eq(child.lua_get([[_G.projects.remove_workspace('alpha', 'one')]]), true)
  eq(git_worktrees(repo), { 'default', 'two' })
  eq(child.lua_get('_G.notes'), {})
end

T['git']['current() finds the workspace in a git repo'] = function()
  local root, repo = setup_git()
  child.fn.chdir(repo)
  eq(current('workspace'), 'default')
  child.fn.chdir(root .. '/workspaces/alpha/two')
  eq(current('workspace'), 'two')
end

T['git']['a colocated jj repo uses jj'] = function()
  helpers.skip_if_no_jj()
  local _, repo = setup_git()
  helpers.jj(repo, 'git', 'init', '--colocate')
  eq(child.lua_get([[_G.projects.vcs('alpha')]]), 'jj')
end

return T
