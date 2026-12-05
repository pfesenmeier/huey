-- Each module must load and set up on its own: no other huey module set up,
-- and no 'mini.nvim' on 'runtimepath'.
local helpers = dofile('tests/helpers.lua')

local eq = helpers.expect.equality
local new_set = MiniTest.new_set

local child = helpers.new_child_neovim()

-- Only this repo on 'runtimepath', unlike 'scripts/minimal_init.lua'
local start_bare = function() child.restart({ '-u', 'NONE', '--cmd', 'set rtp+=.' }) end

local T = new_set({ hooks = { pre_case = start_bare, post_once = child.stop } })

T['sets up alone'] = new_set({ parametrize = { { 'term' }, { 'termlink' }, { 'projects' }, { 'presentation' } } })

T['sets up alone']['without other modules'] = function(name)
  local args = name == 'projects' and { { store = vim.fn.tempname() } } or {}
  child.lua(('require("huey.%s").setup(...)'):format(name), args)

  eq(child.lua_get('package.loaded["mini.pick"] == nil'), true)
  eq(child.lua_get('package.loaded["huey.projects"] == nil'), name ~= 'projects')
  eq(child.lua_get('package.loaded["huey.explorer"] == nil'), true)
end

T['agents sets up with only projects'] = function()
  child.lua('require("huey.agents").setup()')
  eq(child.lua_get('type(HueyAgents.list)'), 'function')
  eq(child.lua_get('package.loaded["mini.pick"] == nil'), true)
  eq(child.lua_get('package.loaded["huey.explorer"] == nil'), true)
  eq(child.lua_get('package.loaded["huey.term"] == nil'), true)
end

T['projects does not load agents'] = function()
  child.lua('require("huey.projects").setup(...)', { { store = vim.fn.tempname() } })
  eq(child.lua_get('package.loaded["huey.agents"] == nil'), true)
end

T['explorer loads without setup'] = function()
  eq(child.lua_get('type(require("huey.explorer"))'), 'table')
end

-- Records what `vim.ui.select()` is asked, and picks nothing
local stub_select = function()
  child.lua([[
    _G.selects = {}
    vim.ui.select = function(items, opts, on_choice)
      local texts = vim.tbl_map(opts.format_item, items)
      table.insert(_G.selects, { prompt = opts.prompt, texts = texts })
      on_choice(nil)
    end
  ]])
end

T['projects picks with vim.ui.select without mini.pick'] = function()
  stub_select()
  local store = vim.fn.tempname()
  vim.fn.writefile({ vim.json.encode({ { name = 'here', path = vim.fn.getcwd() } }) }, store)
  child.lua([[require('huey.projects').setup(...)]], { { store = store } })
  child.lua([[require('huey.projects').pick()]])
  local selects = child.lua_get('_G.selects')
  eq(#selects, 1)
  eq(selects[1].prompt, 'Workspaces')
  eq(#selects[1].texts, 1)
  helpers.expect.match(selects[1].texts[1], 'here')
end

return T
