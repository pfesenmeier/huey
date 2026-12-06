-- 'plex.internal.vcs' on its own: detecting repos, reading jj and git output,
-- and listing many repos at once. 'tests/test_projects.lua' covers adding and
-- removing workspaces through 'plex.projects'.
local helpers = dofile('tests/helpers.lua')

local child = helpers.new_child_neovim()
local eq = helpers.expect.equality
local new_set = MiniTest.new_set

local temp = {}

local T = new_set({
  hooks = {
    pre_case = function()
      child.setup()
      child.lua([[_G.vcs = require('plex.internal.vcs')]])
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

local keep = function(dir)
  table.insert(temp, dir)
  return dir
end

--- `vcs.at()` of `path` in the child.
local at = function(path) return child.lua_get('_G.vcs.at(...)', { path }) end

T['at()'] = new_set()

T['at()']['is jj in a jj repo and its subfolders'] = function()
  helpers.skip_if_no_jj()
  local repo = keep(helpers.new_jj_repo({ ['sub/a.txt'] = { 'a' } }))
  eq(at(repo), 'jj')
  eq(at(repo .. '/sub'), 'jj')
end

T['at()']['is git in a git repo'] = function()
  helpers.skip_if_no_git()
  local repo = keep(helpers.new_git_repo({ ['a.txt'] = { 'a' } }))
  eq(at(repo), 'git')
end

T['at()']['is nil for a plain folder, or one that is not there'] = function()
  local dir = keep(helpers.new_temp_dir())
  eq(at(dir), vim.NIL)
  eq(at(dir .. '/missing'), vim.NIL)
end

T['at()']['is nil when the program is not installed'] = function()
  helpers.skip_if_no_git()
  local repo = keep(helpers.new_git_repo({ ['a.txt'] = { 'a' } }))
  child.lua('vim.env.PATH = ""')
  eq(at(repo), vim.NIL)
end

T['parse'] = new_set()

T['parse']['jj puts default first, and keeps a missing folder empty'] = function()
  local out = 'one\t/w/one\ndefault\t/repo\ngone\t\n'
  eq(child.lua_get('_G.vcs.jj.parse(...)', { out }), {
    { name = 'default', path = '/repo' },
    { name = 'one', path = '/w/one' },
    { name = 'gone', path = '' },
  })
end

T['parse']['git names worktrees by folder, the main one default'] = function()
  local out = table.concat({
    'worktree /repo',
    'HEAD abc',
    'branch refs/heads/main',
    '',
    'worktree /w/fix',
    'HEAD def',
    'branch refs/heads/fix',
    '',
  }, '\n')
  eq(child.lua_get('_G.vcs.git.parse(...)', { out }), {
    { name = 'default', path = '/repo' },
    { name = 'fix', path = '/w/fix' },
  })
end

T['parse']['git leaves out a bare repo'] = function()
  local out = 'worktree /repo.git\nbare\n\nworktree /w/fix\nHEAD def\n'
  eq(child.lua_get('_G.vcs.git.parse(...)', { out }), {
    { name = 'default', path = '/w/fix' },
  })
end

T['list()'] = new_set()

T['list()']['lists every repo by key, and says which failed'] = function()
  helpers.skip_if_no_git()
  helpers.skip_if_no_jj()
  local git = keep(helpers.new_git_repo({ ['a.txt'] = { 'a' } }))
  local jj = keep(helpers.new_jj_repo({ ['a.txt'] = { 'a' } }))
  local plain = keep(helpers.new_temp_dir())
  child.lua(
    [[
    local git, jj, plain = ...
    _G.lists, _G.errors = _G.vcs.list({
      a = { kind = 'git', root = git },
      b = { kind = 'jj', root = jj },
      c = { kind = 'git', root = plain },
    })
  ]],
    { git, jj, plain }
  )
  eq(
    child.lua_get('vim.tbl_map(function(l) return #l end, _G.lists)'),
    { a = 1, b = 1 }
  )
  eq(child.lua_get('_G.lists.b[1].name'), 'default')
  eq(child.lua_get('vim.tbl_keys(_G.errors)'), { 'c' })
  helpers.expect.match(child.lua_get('_G.errors.c'), '^git worktree list: ')
end

T['git.dirty()'] = function()
  helpers.skip_if_no_git()
  local repo = keep(helpers.new_git_repo({ ['a.txt'] = { 'a' } }))
  local dirty = function() return child.lua_get('_G.vcs.git.dirty(...)', { repo }) end
  eq(dirty(), false)
  vim.fn.writefile({ 'b' }, repo .. '/a.txt')
  eq(dirty(), true)
end

return T
