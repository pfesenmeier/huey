-- Runs inside the user's nvim (loaded with `dofile` over RPC by `nvim-run`).
-- Starts a command in a new terminal buffer (not opened in any window, focus is
-- left alone), and copies its raw output to a log file the client streams back.
--
-- The client owns the run: when it goes away (finished, interrupted, killed)
-- the job is stopped, so nothing outlives the Bash call that started it.

local api, fn, uv = vim.api, vim.fn, vim.uv

local H = {}

--- The terminal buffer whose job is one of `pids` (the client's ancestors).
--- Same lookup as nvim-state's `own_terminal`.
H.own_terminal = function(pids)
  local set = {}
  for _, p in ipairs(pids or {}) do
    set[tonumber(p)] = true
  end
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if vim.bo[buf].buftype == 'terminal' then
      local ok, pid = pcall(fn.jobpid, vim.b[buf].terminal_job_id)
      if ok and set[pid] then return buf end
    end
  end
end

H.is_running = function(buf)
  local chan = api.nvim_buf_is_valid(buf) and vim.b[buf].terminal_job_id
  return chan and fn.jobwait({ chan }, 0)[1] == -1 or false
end

--- Shows the run's status in the tabline, when the huey terminal module is set
--- up. By buffer rather than pid, since the exit is reported after the job is gone.
H.report = function(buf, record)
  if not (_G.HueyTerm and _G.HueyTerm.report_buf) then return end
  record.app = 'nvim-run'
  pcall(_G.HueyTerm.report_buf, buf, record)
end

--- Writes the exit code next to the log. Written then renamed, so the client
--- never reads a half-written file.
H.write_exit = function(log, code)
  local tmp = log .. '.exit.tmp'
  local fd = uv.fs_open(tmp, 'w', 420)
  if not fd then return end
  uv.fs_write(fd, tostring(code))
  uv.fs_close(fd)
  uv.fs_rename(tmp, log .. '.exit')
end

--- Shows `buf` in place of `prev` in any window showing the previous run, so
--- a user watching runs keeps watching. Otherwise it is not shown at all, and
--- the current window is never changed.
--- @return integer[] wins the windows switched over
H.show = function(prev, buf)
  local wins = prev and api.nvim_buf_is_valid(prev) and fn.win_findbuf(prev) or {}
  for _, w in ipairs(wins) do
    api.nvim_win_set_buf(w, buf)
  end
  return wins
end

--- Closes a finished run buffer. One shown in a window is kept while the
--- user reads it, and goes once it is no longer shown.
H.close = function(buf)
  if not api.nvim_buf_is_valid(buf) then return end
  if #fn.win_findbuf(buf) > 0 then
    vim.bo[buf].bufhidden = 'wipe'
  else
    pcall(api.nvim_buf_delete, buf, { force = true })
  end
end

--- Keeps windows showing `buf` scrolled to its end as output arrives. A
--- terminal window only does that by itself while it is the current window.
--- The current window is left alone, so the user can scroll back in it.
H.follow = function(buf)
  local pending = false
  api.nvim_buf_attach(buf, false, {
    on_lines = function()
      if pending then return end
      pending = true
      vim.schedule(function()
        pending = false
        if not api.nvim_buf_is_valid(buf) then return end
        local last = api.nvim_buf_line_count(buf)
        local cur = api.nvim_get_current_win()
        for _, w in ipairs(fn.win_findbuf(buf)) do
          if w ~= cur then pcall(api.nvim_win_set_cursor, w, { last, 0 }) end
        end
      end)
    end,
  })
end

--- @class nvim_run.StartOpts
--- @field argv string[]
--- @field cwd string
--- @field env table<string, string>
--- @field pids integer[] the client and its ancestors
--- @field client_pid integer
--- @field log string file the raw output is appended to

--- @param o nvim_run.StartOpts
--- @return table `{ buf }` on success, `{ fallback = why }` when the client
---   should run the command itself, `{ failed = why }` when it can't run at all
H.start = function(o)
  local own = H.own_terminal(o.pids)
  if not own then return { fallback = 'Claude terminal not found in nvim' } end

  local prev = vim.b[own].nvim_run_buf
  local buf = api.nvim_create_buf(true, false)
  -- shown before the job starts, so the pty gets the window's size
  local wins = H.show(prev, buf)
  H.follow(buf)

  local log = assert(uv.fs_open(o.log, 'a', 420))
  local timer = uv.new_timer()

  local ok, job = pcall(api.nvim_buf_call, buf, function()
    return fn.jobstart(o.argv, {
      term = true,
      cwd = o.cwd,
      env = o.env,
      clear_env = true,
      on_stdout = function(_, data)
        -- `data` is the chunk split on newlines; joining restores it
        uv.fs_write(log, table.concat(data, '\n'))
      end,
      on_exit = function(_, code)
        timer:stop()
        timer:close()
        uv.fs_close(log)
        H.report(
          buf,
          code == 0 and { state = 'done' }
            or { state = 'error', msg = 'exit ' .. code }
        )
        -- closed before the exit is written, so the client knows if it is gone
        vim.schedule(function()
          H.close(buf)
          H.write_exit(o.log, code)
        end)
      end,
    })
  end)

  if not ok or job <= 0 then
    timer:close()
    uv.fs_close(log)
    -- put the windows back on the previous run
    for _, w in ipairs(wins) do
      if api.nvim_win_is_valid(w) then api.nvim_win_set_buf(w, prev) end
    end
    api.nvim_buf_delete(buf, { force = true })
    local why = not ok and tostring(job)
      or ('not executable: ' .. tostring(o.argv[1]))
    return { failed = why }
  end

  vim.b[own].nvim_run_buf = buf
  vim.b[buf].nvim_run =
    { owner = own, argv = o.argv, cwd = o.cwd, started = os.time() }
  H.report(buf, { state = 'working', title = table.concat(o.argv, ' ') })

  -- the previous run is done with, unless it is still going (a dev server)
  if
    prev
    and prev ~= buf
    and api.nvim_buf_is_valid(prev)
    and not H.is_running(prev)
  then
    api.nvim_buf_delete(prev, { force = true })
  end

  -- stop the job once the client is gone, even if it was killed outright
  timer:start(
    1000,
    1000,
    vim.schedule_wrap(function()
      local alive, proc = pcall(api.nvim_get_proc, o.client_pid)
      if not alive or type(proc) ~= 'table' then pcall(fn.jobstop, job) end
    end)
  )

  return { buf = buf }
end

--- Stops the job in run buffer `buf`.
H.stop = function(o)
  local buf = o.buf
  if buf and api.nvim_buf_is_valid(buf) and vim.b[buf].terminal_job_id then
    pcall(fn.jobstop, vim.b[buf].terminal_job_id)
  end
  return true
end

--- Whether the user has run buffer `buf` open in the current window, so they
--- can answer a prompt in it themselves.
H.viewing = function(o) return api.nvim_get_current_buf() == o.buf end

H.commands = { start = H.start, stop = H.stop, viewing = H.viewing }

--- @param name string
--- @param opts table
return function(name, opts)
  local cmd = H.commands[name]
  if not cmd then return { failed = 'unknown command: ' .. tostring(name) } end
  return cmd(opts)
end
