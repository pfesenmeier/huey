-- The READMEs in 'readmes/' are written by hand, unlike the help, which is
-- generated from the code. These check the parts that go stale when the code
-- changes: default configs, function tables and command tables.
local helpers = dofile('tests/helpers.lua')

local child = helpers.new_child_neovim()
local eq = helpers.expect.equality
local new_set = MiniTest.new_set

local T = new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

--- The text of 'readmes/plex-<name>.md' under heading `## <heading>`, up to
--- the next heading of that level.
local section = function(name, heading)
  local lines = vim.fn.readfile(('readmes/plex-%s.md'):format(name))
  local out, inside = {}, false
  for _, l in ipairs(lines) do
    if l:match('^## ') then inside = l == '## ' .. heading end
    if inside then out[#out + 1] = l end
  end
  assert(#out > 0, ('readmes/plex-%s.md has no "## %s"'):format(name, heading))
  return table.concat(out, '\n')
end

--- The first backticked name of every table row of `text` matching `pattern`.
local rows = function(text, pattern)
  local out = {}
  for l in vim.gsplit(text, '\n') do
    local name = l:match(pattern)
    if name then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

T['default config'] = new_set({
  parametrize = { { 'agents', true }, { 'projects', false }, { 'termlink', true } },
})

T['default config']['matches the module'] = function(name, same_values)
  local block = section(name, 'Default config'):match('```lua\n(.-)\n```')
  local readme, module = unpack(child.lua(
    [[
    local name, block = ...
    local readme = assert(loadstring('return ' .. block))()
    -- before setup, `config` holds the defaults
    return { readme, require('plex.' .. name).config }
  ]],
    { name, block }
  ))
  if same_values then
    eq(readme, module)
  else
    -- values that depend on the environment, such as `server_dir`
    local keys = function(t)
      local out = vim.tbl_keys(t)
      table.sort(out)
      return out
    end
    eq(keys(readme), keys(module))
  end
end

T['plex.agents API table lists its functions'] = function()
  local listed = rows(section('agents', 'API'), '^| `([%w_]+)%(')
  local functions = child.lua([[
    local out = {}
    for k, v in pairs(require('plex.agents')) do
      if type(v) == 'function' and k ~= 'setup' then out[#out + 1] = k end
    end
    table.sort(out)
    return out
  ]])
  eq(listed, functions)
end

T['plex.projects command table lists its commands'] = function()
  local listed = rows(section('projects', 'Commands'), '^| `:(%w+)')
  local commands = child.lua(
    [[
    require('plex.projects').setup(...)
    local out = vim.tbl_filter(
      function(c) return vim.startswith(c, 'PlexProject') end,
      vim.tbl_keys(vim.api.nvim_get_commands({}))
    )
    table.sort(out)
    return out
  ]],
    { { store = vim.fn.tempname(), server_dir = vim.fn.tempname() } }
  )
  eq(listed, commands)
end

return T
