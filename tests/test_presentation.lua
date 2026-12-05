local helpers = dofile('tests/helpers.lua')

local child = helpers.new_child_neovim()
local eq = helpers.expect.equality
local new_set = MiniTest.new_set

local temp_roots = {}

--- A folder holding `files`, file name -> lines.
--- @param files table<string, string[]>
--- @return string dir
local new_deck = function(files)
  local dir = helpers.new_temp_dir()
  table.insert(temp_roots, dir)
  for name, lines in pairs(files) do
    vim.fn.writefile(lines, vim.fs.joinpath(dir, name))
  end
  return dir
end

--- Three slides, out of order on purpose, plus a file that is no slide.
local default_deck = function()
  return new_deck({
    ['02-middle.md'] = { '# Middle' },
    ['01-intro.md'] = { '# Intro', '', 'Hello' },
    ['03-end.md'] = { '# End' },
    ['notes.txt'] = { 'not a slide' },
  })
end

local setup = function(config)
  child.lua([[require('huey.presentation').setup(...)]], { config or {} })
end

local open = function(dir) return child.lua_get([[HueyPresentation.open(...)]], { dir }) end
local index = function() return child.lua_get([[HueyPresentation.get_state().index]]) end
local is_open = function() return child.lua_get([[HueyPresentation.is_open()]]) end
local title = function()
  local t = child.lua_get([[vim.api.nvim_win_get_config(HueyPresentation.H.state.win).title]])
  -- a title is a list of { text, hl } chunks
  return t[1][1]
end

local T = new_set({
  hooks = {
    pre_case = function()
      child.setup()
      setup()
    end,
    post_case = function()
      for _, root in ipairs(temp_roots) do
        vim.fn.delete(root, 'rf')
      end
      temp_roots = {}
    end,
    post_once = child.stop,
  },
})

T['setup()'] = new_set()

T['setup()']['creates the global and the command'] = function()
  eq(child.lua_get('type(_G.HueyPresentation)'), 'table')
  eq(child.fn.exists(':HueyPresentation'), 2)
end

T['setup()']['merges the config over the defaults'] = function()
  setup({ window = { width = 40 } })
  eq(child.lua_get('HueyPresentation.config.window.width'), 40)
  eq(child.lua_get('HueyPresentation.config.window.height'), 0.8)
  eq(child.lua_get('HueyPresentation.config.mappings.next'), { 'l', '<Right>' })
end

T['open()'] = new_set()

T['open()']['shows the first slide by file name'] = function()
  local dir = default_deck()
  eq(open(dir), true)
  eq(is_open(), true)
  eq(child.get_lines(), { '# Intro', '', 'Hello' })
  eq(title(), ' 01-intro.md  1/3 ')
  eq(child.bo.filetype, 'markdown')
  eq(child.bo.modifiable, false)
  eq(child.api.nvim_win_get_config(0).relative, 'editor')
end

T['open()']['lists only Markdown files'] = function()
  local dir = default_deck()
  open(dir)
  local files = child.lua_get('HueyPresentation.get_state().files')
  eq(vim.tbl_map(vim.fs.basename, files), { '01-intro.md', '02-middle.md', '03-end.md' })
end

T['open()']['warns and opens nothing for a folder with no slides'] = function()
  local dir = new_deck({ ['readme.txt'] = { 'x' } })
  child.lua([[
    _G.notes = {}
    vim.notify = function(msg) table.insert(_G.notes, msg) end
  ]])
  eq(open(dir), false)
  eq(is_open(), false)
  eq(#child.lua_get('_G.notes'), 1)
  helpers.expect.match(child.lua_get('_G.notes[1]'), 'no Markdown files')
end

T['open()']['uses `dir` from the config, then the current directory'] = function()
  local dir = default_deck()
  setup({ dir = dir })
  open()
  eq(index(), 1)
  eq(child.lua_get('HueyPresentation.get_state().dir'), dir)

  child.lua('HueyPresentation.close()')
  setup()
  child.fn.chdir(dir)
  open()
  eq(child.lua_get('HueyPresentation.get_state().dir'), dir)
end

T['open()']['starts another folder at its first slide'] = function()
  local one, two = default_deck(), default_deck()
  open(one)
  child.type_keys('l')
  eq(index(), 2)
  child.lua('HueyPresentation.close()')
  open(two)
  eq(index(), 1)
end

T['navigation'] = new_set()

T['navigation']['moves with l and h'] = function()
  open(default_deck())
  child.type_keys('l')
  eq(child.get_lines(), { '# Middle' })
  eq(title(), ' 02-middle.md  2/3 ')
  child.type_keys('h')
  eq(child.get_lines(), { '# Intro', '', 'Hello' })
end

T['navigation']['moves with the arrow keys'] = function()
  open(default_deck())
  child.type_keys('<Right>', '<Right>')
  eq(index(), 3)
  child.type_keys('<Left>')
  eq(index(), 2)
end

T['navigation']['stops at the first and last slide'] = function()
  open(default_deck())
  child.type_keys('h')
  eq(index(), 1)
  child.type_keys('l', 'l', 'l', 'l')
  eq(index(), 3)
  eq(child.get_lines(), { '# End' })
end

T['navigation']['takes a count'] = function()
  open(default_deck())
  child.type_keys('2l')
  eq(index(), 3)
  child.type_keys('5h')
  eq(index(), 1)
end

T['navigation']['go() jumps to a slide'] = function()
  open(default_deck())
  child.lua('HueyPresentation.go(3)')
  eq(index(), 3)
  child.lua('HueyPresentation.go(99)')
  eq(index(), 3)
end

T['navigation']['does nothing while closed'] = function()
  open(default_deck())
  child.lua('HueyPresentation.close()')
  child.lua('HueyPresentation.next()')
  eq(index(), 1)
end

T['navigation']['reads a slide again when it is shown'] = function()
  local dir = default_deck()
  open(dir)
  vim.fn.writefile({ '# Middle, edited' }, vim.fs.joinpath(dir, '02-middle.md'))
  child.type_keys('l')
  eq(child.get_lines(), { '# Middle, edited' })
end

T['navigation']['uses the mappings in the config'] = function()
  setup({ mappings = { next = 'n', prev = 'p', close = {} } })
  open(default_deck())
  child.type_keys('n')
  eq(index(), 2)
  child.type_keys('p')
  eq(index(), 1)
  -- the defaults are not mapped
  child.type_keys('l')
  eq(index(), 1)
  eq(child.fn.maparg('q', 'n', false, true).buffer, nil)
end

T['closing'] = new_set()

T['closing']['q and <Esc> close the window'] = function()
  local dir = default_deck()
  open(dir)
  child.type_keys('q')
  eq(is_open(), false)
  open(dir)
  child.type_keys('<Esc>')
  eq(is_open(), false)
end

T['closing']['toggle() reopens on the same slide'] = function()
  local dir = default_deck()
  child.lua('HueyPresentation.toggle(...)', { dir })
  child.type_keys('l')
  child.lua('HueyPresentation.toggle()')
  eq(is_open(), false)
  child.lua('HueyPresentation.toggle(...)', { dir })
  eq(is_open(), true)
  eq(index(), 2)
  eq(child.get_lines(), { '# Middle' })
end

T['closing']['opens again after the window is closed with :close'] = function()
  local dir = default_deck()
  open(dir)
  child.cmd('close')
  eq(is_open(), false)
  eq(open(dir), true)
  eq(child.get_lines(), { '# Intro', '', 'Hello' })
end

T['closing']['the command toggles'] = function()
  local dir = default_deck()
  child.cmd('HueyPresentation ' .. vim.fn.fnameescape(dir))
  eq(is_open(), true)
  child.cmd('HueyPresentation')
  eq(is_open(), false)
end

T['window'] = new_set()

T['window']['sizes itself from the config'] = function()
  setup({ window = { width = 30, height = 10 } })
  open(default_deck())
  local config = child.api.nvim_win_get_config(0)
  eq(config.width, 30)
  eq(config.height, 10)
end

T['window']['takes fractions of the editor'] = function()
  setup({ window = { width = 0.5, height = 0.5 } })
  open(default_deck())
  local config = child.api.nvim_win_get_config(0)
  eq(config.width, math.floor(child.o.columns * 0.5))
end

T['window']['has a border even without winborder'] = function()
  child.o.winborder = ''
  open(default_deck())
  eq(type(child.api.nvim_win_get_config(0).border), 'table')
end

return T
