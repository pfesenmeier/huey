--- *huey.agents* Start, list and stop agents in any workspace
---
--- MIT License Copyright (c) 2026 Paul Fesenmeier
---
--- ==============================================================================
---
--- Features:
---
--- - Starts an agent in a new terminal of any workspace's server, starting the
---   server if needed, without changing what that server shows. The agent is
---   whatever `agent_cmd` runs.
---
--- - Lists the agents in every running server with the state each reports
---   through OSC 7501 (see |HueyTerm-protocol|). Every server is asked at once,
---   and, for polling, without blocking.
---
--- - Shows an agent's terminal and moves the UI to its server. Stops an agent
---   by deleting its terminal.
---
--- |huey.explorer| is built on this.
---
--- # Concepts ~
---
--- - Agent: a terminal buffer in a project server that reports a status
---   through |huey.term|, or reported one before, or that |HueyAgents.add()|
---   started and is still running. Runs of the nvim-run skill report a status
---   too, but are no agents.
--- - One kind of agent at a time: every agent is started with `agent_cmd`. Any
---   program works, and one that reports through OSC 7501 shows a state.
---
--- # Dependencies ~
---
--- - |huey.projects|, for the servers agents run in. Set it up first with
---   |HueyProjects.setup()|.
--- - |huey.term| in each server, for agent states. Without it only the agents
---   |HueyAgents.add()| started are listed, with no state.
---
--- # Setup ~
---
--- This module works without setup, with the default `config`. Call
--- `require('huey.agents').setup({})` (replace `{}` with your `config` table)
--- to change it. Setup also creates the global Lua table `HueyAgents`, for
--- use with `:lua HueyAgents.*`.
---
--- See |HueyAgents.config| for `config` structure and default values.
---
--- It creates no commands and no mappings.
---
--- # Limitations ~
---
--- - Not supported on Windows, where agent statuses can't reach nvim.
---@tag HueyAgents

local projects = require('huey.projects')

local HueyAgents = {}
local H = {}

--- Module setup
---
---@param config table|nil Module config table. See |HueyAgents.config|.
---
---@usage >lua
---   require('huey.agents').setup() -- use default config
---   -- OR
---   require('huey.agents').setup({}) -- replace {} with your config table
--- <
HueyAgents.setup = function(config)
  _G.HueyAgents = HueyAgents
  HueyAgents.config = vim.tbl_extend('force', H.default_config, config or {})
end

--- Module config
---
--- Default values:
---@eval return MiniDoc.afterlines_to_code(MiniDoc.current.eval_section)
---
--- # Options ~
---
--- `agent_cmd` - the agent |HueyAgents.add()| starts in a new terminal. A
--- command list, to which the prompt is appended as the last argument, or a
--- function that takes the prompt and returns the command list, for an agent
--- that takes it after a flag. Examples: >lua
---   -- Codex: the prompt is its last argument
---   require('huey.agents').setup({ agent_cmd = { 'codex' } })
---
---   -- OpenCode: the prompt goes after a flag
---   require('huey.agents').setup({
---     agent_cmd = function(prompt) return { 'opencode', '--prompt', prompt } end,
---   })
--- <
--- It is read in the nvim that starts the agent, so the UI's config is the one
--- that counts.
HueyAgents.config = {
  -- The agent: a command the prompt is appended to, or a function from the
  -- prompt to a command
  agent_cmd = { 'claude' },
}
--minidoc_afterlines_end

---@class huey.Agent
---@field project string
---@field workspace string
---@field bufnr integer terminal buffer in that workspace's server
---@field icon string
---@field text string what it says it is working on, else its prompt
---@field prompt string? what |HueyAgents.add()| started it with
---@field app string? who reports its status, e.g. `claude-code`
---@field state string? idle | working | done | blocked | error; nil before
---   its first status or once it clears it
---@field kind string? permission | question | auth, when blocked
---@field progress integer? 0-100, when working
---@field msg string? why it is blocked
---@field started integer? epoch seconds of its first status
---@field changed integer? epoch seconds its state last changed

--- Agents in every running server of project `project`, or of every project
--- when `project` is nil, in |HueyProjects.servers()| order. Every server is
--- asked at once, and one that does not answer within 2 seconds is left out.
---
--- With `on_done`, returns at once and passes the agents to it later, for
--- polling in the background. Without, waits and returns them.
---@param project string?
---@param on_done fun(agents: huey.Agent[])?
---@return huey.Agent[]?
HueyAgents.list = function(project, on_done)
  local servers = vim.tbl_filter(function(s) return not project or s.project == project end, projects.servers())
  local results, pending, out = {}, #servers, nil
  local finish = function()
    out = {}
    for i, s in ipairs(servers) do
      H.add_rows(out, s.project, s.workspace, results[i] or {})
    end
    if on_done then on_done(out) end
  end

  if pending == 0 then
    if on_done then return vim.schedule(finish) end
    finish()
    return out
  end
  for i, s in ipairs(servers) do
    projects.run(s.project, s.workspace, H.code_list, {}, function(res)
      results[i] = res
      pending = pending - 1
      if pending == 0 then finish() end
    end)
  end
  if on_done then return end
  -- every server answers or gives up within 2 seconds
  vim.wait(3000, function() return out ~= nil end, 10)
  return out or {}
end

--- Starts the agent (`agent_cmd` of |HueyAgents.config| with `prompt`) in a
--- new terminal of the server of workspace `ws` of project `project`,
--- starting the server if needed. The server's windows stay as they are.
---@param project string
---@param ws string
---@param prompt string
---@return integer? bufnr of the terminal in that server
HueyAgents.add = function(project, ws, prompt)
  local cmd, err = H.agent_cmd(prompt)
  if not cmd then return H.notify(err, 'ERROR') end
  if not projects.ensure(project, ws) then return end
  local buf = projects.run(project, ws, H.code_start, { cmd, prompt })
  if not buf then H.notify(('failed to start an agent in %s'):format(projects.label(project, ws)), 'ERROR') end
  return buf
end

--- Deletes terminal `bufnr` in the server of workspace `ws` of project
--- `project`, which stops the agent in it.
---@param project string
---@param ws string
---@param bufnr integer
---@return boolean? true when the terminal is gone
HueyAgents.remove = function(project, ws, bufnr)
  local ok = projects.run(project, ws, H.code_remove, { bufnr })
  if not ok then H.notify(('failed to stop an agent in %s'):format(projects.label(project, ws)), 'ERROR') end
  return ok
end

--- Shows terminal `bufnr` in the server of workspace `ws` of project
--- `project`, then moves the UI there when it is another server.
---@param project string
---@param ws string
---@param bufnr integer
HueyAgents.open = function(project, ws, bufnr)
  projects.run(project, ws, 'vim.cmd.buffer(...)', { bufnr })
  projects.connect(project, ws)
end

-- Helper data ================================================================

H.default_config = vim.deepcopy(HueyAgents.config)

-- Lua run inside a server. Each gets its arguments as `...`.

-- Terminals with a status icon (see |huey.term|), plus running ones that
-- reported a status before but have none now, and running ones
-- `HueyAgents.add()` started that have not reported yet. Runs of the
-- nvim-run skill report a status too, but they are no agents.
H.code_list = [[
  local term = rawget(_G, 'HueyTerm')
  local out = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buftype == 'terminal' and not vim.b[b].nvim_run then
      local prompt = vim.b[b].huey_prompt
      local running = vim.fn.jobwait({ vim.bo[b].channel }, 0)[1] == -1
      local icon = term and (term.get_icon(b) or (term.is_agent(b) and '·'))
        or (prompt and running and '·')
      if icon then
        out[#out + 1] = {
          bufnr = b,
          name = vim.api.nvim_buf_get_name(b),
          icon = icon,
          title = vim.b[b].term_title,
          prompt = prompt,
          program = vim.b[b].huey_program,
          status = term and term.get_status(b),
        }
      end
    end
  end
  return out
]]

-- Starts `cmd` in a new terminal buffer without showing it. The prompt is kept
-- so the agent can be listed before it reports a status.
H.code_start = [[
  local cmd, prompt = ...
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_call(buf, function() vim.fn.jobstart(cmd, { term = true }) end)
  vim.b[buf].huey_prompt = prompt
  -- a terminal title that is only this says nothing
  vim.b[buf].huey_program = vim.fs.basename(cmd[1])
  return buf
]]

-- Neovim quietly keeps a buffer that is in the last regular window while a
-- float is focused, as when the explorer is open, so every window moves off it
-- first.
H.code_remove = [[
  local buf = ...
  if not vim.api.nvim_buf_is_valid(buf) then return true end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local alt = vim.api.nvim_win_call(win, function() return vim.fn.bufnr('#') end)
    if alt <= 0 or alt == buf or vim.fn.buflisted(alt) == 0 then alt = vim.api.nvim_create_buf(true, false) end
    vim.api.nvim_win_set_buf(win, alt)
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  return not vim.api.nvim_buf_is_valid(buf)
]]

-- Helper functionality =======================================================

-- The command that starts the agent with `prompt`, or nil and why not
H.agent_cmd = function(prompt)
  local spec = HueyAgents.config.agent_cmd
  if type(spec) == 'function' then
    local ok, cmd = pcall(spec, prompt)
    if not ok then return nil, 'agent_cmd failed: ' .. cmd end
    if type(cmd) ~= 'table' or #cmd == 0 then return nil, 'agent_cmd returned no command' end
    return cmd
  end
  if type(spec) ~= 'table' or #spec == 0 then
    return nil, "agent_cmd is not set: set it in require('huey.agents').setup()"
  end
  return vim.list_extend(vim.deepcopy(spec), { prompt })
end

-- What an agent says it is working on, or nil when it says nothing useful:
-- the `title` of its status, else its terminal title. A title that leads with
-- a state glyph, as Claude Code's do, has the glyph dropped, since it repeats
-- the status icon. A title that is only the program's name says nothing.
H.summary = function(b)
  local status = b.status or {}
  if status.title and vim.trim(status.title) ~= '' then return vim.trim(status.title) end
  local title = b.title
  if not title or title:match('^term://') then return nil end
  title = vim.trim((title:gsub('^[\128-\255]+%s+', '')))
  for _, n in pairs({ '', 'Claude Code', b.program, status.app }) do
    if title:lower() == n:lower() then return nil end
  end
  return title
end

-- Appends the agents `H.code_list` found in a server to `out`
H.add_rows = function(out, project, ws, agents)
  for _, b in ipairs(agents) do
    local status = b.status or {}
    out[#out + 1] = {
      project = project,
      workspace = ws,
      bufnr = b.bufnr,
      icon = b.icon,
      text = H.summary(b) or b.prompt or vim.fn.fnamemodify(b.name, ':~'),
      prompt = b.prompt,
      app = status.app,
      state = status.state,
      kind = status.kind,
      progress = status.progress,
      msg = status.msg,
      started = status.started,
      changed = status.changed,
    }
  end
  return out
end

H.notify = function(msg, level) vim.notify('agents: ' .. msg, vim.log.levels[level or 'INFO']) end

return HueyAgents
