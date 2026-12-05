local helpers = dofile('tests/helpers.lua')

local child = helpers.new_child_neovim()
local eq = helpers.expect.equality
local new_set = MiniTest.new_set

--- Loads the module in the child with two projects and `H.run` stubbed to
--- answer from `_G.replies`, keyed by the command's first three words. No
--- real `gh` or `az` runs.
local setup_prs = function()
  child.lua([[
    Prs = require('huey.prs')
    local H = Prs.H
    H.projects = function()
      return { { name = 'gh', path = '/gh' }, { name = 'ado', path = '/ado' }, { name = 'bare', path = '/bare' } }
    end
    H.remotes = {
      ['/gh'] = { kind = 'github', repo = 'me/repo' },
      ['/ado'] = { kind = 'ado', org = 'Org', project = 'My Proj', repo = 'api' },
      ['/bare'] = false,
    }
    _G.replies = {}
    _G.calls = {}
    H.run = function(cmd, cb)
      local key = table.concat({ cmd[1], cmd[2], cmd[3] }, ' ')
      if cmd[4] == 'list' then key = key .. ' list' end
      table.insert(_G.calls, key)
      local r = _G.replies[key] or { false, '', key .. ': no reply' }
      vim.schedule(function() cb(r[1], r[2], r[3]) end)
    end
  ]])
end

local T = new_set({
  hooks = {
    pre_case = function()
      child.setup()
      setup_prs()
    end,
    post_once = child.stop,
  },
})

T['parse_remote()'] = new_set()

T['parse_remote()']['reads GitHub https and ssh remotes'] = function()
  eq(child.lua_get([[Prs.H.parse_remote('https://github.com/pfesenmeier/nvim')]]), { kind = 'github', repo = 'pfesenmeier/nvim' })
  eq(child.lua_get([[Prs.H.parse_remote('git@github.com:pfesenmeier/nvim.git\n')]]), { kind = 'github', repo = 'pfesenmeier/nvim' })
end

T['parse_remote()']['reads Azure DevOps remotes and decodes the project'] = function()
  local want = { kind = 'ado', org = 'HatWorld', project = 'Lids Portfolio', repo = 'laser-azure-dev' }
  eq(child.lua_get([[Prs.H.parse_remote('https://HatWorld@dev.azure.com/HatWorld/Lids%20Portfolio/_git/laser-azure-dev')]]), want)
  eq(child.lua_get([[Prs.H.parse_remote('git@ssh.dev.azure.com:v3/HatWorld/Lids%20Portfolio/laser-azure-dev')]]), want)
  eq(child.lua_get([[Prs.H.parse_remote('https://HatWorld.visualstudio.com/Lids%20Portfolio/_git/laser-azure-dev')]]), want)
end

T['parse_remote()']['is false for other hosts'] = function()
  eq(child.lua_get([[Prs.H.parse_remote('https://gitlab.com/a/b')]]), false)
  eq(child.lua_get([[Prs.H.parse_remote('')]]), false)
end

T['normalize'] = new_set()

T['normalize']['GitHub keeps only your own drafts and rolls up checks'] = function()
  local prs = child.lua_get([[Prs.H.from_github({
    { number = 1, title = 'draft', isDraft = true, author = { login = 'them' } },
    { number = 4, title = 'my draft', isDraft = true, author = { login = 'me' } },
    { number = 2, title = 'ok', isDraft = false, author = { login = 'me' }, headRefName = 'b',
      url = 'u', reviewDecision = 'APPROVED', mergeable = 'MERGEABLE',
      statusCheckRollup = { { status = 'COMPLETED', conclusion = 'SUCCESS' } } },
    { number = 3, title = 'bad', isDraft = false, author = { login = 'them' }, headRefName = 'c',
      url = 'v', reviewDecision = 'CHANGES_REQUESTED', mergeable = 'CONFLICTING',
      statusCheckRollup = { { status = 'IN_PROGRESS' }, { state = 'FAILURE' } } },
  }, 'me')]])
  eq(#prs, 3)
  eq({ prs[1].id, prs[1].mine, prs[1].draft }, { 4, true, true })
  eq({ prs[2].id, prs[2].checks, prs[2].review, prs[2].mine, prs[2].conflicts, prs[2].draft }, { 2, 'pass', 'approved', true, false, false })
  eq({ prs[3].id, prs[3].checks, prs[3].review, prs[3].mine, prs[3].conflicts }, { 3, 'fail', 'changes', false, true })
end

T['normalize']['GitHub checks'] = function()
  eq(child.lua_get([[Prs.H.gh_checks({})]]), 'none')
  eq(child.lua_get([[Prs.H.gh_checks({ { status = 'QUEUED' }, { status = 'COMPLETED', conclusion = 'SUCCESS' } })]]), 'running')
  eq(child.lua_get([[Prs.H.gh_checks({ { state = 'PENDING' } })]]), 'running')
  eq(child.lua_get([[Prs.H.gh_checks({ { status = 'COMPLETED', conclusion = 'TIMED_OUT' } })]]), 'fail')
end

T['normalize']['Azure DevOps review votes'] = function()
  eq(child.lua_get([[Prs.H.ado_review({})]]), 'none')
  eq(child.lua_get([[Prs.H.ado_review({ { vote = 10 }, { vote = -5 } })]]), 'changes')
  -- one approval is not enough while a required reviewer has not voted
  eq(child.lua_get([[Prs.H.ado_review({ { vote = 0, isRequired = true }, { vote = 10 } })]]), 'pending')
  eq(child.lua_get([[Prs.H.ado_review({ { vote = 10, isRequired = true }, { vote = 5 } })]]), 'approved')
  eq(child.lua_get([[Prs.H.ado_review({ { vote = 0 } })]]), 'pending')
end

T['normalize']['Azure DevOps keeps only your own drafts and builds URLs'] = function()
  local prs = child.lua_get([[Prs.H.from_ado({
    { pullRequestId = 7, title = 'draft', isDraft = true },
    { pullRequestId = 9, title = 'my draft', isDraft = true,
      createdBy = { displayName = 'Me Person', uniqueName = 'me@corp.com' } },
    { pullRequestId = 8, title = 'ok', isDraft = false, mergeStatus = 'conflicts',
      sourceRefName = 'refs/heads/feat/x', reviewers = {},
      createdBy = { displayName = 'Me Person', uniqueName = 'Me@Corp.com' } },
  }, { org = 'Org', project = 'My Proj', repo = 'api' }, 'me@corp.com')]])
  eq(#prs, 2)
  eq({ prs[1].id, prs[1].mine, prs[1].draft }, { 9, true, true })
  table.remove(prs, 1)
  eq(prs[1].url, 'https://dev.azure.com/Org/My%20Proj/_git/api/pullrequest/8')
  eq({ prs[1].branch, prs[1].author, prs[1].mine, prs[1].conflicts }, { 'feat/x', 'Me Person', true, true })
end

T['normalize']['Azure DevOps checks count only build and status policies'] = function()
  local policy = function(kind, status)
    return ([[{ status = '%s', configuration = { isEnabled = true, type = { displayName = '%s' } } }]]):format(status, kind)
  end
  local checks = function(...)
    return child.lua_get('Prs.H.ado_checks({ ' .. table.concat({ ... }, ', ') .. ' })')
  end
  eq(checks(policy('Minimum number of reviewers', 'rejected')), 'none')
  eq(checks(policy('Build', 'approved'), policy('Status', 'approved')), 'pass')
  eq(checks(policy('Build', 'approved'), policy('Build', 'queued')), 'running')
  eq(checks(policy('Build', 'running'), policy('Build', 'rejected')), 'fail')
  eq(checks(policy('Build', 'notApplicable')), 'none')
end

T['window'] = new_set()

local gh_reply = vim.json.encode({
  { number = 5, title = 'Add thing', isDraft = false, author = { login = 'me' }, headRefName = 'thing',
    url = 'https://github.com/me/repo/pull/5', reviewDecision = 'REVIEW_REQUIRED', mergeable = 'MERGEABLE',
    statusCheckRollup = { { status = 'COMPLETED', conclusion = 'SUCCESS' } } },
})

local ado_reply = vim.json.encode({
  { pullRequestId = 42, title = 'Fix it', isDraft = false, mergeStatus = 'succeeded',
    sourceRefName = 'refs/heads/fix', reviewers = { { vote = 10, isRequired = true } },
    createdBy = { displayName = 'Someone', uniqueName = 'someone@corp.com' } },
})

local policy_reply = vim.json.encode({
  { status = 'rejected', configuration = { isEnabled = true, type = { displayName = 'Build' } } },
})

local open_with_replies = function()
  child.lua(
    [[
    local gh, ado, policy = ...
    _G.replies = {
      ['gh api user'] = { true, 'me\n', '' },
      ['gh pr list'] = { true, gh, '' },
      ['az account show'] = { true, 'me@corp.com\n', '' },
      ['az repos pr list'] = { true, ado, '' },
      -- `az repos pr policy list`
      ['az repos pr'] = { true, policy, '' },
    }
    Prs.open()
  ]],
    { gh_reply, ado_reply, policy_reply }
  )
  -- every fetch has landed once the ADO PR has its build status
  child.wait_for([[(vim.api.nvim_buf_get_lines(Prs.H.buf, 3, 4, false)[1] or ''):find('✗') ~= nil]])
end

T['window']['lists every project with its PRs'] = function()
  open_with_replies()
  local lines = child.lua_get('vim.api.nvim_buf_get_lines(Prs.H.buf, 0, -1, false)')
  eq(#lines, 5)
  eq(lines[1], 'gh')
  -- columns line up across projects, so they pad to the widest entry
  eq(lines[2], '  ✓ ◌ #5   Add thing  me       pending   thing')
  eq(lines[3], 'ado')
  eq(lines[4], '  ✗ ● #42  Fix it     Someone  approved  fix')
  eq(lines[5], 'bare  (no remote)')
end

T['window']['shows the error of a failed fetch'] = function()
  child.lua([[
    _G.replies = { ['gh pr list'] = { false, '', '\nTo get started with GitHub CLI, please run:  gh auth login\nmore' } }
    Prs.open()
  ]])
  child.wait_for([[vim.api.nvim_buf_get_lines(Prs.H.buf, 0, 1, false)[1]:find('auth') ~= nil]])
  eq(child.lua_get('vim.api.nvim_buf_get_lines(Prs.H.buf, 0, 1, false)[1]'), 'gh  To get started with GitHub CLI, please run:  gh auth login')
end

T['window']['keeps the cursor on the same PR across a refresh'] = function()
  open_with_replies()
  child.api.nvim_win_set_cursor(0, { 4, 0 })
  -- the GitHub project now has two PRs, which pushes the ADO PR down a line
  child.lua(
    [[
    local list = vim.json.decode(...)
    table.insert(list, vim.deepcopy(list[1]))
    list[2].number = 6
    _G.replies['gh pr list'] = { true, vim.json.encode(list), '' }
    Prs.H.refresh()
  ]],
    { gh_reply }
  )
  child.wait_for('#vim.api.nvim_buf_get_lines(Prs.H.buf, 0, -1, false) == 6')
  eq(child.api.nvim_win_get_cursor(0)[1], 5)
end

T['window']['g? lists the mappings and closes again'] = function()
  open_with_replies()
  child.type_keys('g?')
  local lines = child.get_lines()
  helpers.expect.contains(lines, ' R      Refresh')
  helpers.expect.contains(lines, ' g?     Show mappings')
  eq(child.lua_get('vim.api.nvim_get_current_win() == Prs.H.help_win'), true)
  child.type_keys('q')
  eq(child.lua_get('Prs.H.help_win'), vim.NIL)
  eq(child.lua_get('vim.api.nvim_get_current_win() == Prs.H.win'), true)
end

T['window']['q closes it and stops the timer'] = function()
  open_with_replies()
  child.type_keys('q')
  eq(child.lua_get('Prs.H.win'), vim.NIL)
  eq(child.lua_get('Prs.H.timer'), vim.NIL)
end

T['window']['opening again soon reuses what was fetched'] = function()
  open_with_replies()
  child.type_keys('q')
  child.lua('_G.calls = {}')
  child.lua('Prs.open()')
  eq(child.lua_get('_G.calls'), {})
  eq(child.lua_get('#vim.api.nvim_buf_get_lines(Prs.H.buf, 0, -1, false)'), 5)
end

return T
