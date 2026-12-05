-- Each module must load and set up on its own: no other huey module set up,
-- and no 'mini.nvim' on 'runtimepath'.
local helpers = dofile('tests/helpers.lua')

local eq = helpers.expect.equality
local new_set = MiniTest.new_set

local child = helpers.new_child_neovim()

-- Only this repo on 'runtimepath', unlike 'scripts/minimal_init.lua'
local start_bare = function() child.restart({ '-u', 'NONE', '--cmd', 'set rtp+=.' }) end

local T = new_set({ hooks = { pre_case = start_bare, post_once = child.stop } })

local setup_args = {
  projects = { { store = '', pinned = {} } },
}

T['sets up alone'] = new_set({
  parametrize = { { 'term' }, { 'termlink' }, { 'projects' }, { 'jj' }, { 'prs' } },
})

T['sets up alone']['without other modules'] = function(name)
  local args = setup_args[name] or {}
  if name == 'projects' then args[1].store = vim.fn.tempname() end
  child.lua(('require("huey.%s").setup(...)'):format(name), args)

  eq(child.lua_get('package.loaded["mini.pick"] == nil'), true)
  -- No module pulls in the bigger ones it does not need
  if name ~= 'prs' then eq(child.lua_get('package.loaded["huey.projects"] == nil'), name ~= 'projects') end
  eq(child.lua_get('package.loaded["huey.explorer"] == nil'), true)
end

T['loads alone'] = new_set({
  parametrize = { { 'explorer' }, { 'hook' }, { 'hub.client' }, { 'hub.view' }, { 'hub.tui' } },
})

T['loads alone']['without setup'] = function(name)
  eq(child.lua_get(('type(require("huey.%s"))'):format(name)), 'table')
end

T['term needs no hub client'] = function()
  child.lua('require("huey.term").setup()')
  eq(child.lua_get('package.loaded["huey.hub.client"] == nil'), true)
  eq(child.lua_get('type(_G.HueyTerm)'), 'table')
end

T['projects pickers say they need mini.pick'] = function()
  child.lua([[
    _G.notes = {}
    vim.notify = function(msg) table.insert(_G.notes, msg) end
    local p = require('huey.projects')
    p.setup({ store = vim.fn.tempname(), pinned = {} })
    p.pick()
    p.pick_add()
    p.pick_bots()
  ]])
  eq(#child.lua_get('_G.notes'), 3)
  helpers.expect.match(child.lua_get('_G.notes[1]'), 'mini%.pick')
end

T['workspace_bracketed says it needs mini.bracketed'] = function()
  child.lua([[
    _G.notes = {}
    vim.notify = function(msg) table.insert(_G.notes, msg) end
    require('huey.projects').workspace_bracketed('forward')
  ]])
  helpers.expect.match(child.lua_get('_G.notes[1]'), 'mini%.bracketed')
end

return T
