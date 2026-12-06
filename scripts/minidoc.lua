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

-- A block meant for the help: a module's header, which starts with its tag
-- (e.g. `*huey.term*`), or any block with an explicit `@tag`
local is_doc = function(b)
  return b:has_descendant(function(x)
    if type(x) == 'string' then return x:find('^%*huey[%w.]*%*') ~= nil end
    return type(x) == 'table' and x.info ~= nil and x.info.id == '@tag'
  end)
end

-- Leave helpers out of the help: a `---` block on an `H.*` function or on a
-- `local` only documents internals, for the language server.
hooks.block_pre = function(b)
  local after = code_after(b)
  local internal = after:find('^H%.') or after:find('^local ')
  if internal and not is_doc(b) then return b:clear_lines() end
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
  'agents',
  'explorer',
  'term',
  'termlink',
}

-- Files documented in another module's help, by module. 'lua/huey/rpc.lua',
-- 'lua/huey/status.lua' and 'lua/huey/vcs.lua' are internal and have no help.
local sources = {}

for _, m in ipairs(modules) do
  local input = sources[m] or { 'lua/huey/' .. m .. '.lua' }
  local output = 'doc/' .. (m == 'init' and 'huey' or 'huey-' .. m) .. '.txt'
  minidoc.generate(
    input,
    output,
    { hooks = hooks, annotation_extractor = annotation_extractor }
  )
end
