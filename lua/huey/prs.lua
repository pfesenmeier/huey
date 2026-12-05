--- *huey.prs* Open pull requests of every project
---
--- # Setup ~
---
--- `require('huey.prs').setup()` creates `:HueyPrs`. Lists the projects of
--- |huey.projects|, so it depends on that module. Needs `gh` for GitHub and
--- `az` (with the devops extension) for Azure DevOps.
---
--- # Description ~
---
--- Huey PRs: a floating window listing the open pull requests of every project
--- in 'lua/huey/projects.lua', with their build and review status. Draft PRs are
--- left out unless they are your own.
---
--- The provider comes from each project's `origin` remote: GitHub goes through
--- `gh pr list`, Azure DevOps through `az repos pr list`, and build status for
--- Azure DevOps through one `az repos pr policy list` per PR. Projects with no
--- remote, or one on another host, are listed as such.
---
--- Every project is fetched at the same time and its section redraws as soon
--- as its own result arrives. Results are kept between opens: opening shows
--- them at once, and they are fetched again when older than two minutes and
--- every two minutes while the window is open. `R` fetches now.
---
--- Each PR line shows its build (`✓` pass, `✗` fail, `∿` running) and review
--- (`●` approved, `◌` pending, `!` changes requested), then its number, title,
--- author, review state and branch. `⚠` marks merge conflicts, `draft` marks
--- your own draft PRs and your own PRs are bold. `g?` lists the mappings.
local projects = require('huey.projects')

local Prs = {}
local H = {}

H.ns = vim.api.nvim_create_namespace('HueyPrs')

local refresh_ms = 2 * 60 * 1000

--- Most `az` processes running at once; each is a Python start-up that costs a
--- second or more of CPU.
local max_jobs = 4

--- Results by project name: `{ state = 'loading'|'ok'|'error'|'none', prs,
--- err, at }`. `state = 'none'` is a project with no remote we can read.
H.cache = {}

--- Remote of each project by path, as `H.parse_remote()` returns it, or
--- `false` when it has none we know.
H.remotes = {}

--- Login of the current user per provider ('github', 'ado'), to bold their PRs.
H.me = {}

H.win, H.buf, H.timer = nil, nil, nil
H.help_win = nil

--- The project and PR on each line of the buffer, as last rendered.
H.rows = {}

H.is_open = function(win) return win ~= nil and vim.api.nvim_win_is_valid(win) end

-- Commands --------------------------------------------------------------------

H.queue, H.running = {}, 0

--- Runs `cmd` without blocking and calls `cb(ok, stdout, stderr)` on the main
--- loop. `az` calls wait in a queue so at most `max_jobs` run at once.
H.run = function(cmd, cb)
  local start = function()
    H.running = H.running + 1
    local ok_spawn, err = pcall(vim.system, cmd, { text = true }, function(out)
      vim.schedule(function()
        H.running = H.running - 1
        H.next_job()
        cb(out.code == 0, out.stdout or '', out.stderr or '')
      end)
    end)
    if not ok_spawn then
      H.running = H.running - 1
      vim.schedule(function()
        H.next_job()
        cb(false, '', tostring(err))
      end)
    end
  end
  if cmd[1] ~= 'az' then return start() end
  table.insert(H.queue, start)
  H.next_job()
end

H.next_job = function()
  while H.running < max_jobs and #H.queue > 0 do
    table.remove(H.queue, 1)()
  end
end

--- First non-empty line of `stderr`, for the error shown in place of a
--- project's PRs.
H.first_line = function(stderr)
  for line in vim.gsplit(stderr, '\n') do
    line = vim.trim(line)
    if line ~= '' then return line end
  end
  return 'failed'
end

-- Remotes ---------------------------------------------------------------------

--- Reads the provider and repository out of a remote URL.
--- @param url string
--- @return table|false { kind = 'github', repo = 'owner/name' } or
---   { kind = 'ado', org, project, repo }; false for any other URL
H.parse_remote = function(url)
  url = vim.trim(url or '')
  local owner, name = url:match('github%.com[:/]([^/]+)/([^/]+)$')
  if owner then return { kind = 'github', repo = owner .. '/' .. name:gsub('%.git$', '') } end

  local org, project, repo = url:match('dev%.azure%.com/([^/]+)/([^/]+)/_git/([^/]+)$')
  if not org then
    org, project, repo = url:match('ssh%.dev%.azure%.com:v3/([^/]+)/([^/]+)/([^/]+)$')
  end
  if not org then
    org, project, repo = url:match('([^/.@]+)%.visualstudio%.com/([^/]+)/_git/([^/]+)$')
  end
  if not org then return false end
  local decode = function(s)
    return (s:gsub('%%(%x%x)', function(h) return string.char(tonumber(h, 16)) end))
  end
  return { kind = 'ado', org = decode(org), project = decode(project), repo = decode(repo) }
end

--- The remote of the project at `path`, read once and kept.
--- @return table|false
H.remote = function(path)
  if H.remotes[path] ~= nil then return H.remotes[path] end
  local out = vim.system({ 'git', '-C', path, 'remote', 'get-url', 'origin' }, { text = true }):wait()
  local remote = out.code == 0 and H.parse_remote(out.stdout) or false
  H.remotes[path] = remote
  return remote
end

-- Normalizing -----------------------------------------------------------------

--- A PR as both providers are shown:
--- `{ id, title, author, branch, url, review, checks, conflicts, mine, draft }`, with
--- `review` one of 'approved', 'changes', 'pending', 'none' and `checks` one of
--- 'pass', 'fail', 'running', 'none'.

local gh_review = { APPROVED = 'approved', CHANGES_REQUESTED = 'changes', REVIEW_REQUIRED = 'pending' }

local gh_failed = {
  FAILURE = true, CANCELLED = true, TIMED_OUT = true, ACTION_REQUIRED = true,
  STARTUP_FAILURE = true, ERROR = true,
}

--- Rolls a GitHub `statusCheckRollup` up to one state. It mixes check runs
--- (`status`, `conclusion`) and commit statuses (`state`).
H.gh_checks = function(rollup)
  if type(rollup) ~= 'table' or #rollup == 0 then return 'none' end
  local running = false
  for _, c in ipairs(rollup) do
    if gh_failed[c.conclusion] or gh_failed[c.state] then return 'fail' end
    if (c.status and c.status ~= 'COMPLETED') or c.state == 'PENDING' or c.state == 'EXPECTED' then
      running = true
    end
  end
  return running and 'running' or 'pass'
end

--- @param list table[] decoded `gh pr list --json` output
--- @param me string? GitHub login of the current user
H.from_github = function(list, me)
  local prs = {}
  for _, p in ipairs(list) do
    local author = type(p.author) == 'table' and p.author.login or ''
    local mine = me ~= nil and author == me
    -- drafts are only shown when they are yours
    if mine or not p.isDraft then
      prs[#prs + 1] = {
        id = p.number,
        title = p.title,
        author = author,
        branch = p.headRefName or '',
        url = p.url,
        review = gh_review[p.reviewDecision] or 'none',
        checks = H.gh_checks(p.statusCheckRollup),
        conflicts = p.mergeable == 'CONFLICTING',
        mine = mine,
        draft = p.isDraft == true,
      }
    end
  end
  return prs
end

--- Review state from Azure DevOps reviewer votes: 10 approved, 5 approved with
--- suggestions, 0 none, -5 waiting for author, -10 rejected. Approved needs
--- every required reviewer to approve.
H.ado_review = function(reviewers)
  if type(reviewers) ~= 'table' or #reviewers == 0 then return 'none' end
  local approved, required_waiting = false, false
  for _, r in ipairs(reviewers) do
    local vote = tonumber(r.vote) or 0
    if vote < 0 then return 'changes' end
    if vote > 0 then approved = true end
    if r.isRequired == true and vote <= 0 then required_waiting = true end
  end
  if approved and not required_waiting then return 'approved' end
  return 'pending'
end

--- @param list table[] decoded `az repos pr list` output
--- @param remote table the project's remote from `H.parse_remote()`
--- @param me string? Azure DevOps user name (email) of the current user
H.from_ado = function(list, remote, me)
  local prs = {}
  local base = ('https://dev.azure.com/%s/%s/_git/%s/pullrequest/'):format(
    remote.org,
    (remote.project:gsub(' ', '%%20')),
    (remote.repo:gsub(' ', '%%20'))
  )
  for _, p in ipairs(list) do
    local by = type(p.createdBy) == 'table' and p.createdBy or {}
    local unique = by.uniqueName or ''
    local mine = me ~= nil and unique:lower() == me:lower()
    -- drafts are only shown when they are yours
    if mine or not p.isDraft then
      prs[#prs + 1] = {
        id = p.pullRequestId,
        title = p.title,
        author = by.displayName or unique,
        branch = (p.sourceRefName or ''):gsub('^refs/heads/', ''),
        url = base .. p.pullRequestId,
        review = H.ado_review(p.reviewers),
        -- filled in by the policy fetch
        checks = 'loading',
        conflicts = p.mergeStatus == 'conflicts',
        mine = mine,
        draft = p.isDraft == true,
      }
    end
  end
  return prs
end

--- Build state from the policies of an Azure DevOps PR. Only build and status
--- policies count; reviewer and work item policies are covered by review.
H.ado_checks = function(policies)
  local seen, running = false, false
  for _, p in ipairs(policies or {}) do
    local conf = type(p.configuration) == 'table' and p.configuration or {}
    local kind = type(conf.type) == 'table' and conf.type.displayName or ''
    if (kind == 'Build' or kind == 'Status') and conf.isEnabled ~= false and p.status ~= 'notApplicable' then
      seen = true
      if p.status == 'rejected' or p.status == 'broken' then return 'fail' end
      if p.status == 'running' or p.status == 'queued' then running = true end
    end
  end
  if not seen then return 'none' end
  return running and 'running' or 'pass'
end

-- Fetching --------------------------------------------------------------------

--- The projects to list; a function so tests can swap it.
H.projects = function()
  local names, paths = projects.names(), projects.paths()
  local list = {}
  for i, name in ipairs(names) do
    list[i] = { name = name, path = vim.fs.normalize(paths[i]) }
  end
  return list
end

--- Reads the current user of `kind` once, then calls `cb()`. A failure leaves
--- it unknown, so nothing is bold.
H.with_me = function(kind, cb)
  if H.me[kind] ~= nil then return cb() end
  local cmd = kind == 'github' and { 'gh', 'api', 'user', '--jq', '.login' }
    or { 'az', 'account', 'show', '--query', 'user.name', '-o', 'tsv' }
  H.run(cmd, function(ok, stdout)
    H.me[kind] = ok and vim.trim(stdout) or false
    cb()
  end)
end

H.decode = function(stdout)
  local ok, list = pcall(vim.json.decode, stdout, { luanil = { object = true, array = true } })
  if ok and type(list) == 'table' then return list end
end

H.fetch_github = function(name, remote, done)
  H.with_me('github', function()
    local cmd = {
      'gh', 'pr', 'list', '-R', remote.repo, '--state', 'open', '--limit', '100', '--json',
      'number,title,author,isDraft,reviewDecision,statusCheckRollup,mergeable,url,headRefName',
    }
    H.run(cmd, function(ok, stdout, stderr)
      local list = ok and H.decode(stdout)
      if not list then return done({ state = 'error', err = H.first_line(stderr) }) end
      done({ state = 'ok', prs = H.from_github(list, H.me.github or nil) })
    end)
  end)
end

H.fetch_ado = function(name, remote, done)
  local org = 'https://dev.azure.com/' .. remote.org
  H.with_me('ado', function()
    local cmd = {
      'az', 'repos', 'pr', 'list', '--org', org, '-p', remote.project, '-r', remote.repo,
      '--status', 'active', '--top', '100', '-o', 'json',
    }
    H.run(cmd, function(ok, stdout, stderr)
      local list = ok and H.decode(stdout)
      if not list then return done({ state = 'error', err = H.first_line(stderr) }) end
      local result = { state = 'ok', prs = H.from_ado(list, remote, H.me.ado or nil) }
      done(result)
      -- build status arrives later, one PR at a time
      for _, pr in ipairs(result.prs) do
        local policy = { 'az', 'repos', 'pr', 'policy', 'list', '--org', org, '--id', tostring(pr.id), '-o', 'json' }
        H.run(policy, function(pok, pout)
          local policies = pok and H.decode(pout)
          pr.checks = policies and H.ado_checks(policies) or 'none'
          if H.cache[name] == result then H.render() end
        end)
      end
    end)
  end)
end

--- Fetches the PRs of every project, skipping any whose fetch is still
--- running. Each project redraws when its own result arrives.
H.refresh = function()
  for _, p in ipairs(H.projects()) do
    local prev = H.cache[p.name]
    if not (prev and prev.fetching) then
      local remote = H.remote(p.path)
      if not remote then
        H.cache[p.name] = { state = 'none', at = os.time() }
      else
        -- keep showing the last result while the new one loads
        local entry = prev or { state = 'loading' }
        entry.fetching = true
        H.cache[p.name] = entry
        local fetch = remote.kind == 'github' and H.fetch_github or H.fetch_ado
        fetch(p.name, remote, function(result)
          result.at = os.time()
          H.cache[p.name] = result
          H.render()
        end)
      end
    end
  end
  H.render()
end

--- Oldest fetch time across projects, or nil when one has never been fetched.
H.oldest = function()
  local oldest
  for _, p in ipairs(H.projects()) do
    local c = H.cache[p.name]
    if not c or not c.at then return nil end
    oldest = math.min(oldest or c.at, c.at)
  end
  return oldest
end

-- Rendering -------------------------------------------------------------------

local check_icons = {
  pass = { '✓', 'HueyPrsPass' },
  fail = { '✗', 'HueyPrsFail' },
  running = { '∿', 'HueyPrsRunning' },
  loading = { '…', 'HueyPrsDim' },
  none = { ' ', nil },
}

local review_icons = {
  approved = { '●', 'HueyPrsApproved' },
  changes = { '!', 'HueyPrsChanges' },
  pending = { '◌', 'HueyPrsPending' },
  none = { ' ', nil },
}

local review_words = {
  approved = 'approved', changes = 'changes', pending = 'pending', none = '',
}

local max_title = 60

H.truncate = function(s, n)
  if vim.fn.strdisplaywidth(s) <= n then return s end
  return vim.fn.strcharpart(s, 0, n - 1) .. '…'
end

H.pad = function(s, n) return s .. string.rep(' ', n - vim.fn.strdisplaywidth(s)) end

--- Lines, highlights and rows for the current cache.
--- @return string[] lines
--- @return table[] marks `{ line, col, end_col, hl }`, 0-based
--- @return table[] rows `{ project, pr? }` by line
H.build = function()
  local list = H.projects()

  -- column widths across every project, so columns line up between sections
  local w = { id = 0, title = 0, author = 0, review = 0 }
  for _, p in ipairs(list) do
    local c = H.cache[p.name]
    for _, pr in ipairs(c and c.prs or {}) do
      w.id = math.max(w.id, #('#' .. pr.id))
      w.title = math.max(w.title, vim.fn.strdisplaywidth(H.truncate(pr.title, max_title)))
      w.author = math.max(w.author, vim.fn.strdisplaywidth(pr.author))
      w.review = math.max(w.review, #review_words[pr.review])
    end
  end

  local lines, marks, rows = {}, {}, {}
  local add = function(line, row) lines[#lines + 1] = line; rows[#lines] = row end
  local mark = function(col, end_col, hl)
    if hl then marks[#marks + 1] = { #lines - 1, col, end_col, hl } end
  end

  for _, p in ipairs(list) do
    local c = H.cache[p.name] or { state = 'loading' }
    local prs = c.prs or {}
    local note = ''
    if c.state == 'none' then
      note = '(no remote)'
    elseif c.state == 'error' then
      note = c.err
    elseif c.state == 'loading' and not c.prs then
      note = 'loading…'
    elseif #prs == 0 then
      note = '(none)'
    end
    local head = note == '' and p.name or (p.name .. '  ' .. note)
    add(head, { project = p.name })
    mark(0, #p.name, 'HueyPrsProject')
    mark(#p.name, #head, c.state == 'error' and 'HueyPrsError' or 'HueyPrsDim')

    for _, pr in ipairs(prs) do
      local check, review = check_icons[pr.checks] or check_icons.none, review_icons[pr.review]
      local parts = {
        { '  ' },
        { check[1], check[2] },
        { ' ' },
        { review[1], review[2] },
        { ' ' },
        { H.pad('#' .. pr.id, w.id), 'HueyPrsDim' },
        { '  ' },
        { H.pad(H.truncate(pr.title, max_title), w.title), pr.mine and 'HueyPrsMine' or nil },
        { '  ' },
        { H.pad(pr.author, w.author), 'HueyPrsDim' },
        { '  ' },
        { H.pad(review_words[pr.review], w.review), review[2] },
        { '  ' },
        { pr.branch, 'HueyPrsDim' },
      }
      if pr.draft then
        parts[#parts + 1] = { '  ' }
        parts[#parts + 1] = { 'draft', 'HueyPrsDim' }
      end
      if pr.conflicts then
        parts[#parts + 1] = { '  ' }
        parts[#parts + 1] = { '⚠ conflicts', 'HueyPrsFail' }
      end
      local line, spans = '', {}
      for _, part in ipairs(parts) do
        spans[#spans + 1] = { #line, #line + #part[1], part[2] }
        line = line .. part[1]
      end
      add(line, { project = p.name, pr = pr })
      for _, s in ipairs(spans) do
        mark(s[1], s[2], s[3])
      end
    end
  end
  return lines, marks, rows
end

--- Redraws the window, keeping the cursor on the same PR or project.
H.render = function()
  if not (H.is_open(H.win) and vim.api.nvim_buf_is_valid(H.buf)) then return end
  local cur = H.rows[vim.api.nvim_win_get_cursor(H.win)[1]]

  local lines, marks, rows = H.build()
  H.rows = rows
  vim.bo[H.buf].modifiable = true
  vim.api.nvim_buf_set_lines(H.buf, 0, -1, false, lines)
  vim.bo[H.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(H.buf, H.ns, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(H.buf, H.ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
  end

  local width = 40
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line) + 1)
  end
  local loading = false
  for _, c in pairs(H.cache) do
    loading = loading or c.fetching == true
  end
  local oldest = H.oldest()
  local title = ' Pull Requests '
  if loading then
    title = ' Pull Requests · loading… '
  elseif oldest then
    title = (' Pull Requests · %s '):format(os.date('%H:%M', oldest))
  end
  H.place(width, #lines, title)

  -- back to the line of the same PR, or else the same project
  if cur then
    for i, row in ipairs(rows) do
      local same = row.project == cur.project
        and ((cur.pr and row.pr and row.pr.id == cur.pr.id) or (not cur.pr and not row.pr))
      if same then return vim.api.nvim_win_set_cursor(H.win, { i, 0 }) end
    end
  end
end

--- Sizes and centers the window to fit `width` x `height`.
H.place = function(width, height, title)
  width = math.min(width, vim.o.columns - 4)
  height = math.max(math.min(height, vim.o.lines - 6), 1)
  vim.api.nvim_win_set_config(H.win, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    title = title,
  })
end

-- Actions ---------------------------------------------------------------------

H.current = function() return H.rows[vim.api.nvim_win_get_cursor(0)[1]] end

H.open_url = function()
  local row = H.current()
  if not (row and row.pr) then return end
  vim.ui.open(row.pr.url)
end

H.yank_url = function()
  local row = H.current()
  if not (row and row.pr) then return end
  vim.fn.setreg('+', row.pr.url)
  vim.fn.setreg('"', row.pr.url)
  vim.notify('prs: copied ' .. row.pr.url)
end

H.connect = function()
  local row = H.current()
  if not row then return end
  H.close()
  vim.schedule(function() projects.connect(row.project) end)
end

--- Lists the window's mappings in a float of its own, as 'mini.files' does
--- for `g?`. `q`, `<Esc>` or `g?` close it.
H.help = function()
  if H.is_open(H.help_win) then return H.close_help() end
  local maps = vim.api.nvim_buf_get_keymap(H.buf, 'n')
  table.sort(maps, function(a, b) return a.lhs:lower() < b.lhs:lower() end)
  local lhs_width = 0
  for _, m in ipairs(maps) do
    lhs_width = math.max(lhs_width, vim.fn.strdisplaywidth(m.lhs))
  end
  local lines, width = {}, 0
  for _, m in ipairs(maps) do
    local line = ' ' .. H.pad(m.lhs, lhs_width) .. '  ' .. (m.desc or '')
    lines[#lines + 1] = line
    width = math.max(width, vim.fn.strdisplaywidth(line) + 1)
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  for i, m in ipairs(maps) do
    vim.api.nvim_buf_set_extmark(buf, H.ns, i - 1, 1, { end_col = 1 + #m.lhs, hl_group = 'Special' })
  end
  local main = vim.api.nvim_win_get_config(H.win)
  H.help_win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = main.row + 1,
    col = math.max(main.col + main.width - width - 1, 0),
    width = width,
    height = #lines,
    title = ' Mappings ',
    zindex = (main.zindex or 50) + 1,
  })
  vim.wo[H.help_win].cursorline = false
  for _, lhs in ipairs({ 'q', '<Esc>', 'g?' }) do
    vim.keymap.set('n', lhs, H.close_help, { buffer = buf, nowait = true, desc = 'Close help' })
  end
  vim.api.nvim_create_autocmd('WinLeave', {
    buffer = buf,
    once = true,
    desc = 'Close the PR mappings help',
    callback = function() vim.schedule(H.close_help) end,
  })
end

H.close_help = function()
  local win = H.help_win
  H.help_win = nil
  if H.is_open(win) then vim.api.nvim_win_close(win, true) end
  if H.is_open(H.win) then vim.api.nvim_set_current_win(H.win) end
end

H.close = function()
  if H.timer then
    H.timer:stop()
    H.timer:close()
    H.timer = nil
  end
  if H.is_open(H.help_win) then vim.api.nvim_win_close(H.help_win, true) end
  H.help_win = nil
  if H.is_open(H.win) then vim.api.nvim_win_close(H.win, true) end
  H.win, H.buf = nil, nil
  pcall(vim.api.nvim_del_augroup_by_name, 'HueyPrs')
end

H.map = function(lhs, rhs, desc)
  vim.keymap.set('n', lhs, rhs, { buffer = H.buf, nowait = true, desc = desc })
end

-- Public ----------------------------------------------------------------------

H.set_hl = function()
  local links = {
    HueyPrsPass = 'DiagnosticOk',
    HueyPrsFail = 'DiagnosticError',
    HueyPrsRunning = 'DiagnosticWarn',
    HueyPrsApproved = 'DiagnosticOk',
    HueyPrsChanges = 'DiagnosticError',
    HueyPrsPending = 'DiagnosticInfo',
    HueyPrsProject = 'Title',
    HueyPrsError = 'DiagnosticError',
    HueyPrsDim = 'Comment',
  }
  for name, link in pairs(links) do
    vim.api.nvim_set_hl(0, name, { link = link, default = true })
  end
  vim.api.nvim_set_hl(0, 'HueyPrsMine', { bold = true, default = true })
end

--- Opens the PR window, or closes it when it is already open. Shows what was
--- fetched before at once and fetches again when that is over two minutes old.
Prs.open = function()
  if H.is_open(H.win) then return H.close() end
  H.set_hl()

  H.buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(H.buf, 'huey://prs')
  vim.bo[H.buf].bufhidden = 'wipe'
  vim.bo[H.buf].filetype = 'hueyprs'
  H.win = vim.api.nvim_open_win(H.buf, true, {
    relative = 'editor', row = 1, col = 1, width = 40, height = 1, title = ' Pull Requests ',
  })
  vim.wo[H.win].winfixbuf = true
  vim.wo[H.win][0].wrap = false
  vim.wo[H.win][0].number = false
  vim.wo[H.win][0].relativenumber = false
  vim.wo[H.win][0].signcolumn = 'no'
  vim.wo[H.win][0].cursorline = true

  H.map('<CR>', H.open_url, 'Open PR in browser')
  H.map('gx', H.open_url, 'Open PR in browser')
  H.map('y', H.yank_url, 'Copy PR URL')
  H.map('o', H.connect, 'Connect to project')
  H.map('R', H.refresh, 'Refresh')
  H.map('g?', H.help, 'Show mappings')
  H.map('q', H.close, 'Close')
  H.map('<Esc>', H.close, 'Close')

  local group = vim.api.nvim_create_augroup('HueyPrs', { clear = true })
  vim.api.nvim_create_autocmd('WinLeave', {
    group = group,
    buffer = H.buf,
    desc = 'Close the PR window',
    callback = function()
      vim.schedule(function()
        local cur = vim.api.nvim_get_current_win()
        if cur ~= H.win and cur ~= H.help_win then H.close() end
      end)
    end,
  })
  vim.api.nvim_create_autocmd('VimResized', { group = group, callback = H.render })

  H.rows = {}
  H.render()
  vim.api.nvim_win_set_cursor(H.win, { 1, 0 })

  local oldest = H.oldest()
  local age_ms = oldest and (os.time() - oldest) * 1000 or math.huge
  if age_ms >= refresh_ms then H.refresh() end
  local first = math.max(refresh_ms - math.min(age_ms, refresh_ms), 0)
  H.timer = assert(vim.uv.new_timer())
  H.timer:start(first == 0 and refresh_ms or first, refresh_ms, vim.schedule_wrap(H.refresh))
end

--- Creates `:HueyPrs`, which opens the list.
Prs.setup = function()
  vim.api.nvim_create_user_command(
    'HueyPrs',
    function() Prs.open() end,
    { desc = 'Open pull requests of every project' }
  )
end

Prs.H = H

return Prs
