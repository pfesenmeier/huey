-- 'plex.internal.servers' on its own: a pool of servers in one folder, its
-- trust in that folder, and stopping that never loses unsaved changes unasked.
-- 'tests/test_projects.lua' covers the same through 'plex.projects'.
local helpers = dofile('tests/helpers.lua')

local child = helpers.new_child_neovim()
local eq = helpers.expect.equality
local new_set = MiniTest.new_set

local temp = {}

--- A pool in a new folder, as `_G.pool`; notifications go to `_G.notes`
local new_pool = function()
  local root = helpers.new_temp_dir()
  table.insert(temp, root)
  child.lua(
    [[
    _G.notes = {}
    _G.pool = require('plex.internal.servers').new(..., function(msg)
      table.insert(_G.notes, msg)
    end)
  ]],
    { root .. '/servers' }
  )
  return root
end

--- Starts the server of `name`/`ws` in `root`, and returns its address
local start = function(root, name, ws)
  local addr = child.lua_get('_G.pool.addr(...)', { name, ws })
  eq(child.lua_get('_G.pool.start(...)', { addr, root }), true)
  return addr
end

local T = new_set({
  hooks = {
    pre_case = child.setup,
    post_case = function()
      child.lua([[
        if _G.pool then
          for _, name in ipairs({ 'alpha', 'beta' }) do
            local addrs = vim.tbl_map(function(ws) return _G.pool.addr(name, ws) end, _G.pool.running(name))
            _G.pool.stop(addrs, true)
          end
        end
      ]])
      for _, dir in ipairs(temp) do
        vim.fn.delete(dir, 'rf')
      end
      temp = {}
    end,
    post_once = child.stop,
  },
})

T['addr()'] = function()
  local root = new_pool()
  eq(
    child.lua_get([[_G.pool.addr('alpha', 'one')]]),
    root .. '/servers/alpha/one.sock'
  )
  eq(child.lua_get([[_G.pool.addr('alpha')]]), root .. '/servers/alpha/default.sock')
end

T['running()'] = new_set()

T['running()']['lists answering servers, default first'] = function()
  local root = new_pool()
  start(root, 'alpha', 'zed')
  start(root, 'alpha', 'default')
  start(root, 'alpha', 'feature')
  start(root, 'beta')
  eq(child.lua_get([[_G.pool.running('alpha')]]), { 'default', 'feature', 'zed' })
end

T['running()']['without probing, lists a stale socket too'] = function()
  local root = new_pool()
  vim.fn.mkdir(root .. '/servers/alpha', 'p')
  vim.fn.writefile({}, root .. '/servers/alpha/gone.sock')
  eq(child.lua_get([[_G.pool.running('alpha')]]), {})
  eq(child.lua_get([[_G.pool.running('alpha', false)]]), { 'gone' })
end

T['stop()'] = new_set()

T['stop()']['refuses while a server has unsaved changes, unless forced'] = function()
  local root = new_pool()
  local one = start(root, 'alpha', 'one')
  local two = start(root, 'alpha', 'two')
  child.lua(
    [[_G.pool.run(..., "vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'x' })")]],
    { two }
  )

  local res = child.lua(
    'local ok, why = _G.pool.stop(...); return { ok = ok, why = why }',
    { { one, two } }
  )
  eq(res.ok, nil)
  helpers.expect.match(res.why, '^unsaved changes in %[No Name%]')
  -- none stopped, not even the clean one
  eq(child.lua_get([[_G.pool.running('alpha')]]), { 'one', 'two' })

  eq(child.lua_get('_G.pool.stop(...)', { { one, two }, true }), true)
  eq(child.lua_get([[_G.pool.running('alpha')]]), {})
end

T['trusted()'] = new_set()

T['trusted()']['makes the folder for this user alone'] = function()
  local root = new_pool()
  eq(child.lua_get('_G.pool.trusted()'), true)
  local mode = vim.uv.fs_stat(root .. '/servers').mode
  eq(('%o'):format(bit.band(mode, tonumber('777', 8))), '700')
end

T['trusted()']['a link is not trusted, and nothing reaches through it'] = function()
  local root = helpers.new_temp_dir()
  table.insert(temp, root)
  vim.fn.mkdir(root .. '/real', 'p', tonumber('700', 8))
  vim.uv.fs_symlink(root .. '/real', root .. '/link')
  child.lua(
    [[
    _G.notes = {}
    _G.pool = require('plex.internal.servers').new(..., function(msg)
      table.insert(_G.notes, msg)
    end)
  ]],
    { root .. '/link' }
  )
  local addr = child.lua_get([[_G.pool.addr('alpha')]])
  eq(child.lua_get('_G.pool.trusted()'), false)
  eq(child.lua_get('_G.pool.start(...)', { addr, root }), false)
  eq(child.lua_get('_G.pool.run(...)', { addr, 'return 1' }), vim.NIL)
  eq(child.lua_get([[_G.pool.running('alpha', false)]]), {})
  -- said once
  eq(#child.lua_get('_G.notes'), 1)
  helpers.expect.match(child.lua_get('_G.notes[1]'), 'is not a folder')
end

return T
