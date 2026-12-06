-- The nvim servers of 'plex.projects': one headless nvim per workspace,
-- listening at `<dir>/<project>/<workspace>.sock`. Starts, finds, asks and
-- stops them. Knows sockets, not projects. Internal: no setup, no global, no
-- docs of its own.
--
-- `Servers.new(dir, notify)` gives a pool for one `dir`. Every function of a
-- pool that reaches a server first checks that `dir` is a folder of this
-- user's alone (see `pool.trusted()`), so no caller can forget to; and
-- `pool.stop()` refuses to discard unsaved changes unless forced, so no caller
-- can forget that either.
local rpc = require('plex.internal.rpc')

local Servers = {}
local H = {}

--- A pool of the servers listening in `dir`. `notify(msg, level)` is told
--- what went wrong where a caller has nothing to say it with: why `dir` is
--- not used (once per reason), and why a server did not start.
---@param dir string
---@param notify fun(msg: string, level: string?)
---@return plex.ServerPool
Servers.new = function(dir, notify)
  ---@class plex.ServerPool
  local pool = { dir = dir }
  local warned = {}

  --- Address of the server of workspace `ws` (default `default`) of project
  --- `name`, running or not.
  pool.addr = function(name, ws)
    return dir .. '/' .. name .. '/' .. (ws or 'default') .. '.sock'
  end

  --- True when servers may listen in `dir`: a folder of this user's that no
  --- one else can use, creating it or tightening its mode as needed.
  --- Otherwise a socket there may be someone else's, who would see the Lua
  --- sent to it and could take over the UI on `:connect`, so it is false,
  --- after saying why once.
  pool.trusted = function()
    local why = H.distrust(dir)
    if not why then return true end
    if not warned[why] then
      warned[why] = true
      local msg = '`server_dir` %s %s, so no servers are used: remove it, or set '
        .. 'another `server_dir`'
      notify(msg:format(dir, why), 'ERROR')
    end
    return false
  end

  --- True when a server answers at `addr`.
  pool.probe = function(addr)
    if not vim.uv.fs_stat(addr) then return false end
    if not pool.trusted() then return false end
    local ok, chan = pcall(vim.fn.sockconnect, 'pipe', addr, { rpc = true })
    if not ok or chan == 0 then return false end
    pcall(vim.fn.chanclose, chan)
    return true
  end

  --- Workspaces of project `name` whose server is running, `default` first,
  --- then by name. With `probe = false`, those with a socket, whether it
  --- answers or not.
  ---@param name string
  ---@param probe boolean?
  ---@return string[]
  pool.running = function(name, probe)
    if not pool.trusted() then return {} end
    local sub = dir .. '/' .. name
    local out = {}
    for _, f in ipairs(vim.fn.isdirectory(sub) == 1 and vim.fn.readdir(sub) or {}) do
      local ws = f:match('^(.+)%.sock$')
      if ws and (probe == false or pool.probe(pool.addr(name, ws))) then
        out[#out + 1] = ws
      end
    end
    table.sort(out, function(a, b)
      if a == 'default' or b == 'default' then return a == 'default' and b ~= a end
      return a < b
    end)
    return out
  end

  --- Project and workspace this process serves, by its own listen address,
  --- or nil when it serves none in `dir`.
  ---@return string? project
  ---@return string? workspace
  pool.serving = function()
    local prefix = dir .. '/'
    for _, addr in ipairs(vim.fn.serverlist()) do
      if vim.startswith(addr, prefix) then
        local name, ws = addr:sub(#prefix + 1):match('^([^/]+)/([^/]+)%.sock$')
        if name then return name, ws end
      end
    end
  end

  --- Starts a headless server at `addr` with its cwd at `path`, and waits up
  --- to 2 seconds for it to answer. True when it does.
  ---@param addr string
  ---@param path string
  ---@return boolean
  pool.start = function(addr, path)
    -- macOS caps a socket path at 104 bytes; nvim would fail to listen
    if #addr > 103 then
      local fix =
        'use a shorter project or workspace name, or a shorter `server_dir`'
      notify(('socket path is too long (%d bytes): %s'):format(#addr, fix), 'ERROR')
      return false
    end
    if not pool.trusted() then return false end
    vim.fn.mkdir(vim.fs.dirname(addr), 'p', tonumber('700', 8))
    -- progpath, not 'nvim': run the same nvim binary as this one
    vim.fn.jobstart({
      vim.v.progpath ~= '' and vim.v.progpath or 'nvim',
      '--listen',
      addr,
      '--headless',
      '--cmd',
      'cd ' .. vim.fn.fnameescape(path),
      -- A headless server has no terminal to ask for its background color, so
      -- it would default to dark. Copy this one's, which came from the terminal.
      '--cmd',
      'set background=' .. vim.o.background,
    }, { detach = true })
    if not vim.wait(2000, function() return pool.probe(addr) end, 50) then
      local fix = ('run `nvim --headless --listen %s` in %s to see why'):format(
        addr,
        path
      )
      notify(('the server did not start in 2 seconds: %s'):format(fix), 'ERROR')
      return false
    end
    return true
  end

  --- Stops the servers at `addrs`. Stops none while one has buffers with
  --- unsaved changes, unless `force`: returns nil and why instead. A server
  --- that doesn't answer has none, so a hung one can still be stopped.
  ---@param addrs string[]
  ---@param force boolean? discard unsaved changes
  ---@return true|nil
  ---@return string? why not, when refused
  pool.stop = function(addrs, force)
    if not force then
      local names = {}
      for _, addr in ipairs(addrs) do
        vim.list_extend(names, pool.run(addr, H.code_unsaved) or {})
      end
      if #names > 0 then
        local why = 'unsaved changes in %s. Save them, or force it with !'
        return nil, why:format(table.concat(names, ', '))
      end
    end
    for _, addr in ipairs(addrs) do
      H.quit(addr, pool.probe)
    end
    return true
  end

  --- Runs Lua chunk `code` in the server at `addr`, as |rpc.run()| does, or
  --- in process when `addr` is this nvim. Nil without asking when `dir` is
  --- not trusted.
  pool.run = function(addr, code, args, on_done)
    if not rpc.is_self(addr) and not pool.trusted() then
      if on_done then vim.schedule(function() on_done(nil) end) end
      return
    end
    return rpc.run(addr, code, args, on_done)
  end

  return pool
end

-- Helpers --------------------------------------------------------------------

-- Names of the buffers with unsaved changes, which stopping the server with
-- `qa!` would lose
H.code_unsaved = [[
  local out = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[b].modified and vim.bo[b].buftype == '' then
      local name = vim.api.nvim_buf_get_name(b)
      out[#out + 1] = name == '' and '[No Name]' or vim.fn.fnamemodify(name, ':~:.')
    end
  end
  return out
]]

-- Why `dir` must not hold servers, or nil when it may: see `pool.trusted()`
H.distrust = function(dir)
  if not vim.uv.fs_lstat(dir) then vim.fn.mkdir(dir, 'p', tonumber('700', 8)) end
  local stat = vim.uv.fs_lstat(dir)
  if not stat then return "couldn't be created" end
  if stat.type ~= 'directory' then return 'is not a folder' end
  if stat.uid ~= vim.uv.getuid() then return 'belongs to another user' end
  if bit.band(stat.mode, tonumber('077', 8)) ~= 0 then
    if not vim.uv.fs_chmod(dir, tonumber('700', 8)) then
      return 'is open to other users and its mode could not be set to 700'
    end
  end
end

-- Stops the server at `addr` with `qa!`, which discards unsaved changes, and
-- waits up to a second for `probe` to find it gone
H.quit = function(addr, probe)
  local ok, chan = pcall(vim.fn.sockconnect, 'pipe', addr, { rpc = true })
  if not ok or chan == 0 then return end
  pcall(vim.rpcnotify, chan, 'nvim_command', 'qa!')
  pcall(vim.fn.chanclose, chan)
  vim.wait(1000, function() return not probe(addr) end, 50)
  pcall(os.remove, addr)
end

return Servers
