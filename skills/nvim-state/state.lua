-- Runs inside the user's nvim (loaded with `dofile` over --remote-expr) and
-- returns a plain-text report of the editor state for the agent to read.
--
-- The agent runs in one of nvim's terminal buffers, so while the user types
-- to the agent the current window is the agent's own terminal. The window
-- they were in before that (`wincmd p`) is the one they mean by "this file".

local api, fn = vim.api, vim.fn

local H = {}

--- Path relative to cwd or home, or a label for unnamed and terminal buffers.
H.name = function(buf)
  local name = api.nvim_buf_get_name(buf)
  if vim.bo[buf].buftype == 'terminal' then
    local title = vim.b[buf].term_title
    return ('[terminal] %s'):format(title and title ~= '' and title or name)
  end
  if name == '' then return '[No Name]' end
  return fn.fnamemodify(name, ':~:.')
end

--- The terminal buffer whose job is one of `pids` (this shell's ancestors).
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

--- The window the user means: the current one, unless that is the agent's own
--- terminal, in which case the previous window of the same tab.
H.focus_win = function(own)
  local cur = api.nvim_get_current_win()
  if api.nvim_win_get_buf(cur) ~= own then return cur end
  local prev = fn.win_getid(fn.winnr('#'))
  if prev ~= 0 and prev ~= cur then return prev end
end

--- The buffer the user means: the focus window's, or else the most recently
--- used listed file buffer.
H.focus_buf = function(own)
  local win = H.focus_win(own)
  if win then
    local buf = api.nvim_win_get_buf(win)
    if vim.bo[buf].buftype ~= 'terminal' then return buf, win end
  end
  local best
  for _, info in ipairs(fn.getbufinfo({ buflisted = 1 })) do
    if
      vim.bo[info.bufnr].buftype == ''
      and (not best or info.lastused > best.lastused)
    then
      best = info
    end
  end
  return best and best.bufnr, win
end

--- Last visual selection in `buf` as { mode, start_row, start_col, end_row, end_col },
--- or nil when the buffer never had one. Rows and cols are 1-based.
H.selection = function(buf)
  local s = api.nvim_buf_get_mark(buf, '<')
  local e = api.nvim_buf_get_mark(buf, '>')
  if s[1] == 0 or e[1] == 0 then return nil end
  return { mode = fn.visualmode(), s[1], s[2] + 1, e[1], e[2] + 1 }
end

H.selection_text = function(buf, sel)
  local mode = sel.mode ~= '' and sel.mode or 'v'
  return fn.getregion(
    { buf, sel[1], sel[2], 0 },
    { buf, sel[3], sel[4], 0 },
    { type = mode }
  )
end

H.mode_name = { v = 'charwise', V = 'linewise', ['\22'] = 'blockwise' }

H.severity = { 'E', 'W', 'I', 'H' }

H.diag_counts = function(buf)
  local parts = {}
  for sev, n in pairs(vim.diagnostic.count(buf)) do
    table.insert(parts, ('%s:%d'):format(H.severity[sev], n))
  end
  table.sort(parts)
  return table.concat(parts, ' ')
end

H.win_line = function(win, tags)
  local buf = api.nvim_win_get_buf(win)
  local cur = api.nvim_win_get_cursor(win)
  local info = fn.getwininfo(win)[1]
  local flags = {}
  if vim.bo[buf].modified then table.insert(flags, 'modified') end
  if api.nvim_win_get_config(win).relative ~= '' then
    table.insert(flags, 'float')
  end
  for _, t in ipairs(tags) do
    table.insert(flags, t)
  end
  local ft = vim.bo[buf].filetype
  return ('  win %d  buf %d  %s%s  cursor %d:%d  visible %d-%d%s'):format(
    win,
    buf,
    H.name(buf),
    ft ~= '' and (' (' .. ft .. ')') or '',
    cur[1],
    cur[2] + 1,
    info.topline,
    info.botline,
    #flags > 0 and ('  [' .. table.concat(flags, ', ') .. ']') or ''
  )
end

--- Default report: where the user is and what they have open.
H.summary = function(pids)
  local out = {}
  local function add(s) table.insert(out, s) end

  local own = H.own_terminal(pids)
  local buf, win = H.focus_buf(own)

  add('cwd: ' .. fn.fnamemodify(fn.getcwd(), ':~'))
  add('mode: ' .. api.nvim_get_mode().mode)
  add('agent terminal: ' .. (own and ('buf ' .. own) or 'not found'))

  add('')
  if buf then
    local cur = win and api.nvim_win_get_cursor(win)
      or api.nvim_buf_get_mark(buf, '"')
    add(
      ('focus: buf %d  %s (%s)  line %d of %d%s'):format(
        buf,
        H.name(buf),
        vim.bo[buf].filetype,
        cur[1],
        api.nvim_buf_line_count(buf),
        vim.bo[buf].modified and '  [modified, unsaved]' or ''
      )
    )
    if not win then
      add('  (not shown in a window; picked as the most recently used buffer)')
    end
    local line = api.nvim_buf_get_lines(buf, cur[1] - 1, cur[1], false)[1]
    if line then add(('  > %d: %s'):format(cur[1], line)) end

    local sel = H.selection(buf)
    if sel then
      local lines = H.selection_text(buf, sel)
      add(
        ('selection (last, %s): %d:%d to %d:%d, %d line(s)  -- `selection` prints it'):format(
          H.mode_name[sel.mode] or 'charwise',
          sel[1],
          sel[2],
          sel[3],
          math.min(sel[4], #(lines[#lines] or '') + 1),
          #lines
        )
      )
    else
      add('selection: none')
    end

    local counts = H.diag_counts(buf)
    if counts ~= '' then
      add('diagnostics: ' .. counts .. '  -- `diagnostics` lists them')
    end
  else
    add('focus: none (no file window or buffer)')
  end

  add('')
  add('windows in this tab:')
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    local tags = {}
    if w == win then table.insert(tags, 'focus') end
    if api.nvim_win_get_buf(w) == own then table.insert(tags, 'this agent') end
    add(H.win_line(w, tags))
  end

  local tabs = api.nvim_list_tabpages()
  if #tabs > 1 then
    add('')
    add('other tabs:')
    for i, tab in ipairs(tabs) do
      if tab ~= api.nvim_get_current_tabpage() then
        local names = {}
        for _, w in ipairs(api.nvim_tabpage_list_wins(tab)) do
          table.insert(names, H.name(api.nvim_win_get_buf(w)))
        end
        add(('  tab %d: %s'):format(i, table.concat(names, ', ')))
      end
    end
  end

  add('')
  add('buffers (most recent first):')
  local infos = fn.getbufinfo({ buflisted = 1 })
  table.sort(infos, function(a, b) return a.lastused > b.lastused end)
  for _, info in ipairs(infos) do
    local b = info.bufnr
    local flags = {}
    if info.changed == 1 then table.insert(flags, 'modified') end
    if info.hidden == 1 then table.insert(flags, 'hidden') end
    if b == own then table.insert(flags, 'this agent') end
    local counts = H.diag_counts(b)
    if counts ~= '' then table.insert(flags, counts) end
    add(
      ('  %d  %s%s'):format(
        b,
        H.name(b),
        #flags > 0 and ('  [' .. table.concat(flags, ', ') .. ']') or ''
      )
    )
  end

  local qf = fn.getqflist({ title = 1, size = 1 })
  if qf.size > 0 then
    add('')
    add(
      ('quickfix: %d item(s) "%s"  -- `quickfix` lists them'):format(
        qf.size,
        qf.title
      )
    )
  end

  return table.concat(out, '\n')
end

--- Lines of a buffer as nvim holds them, including unsaved edits.
H.lines = function(pids, buf, first, last)
  buf = tonumber(buf) or H.focus_buf(H.own_terminal(pids))
  if not buf or not api.nvim_buf_is_valid(buf) then
    return 'no such buffer: ' .. tostring(buf)
  end
  local count = api.nvim_buf_line_count(buf)
  first = math.max(tonumber(first) or 1, 1)
  last = math.min(tonumber(last) or count, count)
  local out = {
    ('buf %d  %s  lines %d-%d of %d'):format(buf, H.name(buf), first, last, count),
  }
  for i, line in ipairs(api.nvim_buf_get_lines(buf, first - 1, last, false)) do
    table.insert(out, ('%6d  %s'):format(first + i - 1, line))
  end
  return table.concat(out, '\n')
end

--- Text of the last visual selection in the focus buffer.
H.selection_cmd = function(pids)
  local buf = H.focus_buf(H.own_terminal(pids))
  if not buf then return 'no focus buffer' end
  local sel = H.selection(buf)
  if not sel then return ('no selection in %s'):format(H.name(buf)) end
  local out = {
    ('%s  %d:%d to %d:%d  (%s)'):format(
      H.name(buf),
      sel[1],
      sel[2],
      sel[3],
      sel[4],
      H.mode_name[sel.mode] or 'charwise'
    ),
  }
  for i, line in ipairs(H.selection_text(buf, sel)) do
    table.insert(out, ('%6d  %s'):format(sel[1] + i - 1, line))
  end
  return table.concat(out, '\n')
end

--- Diagnostics for the buffers shown in any window (default), one buffer, or
--- every buffer with `all`.
H.diagnostics = function(_, which)
  local items
  if which == 'all' then
    items = vim.diagnostic.get()
  elseif tonumber(which) then
    items = vim.diagnostic.get(tonumber(which))
  else
    items, which = {}, 'visible'
    local seen = {}
    for _, w in ipairs(api.nvim_list_wins()) do
      local b = api.nvim_win_get_buf(w)
      if not seen[b] then
        seen[b] = true
        vim.list_extend(items, vim.diagnostic.get(b))
      end
    end
  end
  if #items == 0 then return ('no diagnostics (%s)'):format(which) end
  table.sort(items, function(a, b)
    if a.bufnr ~= b.bufnr then return a.bufnr < b.bufnr end
    if a.severity ~= b.severity then return a.severity < b.severity end
    return a.lnum < b.lnum
  end)
  local out = {}
  for _, d in ipairs(items) do
    table.insert(
      out,
      ('%s:%d:%d  %s  %s%s'):format(
        H.name(d.bufnr),
        d.lnum + 1,
        d.col + 1,
        H.severity[d.severity] or '?',
        (d.message or ''):gsub('\n', ' '),
        d.source and ('  (' .. d.source .. ')') or ''
      )
    )
  end
  return table.concat(out, '\n')
end

--- The current quickfix list.
H.quickfix = function()
  local qf = fn.getqflist({ title = 1, items = 1 })
  if #qf.items == 0 then return 'quickfix list is empty' end
  local out = { 'quickfix: ' .. qf.title }
  for _, it in ipairs(qf.items) do
    local name = it.bufnr > 0 and H.name(it.bufnr) or ''
    table.insert(
      out,
      ('%s:%d:%d  %s'):format(name, it.lnum, it.col, vim.trim(it.text))
    )
  end
  return table.concat(out, '\n')
end

H.commands = {
  summary = H.summary,
  lines = H.lines,
  selection = H.selection_cmd,
  diagnostics = H.diagnostics,
  quickfix = H.quickfix,
}

--- @param pids integer[] pids of the calling shell and its ancestors
--- @param args string[] subcommand and its arguments
return function(pids, args)
  local name = args[1] or 'summary'
  local cmd = H.commands[name]
  if not cmd then
    return ('unknown command %q, expected one of: summary, lines, selection, diagnostics, quickfix'):format(
      name
    )
  end
  local ok, res = pcall(cmd, pids, unpack(args, 2))
  return ok and res or ('error: ' .. tostring(res))
end
