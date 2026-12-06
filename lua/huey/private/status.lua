-- Agent states, their icons and highlights, and text helpers shared by
-- 'huey.term', 'huey.projects' and 'huey.explorer'.
local Status = {}

--- States from most to least urgent.
Status.states = { 'blocked', 'error', 'working', 'done', 'idle' }

--- Highlight group for each state, shared by the agent lists.
Status.hl = {
  blocked = 'DiagnosticWarn',
  error = 'DiagnosticError',
  working = 'DiagnosticInfo',
  done = 'DiagnosticOk',
  idle = 'Comment',
}

--- Icons for each state, shared by the tabline and the agent lists.
local moons = { '○', '◔', '◑', '◕', '●' }

--- @param state string
--- @param progress integer?
--- @return string?
Status.icon = function(state, progress)
  if state == 'working' then
    if not progress then return '∿' end
    -- stops at three quarters, so a full moon always means done
    local idx = math.max(0, math.min(3, math.floor(progress / 25 + 0.5)))
    return moons[idx + 1]
  end
  if state == 'blocked' then return '⏸' end
  if state == 'done' then return '●' end
  if state == 'error' then return '⊘' end
  if state == 'idle' then return '·' end
end

--- @param secs integer
--- @return string
Status.ago = function(secs)
  secs = math.max(0, secs)
  if secs < 60 then return secs .. 's' end
  if secs < 3600 then return math.floor(secs / 60) .. 'm' end
  if secs < 86400 then return math.floor(secs / 3600) .. 'h' end
  return math.floor(secs / 86400) .. 'd'
end

--- Cuts `s` to `width` display cells.
--- @param s string
--- @param width integer
--- @return string
Status.fit = function(s, width)
  if width <= 0 then return '' end
  if vim.api.nvim_strwidth(s) <= width then return s end
  local out = vim.fn.strcharpart(s, 0, width - 1)
  while vim.api.nvim_strwidth(out) > width - 1 do
    out = vim.fn.strcharpart(out, 0, vim.fn.strchars(out) - 1)
  end
  return out .. '…'
end

--- @param s string
--- @param width integer
--- @return string
Status.pad = function(s, width)
  s = Status.fit(s, width)
  return s .. string.rep(' ', width - vim.api.nvim_strwidth(s))
end

--- The state, with why it is blocked or how far along it is, e.g.
--- `blocked(permission)` or `working 40%`.
--- @param agent { state: string, kind: string?, progress: integer? }
--- @return string
Status.state = function(agent)
  local state = agent.state .. (agent.kind and ('(' .. agent.kind .. ')') or '')
  if agent.state == 'working' and agent.progress then
    state = state .. ' ' .. agent.progress .. '%'
  end
  return state
end

return Status
