-- Every agent in every server of 'huey.projects', read for 'huey.explorer':
-- its panes and its statusline count share one read and one poll. Internal:
-- no setup, no global, no docs of its own.
--
-- A read asks every server at once (see |HueyAgents.list()|) and indexes the
-- answers into a census: `Census.index()` builds one, pure. `Census.read()`
-- reads now and waits; `Census.watch()` has the census re-read in the
-- background and passes each new one on. However many watch, one timer polls
-- and one read is ever in flight; a background read that a newer read
-- overtook is dropped.
local projects = require('huey.projects')
local agents = require('huey.agents')

local Census = {}
local H = {}

--- What the agents look like, as of one read. `running` holds the labels
--- (see |HueyProjects.label()|) of the servers that answered, and
--- `running_projects` their project names. Agents are indexed by their
--- server's label and by project. `current` is the workspace this nvim is in.
--- @class huey.Census
--- @field agents huey.Agent[]
--- @field by_label table<string, huey.Agent[]>
--- @field by_project table<string, huey.Agent[]>
--- @field running table<string, true>
--- @field running_projects table<string, true>
--- @field current { name: string, index: integer, label: string }?

--- Builds a census from a read of `servers`: the agents `list` found and the
--- addresses that `answered`, with `current` as |HueyProjects.current()|
--- gives it.
--- @param servers { project: string, addr: string, label: string }[]
--- @param list huey.Agent[]
--- @param answered table<string, true>?
--- @param current { name: string, index: integer, workspace: string? }?
--- @return huey.Census
Census.index = function(servers, list, answered, current)
  answered = answered or {}
  local c = {
    agents = list,
    by_label = {},
    by_project = {},
    running = {},
    running_projects = {},
  }
  for _, s in ipairs(servers) do
    if answered[s.addr] then
      c.running[s.label] = true
      c.running_projects[s.project] = true
    end
  end
  for _, g in ipairs(list) do
    local label = g.server.label or g.server.addr
    c.by_label[label] = c.by_label[label] or {}
    table.insert(c.by_label[label], g)
    local project = g.server.project
    if project then
      c.by_project[project] = c.by_project[project] or {}
      table.insert(c.by_project[project], g)
    end
  end
  if current then
    c.current = {
      name = current.name,
      index = current.index,
      label = projects.label(current.name, current.workspace),
    }
  end
  return c
end

--- Agents of `project` in census `c`, only those in `workspace` when given,
--- or of every project when `project` is nil.
--- @param c huey.Census
--- @param project string?
--- @param workspace string?
--- @return huey.Agent[]
Census.agents_in = function(c, project, workspace)
  if not project then return c.agents end
  if not workspace then return c.by_project[project] or {} end
  return c.by_label[projects.label(project, workspace)] or {}
end

--- Reads every server now and waits for the answers. For what was just
--- done; it overtakes a background read in flight. Watchers are not told.
--- @return huey.Census
Census.read = function()
  H.reads = H.reads + 1
  local servers = H.servers()
  local list, answered = agents.list(nil, servers)
  H.last = Census.index(servers, list or {}, answered, projects.current())
  return H.last
end

--- The census of the last read, nil before any.
--- @return huey.Census?
Census.last = function() return H.last end

--- Re-reads in the background every `ms` (or faster, while another watcher
--- asks for that), and passes each census to `on_read`, on the main loop.
--- With `now`, the first read starts at once. Returns a function that stops
--- watching; the poll stops with the last watcher.
--- @param ms integer
--- @param on_read fun(census: huey.Census)
--- @param now boolean?
--- @return fun()
Census.watch = function(ms, on_read, now)
  local w = { ms = ms, on_read = on_read }
  H.watchers[w] = true
  H.arm(now and 0 or nil)
  return function()
    if not H.watchers[w] then return end
    H.watchers[w] = nil
    H.arm()
  end
end

--- Starts a background read, as the poll does, unless one is in flight.
Census.poll = function()
  if H.reading then return end
  H.reading = true
  H.reads = H.reads + 1
  local read = H.reads
  local servers = H.servers()
  agents.list(function(list, answered)
    H.reading = false
    -- overtaken by a newer read
    if read ~= H.reads then return end
    H.last = Census.index(servers, list, answered, projects.current())
    for w in pairs(H.watchers) do
      w.on_read(H.last)
    end
  end, servers)
end

-- Helpers --------------------------------------------------------------------

H.last = nil
H.watchers = {}
H.timer = nil

-- True while a background read waits on the servers, so a slow one never
-- stacks up reads. Each read bumps `H.reads`.
H.reading = false
H.reads = 0

-- The servers to look for agents in: those of |huey.projects|, which name the
-- project and workspace each agent is in, whatever `servers` of
-- |HueyAgents.config| says. Not probed: the read itself says which answer.
H.servers = function() return projects.servers({ probe = false }) end

-- Polls at the fastest interval any watcher asks for, first after `first` ms
-- (that interval when nil), or stops polling when none watch
H.arm = function(first)
  local every
  for w in pairs(H.watchers) do
    every = math.min(every or w.ms, w.ms)
  end
  if not every then
    if H.timer and not H.timer:is_closing() then H.timer:close() end
    H.timer = nil
    return
  end
  H.timer = H.timer or assert(vim.uv.new_timer())
  H.timer:stop()
  H.timer:start(first or every, every, vim.schedule_wrap(Census.poll))
end

return Census
