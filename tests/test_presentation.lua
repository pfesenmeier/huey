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

local open = function(dir)
  return child.lua_get([[HueyPresentation.open(...)]], { dir })
end
local index = function() return child.lua_get([[HueyPresentation.get_state().index]]) end
local is_open = function() return child.lua_get([[HueyPresentation.is_open()]]) end
local title = function()
  local t = child.lua_get(
    [[vim.api.nvim_win_get_config(HueyPresentation.H.state.win).title]]
  )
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
  eq(
    vim.tbl_map(vim.fs.basename, files),
    { '01-intro.md', '02-middle.md', '03-end.md' }
  )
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

T['front matter'] = new_set()

--- Inline padding per buffer line (0 for none) and the filler lines above
--- the first line.
local layout = function()
  return child.lua([[
    local H = HueyPresentation.H
    local pads, fill = {}, 0
    for i = 1, vim.api.nvim_buf_line_count(H.state.buf) do
      pads[i] = 0
    end
    local marks = vim.api.nvim_buf_get_extmarks(H.state.buf, H.ns, 0, -1, { details = true })
    for _, m in ipairs(marks) do
      local d = m[4]
      if d.virt_text then pads[m[2] + 1] = #d.virt_text[1][1] end
      if d.virt_lines then fill = #d.virt_lines end
    end
    return { pads = pads, fill = fill }
  ]])
end

local center_deck = function(slide)
  setup({ window = { width = 40, height = 20 } })
  return new_deck({ ['01.md'] = slide })
end

T['front matter']['is not shown and is in get_state()'] = function()
  open(new_deck({
    ['01.md'] = { '---', 'center: true', 'title: "Huey"', '---', '# Hi' },
  }))
  eq(child.get_lines(), { '# Hi' })
  eq(
    child.lua_get('HueyPresentation.get_state().meta'),
    { center = true, title = 'Huey' }
  )
end

T['front matter']['reads true and false words'] = function()
  local parse = function(lines)
    return child.lua_get('HueyPresentation.H.parse_front_matter(...)', { lines })
  end
  eq(
    parse({ '---', 'a: yes', 'b: Off', "c: 'x'", 'd: 1', '...' }),
    { a = true, b = false, c = 'x', d = '1' }
  )
end

T['front matter']['needs a closing line and the first line'] = function()
  open(new_deck({ ['01.md'] = { '---', 'center: true', '# Hi' } }))
  eq(child.get_lines(), { '---', 'center: true', '# Hi' })
  eq(child.lua_get('HueyPresentation.get_state().meta'), {})

  child.lua('HueyPresentation.close()')
  open(new_deck({ ['01.md'] = { '# Hi', '---', 'center: true', '---' } }))
  eq(child.get_lines(), { '# Hi', '---', 'center: true', '---' })
end

T['front matter']['center: true centers each line and the slide'] = function()
  open(center_deck({ '---', 'center: true', '---', '# Hi', '', 'Hello there' }))
  local width = child.api.nvim_win_get_width(0)
  local height = child.api.nvim_win_get_height(0)
  eq(layout(), {
    pads = { math.floor((width - 4) / 2), 0, math.floor((width - 11) / 2) },
    fill = math.floor((height - 3) / 2),
  })
  eq(child.fn.winsaveview().topfill, math.floor((height - 3) / 2))
end

T['front matter']['keeps a code block aligned'] = function()
  open(center_deck({
    '---',
    'center: true',
    '---',
    '```lua',
    'local x = 1',
    'x = x + 100',
    '```',
  }))
  local pad = math.floor((child.api.nvim_win_get_width(0) - 11) / 2)
  eq(layout().pads, { pad, pad, pad, pad })
end

T['front matter']['without center, slides are shown as written'] = function()
  open(center_deck({ '# Hi' }))
  eq(layout(), { pads = { 0 }, fill = 0 })
end

T['front matter']['center in the config is the default'] = function()
  setup({ center = true, window = { width = 40, height = 20 } })
  local dir = new_deck({
    ['01.md'] = { '# Hi' },
    ['02.md'] = { '---', 'center: false', '---', '# Hi' },
  })
  open(dir)
  eq(layout().pads[1] > 0, true)
  child.type_keys('l')
  eq(layout(), { pads = { 0 }, fill = 0 })
end

T['front matter']['moving between slides centers each anew'] = function()
  local dir = new_deck({
    ['01.md'] = { '---', 'center: true', '---', '# Hi' },
    ['02.md'] = { '# Hi' },
  })
  open(dir)
  eq(layout().pads[1] > 0, true)
  child.type_keys('l')
  eq(layout(), { pads = { 0 }, fill = 0 })
  child.type_keys('h')
  eq(layout().pads[1] > 0, true)
end

T['front matter']['follows a resize'] = function()
  setup({ window = { width = 0.5, height = 0.5 } })
  open(new_deck({ ['01.md'] = { '---', 'center: true', '---', '# Hi' } }))
  local before = layout().pads[1]
  child.o.columns = child.o.columns + 40
  child.api.nvim_exec_autocmds('VimResized', {})
  eq(layout().pads[1], math.floor((child.api.nvim_win_get_width(0) - 4) / 2))
  eq(layout().pads[1] > before, true)
end

return T
