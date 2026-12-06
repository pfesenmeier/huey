-- 'plex.internal.census' on its own: indexing a read, and one poll shared by
-- every watcher. `PlexAgents.list()` is stubbed, so no server is asked.
-- 'tests/test_explorer.lua' covers the panes and statusline that watch it.
local helpers = dofile('tests/helpers.lua')

local child = helpers.new_child_neovim()
local eq = helpers.expect.equality
local new_set = MiniTest.new_set

local temp = {}

--- Projects `alpha` and `beta`, with servers `alpha`, `alpha/x` and `beta`.
--- `PlexAgents.list()` counts its calls in `_G.reads`, answers from
--- `_G.found` (agents by server label) and, in the background, only when
--- `_G.answer()` is called, so a test decides when each read comes back.
local setup = function()
  local root = helpers.new_temp_dir()
  table.insert(temp, root)
  child.lua(
    [[
    local root = ...
    local projects = require('plex.projects')
    projects.setup({ store = root .. '/projects.json', server_dir = root .. '/servers' })
    projects.servers = function()
      return {
        { project = 'alpha', workspace = 'default', addr = 'a', label = 'alpha' },
        { project = 'alpha', workspace = 'x', addr = 'ax', label = 'alpha/x' },
        { project = 'beta', workspace = 'default', addr = 'b', label = 'beta' },
      }
    end
    _G.found, _G.reads, _G.waiting = {}, 0, {}
    local agents = require('plex.agents')
    agents.list = function(on_done, servers)
      _G.reads = _G.reads + 1
      local out, answered = {}, {}
      for _, s in ipairs(servers) do
        answered[s.addr] = true
        for _, text in ipairs(_G.found[s.label] or {}) do
          table.insert(out, { server = s, text = text })
        end
      end
      if not on_done then return out, answered end
      table.insert(_G.waiting, function() on_done(out, answered) end)
    end
    -- answers the oldest read still waiting
    _G.answer = function() table.remove(_G.waiting, 1)() end
    _G.census = require('plex.internal.census')
  ]],
    { root }
  )
end

local T = new_set({
  hooks = {
    pre_case = function()
      child.setup()
      setup()
    end,
    post_case = function()
      for _, dir in ipairs(temp) do
        vim.fn.delete(dir, 'rf')
      end
      temp = {}
    end,
    post_once = child.stop,
  },
})

--- Texts of the agents `expr` gives in the child
local texts = function(expr)
  return child.lua_get(
    ('vim.tbl_map(function(g) return g.text end, %s)'):format(expr)
  )
end

T['read()'] = new_set()

T['read()']['indexes agents by workspace and project'] = function()
  child.lua(
    [[_G.found = { alpha = { 'one' }, ['alpha/x'] = { 'two' }, beta = { 'three' } }]]
  )
  child.lua('_G.c = _G.census.read()')
  eq(texts('_G.c.agents'), { 'one', 'two', 'three' })
  eq(texts([[_G.census.agents_in(_G.c, 'alpha')]]), { 'one', 'two' })
  eq(texts([[_G.census.agents_in(_G.c, 'alpha', 'x')]]), { 'two' })
  eq(texts([[_G.census.agents_in(_G.c, 'beta', 'default')]]), { 'three' })
  eq(texts([[_G.census.agents_in(_G.c, 'gamma')]]), {})
  eq(
    child.lua_get('_G.c.running'),
    { alpha = true, ['alpha/x'] = true, beta = true }
  )
  eq(child.lua_get('_G.c.running_projects'), { alpha = true, beta = true })
  eq(child.lua_get('_G.census.last() == _G.c'), true)
end

T['index()'] = new_set()

T['index()']['a server that did not answer is not running'] = function()
  local c = child.lua_get([[_G.census.index(
    { { project = 'alpha', addr = 'a', label = 'alpha' }, { project = 'beta', addr = 'b', label = 'beta' } },
    {},
    { a = true },
    { name = 'alpha', index = 1, workspace = 'x' }
  )]])
  eq(c.running, { alpha = true })
  eq(c.running_projects, { alpha = true })
  eq(c.current, { name = 'alpha', index = 1, label = 'alpha/x' })
end

T['watch()'] = new_set()

T['watch()']['one read in flight serves every watcher'] = function()
  child.lua([[
    _G.got = {}
    _G.stop_a = _G.census.watch(20, function(c) table.insert(_G.got, 'a' .. #c.agents) end, true)
    _G.stop_b = _G.census.watch(5000, function(c) table.insert(_G.got, 'b' .. #c.agents) end)
  ]])
  -- the poll ticks many times while the first read waits, starting no other
  child.lua('vim.wait(200, function() return false end)')
  eq(child.lua_get('_G.reads'), 1)
  child.lua([[_G.found = { beta = { 'one' } }; _G.answer()]])
  child.poke_eventloop()
  local got = child.lua_get('_G.got')
  table.sort(got)
  eq(got, { 'a0', 'b0' })
  child.lua('_G.stop_a(); _G.stop_b()')
end

T['watch()']['drops a background read that a newer read overtook'] = function()
  child.lua([[
    _G.got = {}
    _G.stop = _G.census.watch(5000, function(c) table.insert(_G.got, #c.agents) end)
    _G.census.poll()
    _G.found = { beta = { 'one' } }
    _G.census.read()
    _G.answer()
  ]])
  child.poke_eventloop()
  eq(child.lua_get('_G.got'), {})
  eq(texts('_G.census.last().agents'), { 'one' })
  child.lua('_G.stop()')
end

T['watch()']['polls no more once the last watcher stops'] = function()
  child.lua([[
    _G.stop = _G.census.watch(20, function() end)
    _G.stop()
    vim.wait(200, function() return false end)
  ]])
  eq(child.lua_get('_G.reads'), 0)
end

return T
