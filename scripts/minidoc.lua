-- Generates the help files in 'doc/' from the `---` comments in 'lua/huey/'.
-- Run from the repo root with `make documentation`.
local minidoc = require('mini.doc')

if _G.MiniDoc == nil then minidoc.setup() end

local hooks = vim.deepcopy(MiniDoc.default_hooks)

-- First line of code after a block
local code_after = function(b)
  for _, l in ipairs(b.info.afterlines) do
    if l:find('%S') then return l end
  end
  return ''
end

-- A module's header, which starts with its tag, e.g. `*huey.term*`
local is_header = function(b)
  return b:has_descendant(function(x) return type(x) == 'string' and x:find('^%*huey[%w.]*%*') ~= nil end)
end

-- Leave helpers out of the help: a `---` block on an `H.*` function or on a
-- `local` only documents internals, for the language server.
hooks.block_pre = function(b)
  local after = code_after(b)
  local internal = after:find('^H%.') or after:find('^local ')
  if internal and not is_header(b) then return b:clear_lines() end
  MiniDoc.default_hooks.block_pre(b)
end

-- Accept both `---@param` and `--- @param`, since the code uses both
local annotation_extractor = function(l)
  local from, to, id = l:find('^%-%-%- ?(@%S*) ?')
  if from then return from, to, id end
  return l:find('^%-%-%-(%S*) ?')
end

local modules = {
  'init',
  'projects',
  'explorer',
  'term',
  'termlink',
  'hub',
  'prs',
  'jj',
}

local sources = {
  hub = {
    'lua/huey/hub/proto.lua',
    'lua/huey/hub/view.lua',
    'lua/huey/hub/client.lua',
    'lua/huey/hub/server.lua',
    'lua/huey/hub/tui.lua',
    'lua/huey/hook.lua',
  },
}

for _, m in ipairs(modules) do
  local input = sources[m] or { 'lua/huey/' .. m .. '.lua' }
  local output = 'doc/' .. (m == 'init' and 'huey' or 'huey-' .. m) .. '.txt'
  minidoc.generate(input, output, { hooks = hooks, annotation_extractor = annotation_extractor })
end
