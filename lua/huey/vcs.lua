-- jj and git, as 'huey.projects' uses them for workspaces: detecting a repo,
-- and listing, adding and removing its workspaces (jj workspaces or git
-- worktrees). Knows folders, not projects. Internal: no setup, no global, no
-- docs of its own.
--
-- `Vcs.jj` and `Vcs.git` do the same things for their program. Each function
-- that runs one returns its result, or nil and a message naming the command,
-- e.g. 'jj workspace add: ...'.
local Vcs = {}
local H = {}

--- Version control system of the folder at `path`: 'jj' when it or a parent
--- holds `.jj`, else 'git' when one holds `.git`, as `jj root` and `git
--- rev-parse` find them, else nil. A colocated jj repo, which is a git repo
--- too, is 'jj'. A repo whose program is not installed counts as none. Runs
--- no program.
---@param path string
---@return 'jj'|'git'|nil
Vcs.at = function(path)
  if vim.fn.isdirectory(path) == 0 then return end
  for _, kind in ipairs({ 'jj', 'git' }) do
    if vim.fs.root(path, '.' .. kind) and vim.fn.executable(kind) == 1 then
      return kind
    end
  end
end

--- Workspaces of many repos at once: each of `repos`, by key, is
--- `{ kind = 'jj'|'git', root = <folder> }`. Asks every repo before waiting
--- on any, so listing many costs about as much as listing one.
---@param repos table<any, { kind: 'jj'|'git', root: string }>
---@return table<any, { name: string, path: string }[]> lists by key, `default` first
---@return table<any, string> errors by key, for the repos that failed
Vcs.list = function(repos)
  local pending = {}
  for key, repo in pairs(repos) do
    local args = Vcs[repo.kind].list_args
    pending[key] = {
      kind = repo.kind,
      args = args,
      wait = H.start(repo.root, H.cmd(repo.kind, args)),
    }
  end
  local lists, errors = {}, {}
  for key, p in pairs(pending) do
    local stdout, err = p.wait()
    if stdout then
      lists[key] = Vcs[p.kind].parse(stdout)
    else
      errors[key] = H.describe(p.kind, p.args, err)
    end
  end
  return lists, errors
end

-- jj -------------------------------------------------------------------------

-- A workspace's name is its jj workspace name.
Vcs.jj = {
  -- Terminal UI that `J` and `:HueyProjectVcs` show
  ui = 'jjui',

  -- --ignore-working-copy: listing should not snapshot the working copy.
  -- stringify: a bare name is quoted when it holds spaces or symbols.
  list_args = {
    'workspace',
    'list',
    '--ignore-working-copy',
    '-T',
    [[stringify(name) ++ "\t" ++ self.root() ++ "\n"]],
  },

  -- The output of `list_args`. A workspace whose folder is gone has an empty
  -- path.
  parse = function(out)
    local list = {}
    for line in vim.gsplit(out, '\n', { trimempty = true }) do
      local ws, path = line:match('^(.-)\t(.*)$')
      if ws then
        table.insert(
          list,
          ws == 'default' and 1 or #list + 1,
          { name = ws, path = vim.fs.normalize(path) }
        )
      end
    end
    return list
  end,

  -- Creates workspace `ws` of the repo at `root` in folder `path`. `-r @-`
  -- pins the old default: newer jj starts a workspace on the closest
  -- immutable commit, which has none of the project's files.
  add = function(root, ws, path)
    return H.run('jj', root, { 'workspace', 'add', '--name', ws, '-r', '@-', path })
  end,

  -- Never: jj records every change in the workspace's commit, which `remove`
  -- keeps
  dirty = function() return false end,

  -- Forgets workspace `ws` of the repo at `root`, whose folder is `path`, or
  -- nil when it is gone. jj keeps the working copy's commit, but only holds
  -- the changes it has seen: forgetting looks at no folder, and the caller
  -- deletes the folder next. So any jj command in the folder first records
  -- edits made since jj last ran there. When it fails (e.g. a stale working
  -- copy) nothing is removed.
  remove = function(root, ws, path)
    if path then
      local _, err = H.run('jj', path, { 'status' })
      if err then return nil, "couldn't record its changes, so kept it: " .. err end
    end
    return H.run('jj', root, { 'workspace', 'forget', ws })
  end,
}

-- git ------------------------------------------------------------------------

-- A worktree's name is its folder's name. The main worktree is `default`.
Vcs.git = {
  ui = 'lazygit',

  list_args = { 'worktree', 'list', '--porcelain' },

  -- The output of `list_args`: one block per worktree, separated by blank
  -- lines. A bare repo has no files to work in, so it is left out.
  parse = function(out)
    local list = {}
    for block in vim.gsplit(out, '\n\n', { plain = true, trimempty = true }) do
      local path = block:match('^worktree (.-)\n') or block:match('^worktree (.*)$')
      if path and not block:find('\nbare') then
        path = vim.fs.normalize(path)
        list[#list + 1] =
          { name = #list == 0 and 'default' or vim.fs.basename(path), path = path }
      end
    end
    return list
  end,

  -- Checks out branch `ws` in folder `path`, made from the HEAD of the repo at
  -- `root` when it does not exist yet. Branch names can't hold spaces, so
  -- those become dashes.
  add = function(root, ws, path)
    local branch = ws:gsub('%s+', '-')
    local ref = 'refs/heads/' .. branch
    local exists = H.run('git', root, { 'show-ref', '--verify', '--quiet', ref })
      ~= nil
    local args = exists and { 'worktree', 'add', path, branch }
      or { 'worktree', 'add', '-b', branch, path }
    return H.run('git', root, args)
  end,

  -- True when the worktree at `path` has uncommitted changes, which `remove`
  -- would lose
  dirty = function(path)
    local out, err = H.run('git', path, { 'status', '--porcelain' })
    if not out then return nil, err end
    return out ~= ''
  end,

  -- Removes the worktree at `path`, keeping its branch. One whose folder is
  -- gone (`path` nil) is only pruned.
  remove = function(root, _, path)
    if not path then return H.run('git', root, { 'worktree', 'prune' }) end
    return H.run('git', root, { 'worktree', 'remove', path })
  end,
}

-- Helpers --------------------------------------------------------------------

-- The command line of `prog args`
H.cmd = function(prog, args)
  local base = prog == 'jj' and { 'jj', '--no-pager' } or { prog }
  return vim.list_extend(base, args)
end

-- Starts `cmd` in `cwd` without waiting. Returns a function that waits for
-- it and returns stdout, or nil and the error when it fails or its program is
-- not installed.
H.start = function(cwd, cmd)
  local ok, proc = pcall(vim.system, cmd, { cwd = cwd, text = true })
  return function()
    if not ok then return nil, proc end
    local out = proc:wait()
    if out.code ~= 0 then return nil, vim.trim(out.stderr) end
    return out.stdout
  end
end

-- What failed, e.g. 'jj workspace add: ...'
H.describe = function(prog, args, err)
  return ('%s %s %s: %s'):format(prog, args[1], args[2] or '', err)
end

-- Runs `prog args` in `cwd` and waits. Returns stdout, or nil and what failed.
H.run = function(prog, cwd, args)
  local out, err = H.start(cwd, H.cmd(prog, args))()
  if out then return out end
  return nil, H.describe(prog, args, err)
end

return Vcs
