--- *huey.presentation* Present a folder of Markdown files
---
--- MIT License Copyright (c) 2026 Paul Fesenmeier
---
--- ==============================================================================
---
--- Features:
---
--- - Shows a folder of Markdown files as slides, one file per slide, in a
---   floating window over the editor.
---
--- - Slides are in file name order, so name them `01-intro.md`,
---   `02-problem.md`, ... Other files in the folder are left out.
---
--- - Move with `l` / `<Right>` and `h` / `<Left>`, with a count to skip.
---   Close with `q` / `<Esc>`. See |HueyPresentation.config|.
---
--- - Toggle the window: it comes back on the slide you left.
---
--- - Each slide is read from disk when it is shown, so edits made while
---   presenting appear the next time you land on it.
---
--- - A slide can start with front matter, which is not shown. It sets
---   `center` for that slide. See |HueyPresentation-front-matter|.
---
--- - Slides use the `markdown` filetype, so its syntax or tree-sitter
---   highlighting, and any Markdown renderer you have, apply. Markup is
---   concealed ('conceallevel' 2).
---
--- # Dependencies ~
---
--- Needs no other huey module and no other plugin.
---
--- # Setup ~
---
--- This module needs a setup with `require('huey.presentation').setup({})`
--- (replace `{}` with your `config` table). It creates the global Lua table
--- `HueyPresentation`, which you can use for scripting or manually (with
--- `:lua HueyPresentation.*`), and the `:HueyPresentation` command.
---
--- See |HueyPresentation.config| for `config` structure and default values.
---
--- The functions also work without setup, with the default config.
---
--- # Commands ~
---
--- - `:HueyPresentation [dir]` - toggle the presentation of `dir`, or of
---   `dir` from the config, or of the current directory.
---
--- # Mappings ~
---
--- The module creates no global mappings. Suggested one: >lua
---
---   vim.keymap.set('n', '<Leader>tp', function() HueyPresentation.toggle() end,
---     { desc = 'Toggle presentation' })
--- <
--- Inside the window, the keys in `mappings` of |HueyPresentation.config|
--- are mapped for its buffer only.
---
--- # Highlight groups ~
---
--- The window uses `NormalFloat` and `FloatBorder`, and its title
--- `FloatTitle`, like any float.
---@tag HueyPresentation

--- # Front matter ~
---
--- A slide can start with a front matter block: a line `---`, `key: value`
--- lines, and a closing `---` (or `...`). It is left out of the slide. >markdown
---
---   ---
---   center: true
---   ---
---
---   # Huey
---
---   Agents side by side
--- <
--- Keys:
---
--- - `center` - `true` centers the slide in the window: each line across,
---   and the whole slide up and down when it fits. A fenced code block moves
---   as one, so its lines stay aligned. `false` shows the slide as written.
---   Without the key, `center` of |HueyPresentation.config| applies.
---
--- Only `key: value` lines on one line each are read, not full YAML. `true`,
--- `yes` and `on` are true; `false`, `no` and `off` are false. Other keys
--- are ignored, so front matter written for other tools does no harm.
---
--- Centering pads lines with virtual text, so the buffer keeps the slide as
--- written. Widths are measured before Markdown is concealed, so a line with
--- concealed markup sits a little left of center.
---@tag HueyPresentation-front-matter

local HueyPresentation = {}
local H = {}

--- Module config
---
--- Default values:
---@eval return MiniDoc.afterlines_to_code(MiniDoc.current.eval_section)
---
--- # Options ~
---
--- `dir` - folder of slides when |HueyPresentation.open()| gets none. `nil`
--- means the current directory at the time of opening.
---
--- `center` - whether slides are centered when their front matter does not
--- say. See |HueyPresentation-front-matter|.
---
--- `mappings` - keys in the presentation window, each a key or a list of
--- keys. `next` and `prev` take a count. Use an empty list to map nothing.
---
--- `window` - size and border of the float. `width` and `height` are a
--- fraction of the editor when at most 1, and columns or lines otherwise.
--- `border` is passed to |nvim_open_win()|; `nil` uses 'winborder', or
--- `'single'` when that is empty, since the title needs a border.
HueyPresentation.config = {
  -- Folder of slides; nil for the current directory
  dir = nil,

  -- Center slides whose front matter has no `center`
  center = false,

  -- Keys in the presentation window
  mappings = {
    next = { 'l', '<Right>' },
    prev = { 'h', '<Left>' },
    close = { 'q', '<Esc>' },
  },

  -- Size and border of the floating window
  window = {
    width = 0.8,
    height = 0.8,
    border = nil,
  },
}
--minidoc_afterlines_end

--- Module setup
---
---@param config table|nil Module config table. See |HueyPresentation.config|.
---
---@usage >lua
---   require('huey.presentation').setup() -- use default config
---   -- OR
---   require('huey.presentation').setup({ dir = '~/talks/huey' })
--- <
HueyPresentation.setup = function(config)
  HueyPresentation.config =
    vim.tbl_deep_extend('force', H.default_config, config or {})
  _G.HueyPresentation = HueyPresentation

  vim.api.nvim_create_user_command(
    'HueyPresentation',
    function(o) HueyPresentation.toggle(o.args ~= '' and o.args or nil) end,
    {
      nargs = '?',
      complete = 'dir',
      desc = 'Toggle a presentation of a folder of Markdown files',
    }
  )

  local group = vim.api.nvim_create_augroup('HueyPresentation', {})
  vim.api.nvim_create_autocmd('VimResized', {
    group = group,
    desc = 'Resize the presentation window',
    callback = function()
      if not HueyPresentation.is_open() then return end
      vim.api.nvim_win_set_config(H.state.win, H.win_config())
      H.layout()
    end,
  })
end

--- Opens the presentation of `dir` and shows its current slide. When `dir`
--- is the folder presented last, that is the slide shown last; otherwise the
--- first. Focuses the window when it is already open.
---
--- Warns and opens nothing when the folder has no Markdown files.
---
---@param dir string|nil Folder of slides. Default: `dir` of
---   |HueyPresentation.config|, else the current directory.
---@return boolean opened Whether the window is open now.
HueyPresentation.open = function(dir)
  dir = H.resolve_dir(dir)
  local files = H.list_slides(dir)
  if #files == 0 then
    H.notify(
      ('no Markdown files in %s'):format(vim.fn.fnamemodify(dir, ':~')),
      'WARN'
    )
    return false
  end

  local state = H.state
  if dir ~= state.dir then state.index = 1 end
  state.dir, state.files = dir, files
  state.index = math.min(math.max(state.index, 1), #files)

  H.ensure_buf()
  if HueyPresentation.is_open() then
    vim.api.nvim_set_current_win(state.win)
  else
    state.win = vim.api.nvim_open_win(state.buf, true, H.win_config())
    H.style_win(state.win)
  end
  H.show()
  return true
end

--- Closes the window. The folder and the slide are kept for the next
--- |HueyPresentation.open()| of the same folder.
HueyPresentation.close = function()
  if HueyPresentation.is_open() then vim.api.nvim_win_close(H.state.win, true) end
  H.state.win = nil
end

--- Closes the window when it is open, and opens it otherwise.
---@param dir string|nil Folder of slides, as for |HueyPresentation.open()|.
HueyPresentation.toggle = function(dir)
  if HueyPresentation.is_open() then return HueyPresentation.close() end
  HueyPresentation.open(dir)
end

--- Whether the presentation window is open.
---@return boolean
HueyPresentation.is_open = function()
  return H.state.win ~= nil and vim.api.nvim_win_is_valid(H.state.win)
end

--- Shows the slide `n` after the current one, stopping at the last. Does
--- nothing when the window is closed.
---@param n integer|nil How many slides to move. Default: |v:count1|.
HueyPresentation.next = function(n) H.move(n or vim.v.count1) end

--- Shows the slide `n` before the current one, stopping at the first. Does
--- nothing when the window is closed.
---@param n integer|nil How many slides to move. Default: |v:count1|.
HueyPresentation.prev = function(n) H.move(-(n or vim.v.count1)) end

--- Shows slide `index`, counted from 1, kept within the slides. Does nothing
--- when the window is closed.
---@param index integer
HueyPresentation.go = function(index)
  if not HueyPresentation.is_open() then return end
  H.state.index = math.min(math.max(index, 1), #H.state.files)
  H.show()
end

--- The presentation as it stands, for a statusline or scripts.
---@return table|nil state `{ dir, files, index, meta }`: the folder, the
---   slide paths in order, the current slide's index and the front matter of
---   the slide shown last (`{}` without any). Nil before anything was opened.
HueyPresentation.get_state = function()
  if not H.state.dir then return nil end
  local state = H.state
  return {
    dir = state.dir,
    files = vim.deepcopy(state.files),
    index = state.index,
    meta = vim.deepcopy(state.meta),
  }
end

-- Helper data ================================================================

H.default_config = vim.deepcopy(HueyPresentation.config)

-- The folder and slide survive closing the window; the buffer does not
H.state = { dir = nil, files = {}, index = 1, meta = {}, buf = nil, win = nil }

H.ns = vim.api.nvim_create_namespace('HueyPresentation')

H.booleans = {
  ['true'] = true,
  yes = true,
  on = true,
  ['false'] = false,
  no = false,
  off = false,
}

-- Helper functionality =======================================================

H.get_config = function() return HueyPresentation.config end

H.notify = function(msg, level)
  vim.notify('presentation: ' .. msg, vim.log.levels[level])
end

--- Absolute path of the folder to present.
---@param dir string|nil
---@return string
H.resolve_dir = function(dir)
  dir = dir or H.get_config().dir or vim.fn.getcwd()
  local path = vim.fs.normalize(vim.fn.fnamemodify(vim.fs.normalize(dir), ':p'))
  return (path:gsub('(.)/$', '%1'))
end

--- Markdown files directly in `dir`, by name.
---@param dir string
---@return string[] paths
H.list_slides = function(dir)
  local out = {}
  for name, kind in vim.fs.dir(dir) do
    local is_file = kind == 'file' or kind == 'link'
    if is_file and name:lower():find('%.md$') then
      out[#out + 1] = vim.fs.joinpath(dir, name)
    end
  end
  table.sort(out)
  return out
end

--- Moves `delta` slides, kept within the slides.
---@param delta integer
H.move = function(delta)
  if not HueyPresentation.is_open() then return end
  HueyPresentation.go(H.state.index + delta)
end

--- Creates the presentation buffer and its mappings when there is none.
H.ensure_buf = function()
  local state = H.state
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then return end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, 'huey://presentation')
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].filetype = 'markdown'
  state.buf = buf

  local mappings = H.get_config().mappings
  H.map(buf, mappings.next, function() HueyPresentation.next() end, 'Next slide')
  H.map(buf, mappings.prev, function() HueyPresentation.prev() end, 'Previous slide')
  H.map(buf, mappings.close, HueyPresentation.close, 'Close presentation')
end

--- Maps every key in `keys` (a key or a list of them) in `buf`.
H.map = function(buf, keys, rhs, desc)
  if type(keys) == 'string' then keys = { keys } end
  for _, lhs in ipairs(keys or {}) do
    vim.keymap.set('n', lhs, rhs, { buffer = buf, nowait = true, desc = desc })
  end
end

--- A size from the config: a fraction of `total` when at most 1, else as is.
---@param value number
---@param total integer
---@return integer
H.size = function(value, total)
  if value <= 1 then value = math.floor(total * value) end
  return math.max(1, math.min(value, total - 2))
end

--- Config for |nvim_open_win()|: centered in the editor.
---@return table
H.win_config = function()
  local window = H.get_config().window
  local lines = vim.o.lines - vim.o.cmdheight
  local width, height =
    H.size(window.width, vim.o.columns), H.size(window.height, lines)
  return {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    border = H.border(),
    title = H.title(),
    title_pos = 'center',
  }
end

--- Border of the window. A float's title needs one, so 'single' when
--- neither the config nor 'winborder' sets one.
---@return string|string[]
H.border = function()
  local border = H.get_config().window.border
  if border then return border end
  if vim.o.winborder ~= '' and vim.o.winborder ~= 'none' then
    return vim.o.winborder
  end
  return 'single'
end

--- Window title: the slide's file name and its position, e.g.
--- ` 02-problem.md  2/5 `.
---@return string
H.title = function()
  local state = H.state
  local file = state.files[state.index]
  if not file then return ' Presentation ' end
  return (' %s  %d/%d '):format(vim.fs.basename(file), state.index, #state.files)
end

H.style_win = function(win)
  vim.wo[win].winfixbuf = true
  vim.wo[win][0].conceallevel = 2
  vim.wo[win][0].wrap = true
  vim.wo[win][0].linebreak = true
  vim.wo[win][0].number = false
  vim.wo[win][0].relativenumber = false
  vim.wo[win][0].signcolumn = 'no'
end

--- Splits front matter off a slide's lines.
---@param lines string[]
---@return table meta Keys to values: booleans for true/false words, else strings.
---@return string[] body The lines after the front matter.
H.parse_front_matter = function(lines)
  if not (lines[1] and lines[1]:find('^%-%-%-%s*$')) then return {}, lines end

  local meta = {}
  for i = 2, #lines do
    local line = lines[i]
    if line:find('^%-%-%-%s*$') or line:find('^%.%.%.%s*$') then
      return meta, vim.list_slice(lines, i + 1)
    end
    local key, value = line:match('^%s*([%w_-]+)%s*:%s*(.-)%s*$')
    if key then
      value = value:gsub('^(["\'])(.*)%1$', '%2')
      local bool = H.booleans[value:lower()]
      if bool ~= nil then value = bool end
      meta[key] = value
    end
  end

  -- No closing line: not front matter
  return {}, lines
end

--- Whether the shown slide is centered.
---@return boolean
H.is_centered = function()
  local center = H.state.meta.center
  if type(center) ~= 'boolean' then center = H.get_config().center end
  return center == true
end

--- Pads the shown slide to the middle of the window with virtual text, or
--- removes the padding when the slide is not centered.
H.layout = function()
  local state = H.state
  vim.api.nvim_buf_clear_namespace(state.buf, H.ns, 0, -1)
  local win = state.win
  if not H.is_centered() then
    return vim.api.nvim_win_call(
      win,
      function() vim.fn.winrestview({ topline = 1, topfill = 0 }) end
    )
  end

  local width = vim.api.nvim_win_get_width(win)
  local height = vim.api.nvim_win_get_height(win)
  local lines = vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
  local widths = vim.tbl_map(vim.fn.strdisplaywidth, lines)

  -- A fenced code block is padded by its widest line, so it stays aligned
  local pad_width, block_start = {}, nil
  for i, line in ipairs(lines) do
    pad_width[i] = widths[i]
    if line:find('^%s*```') or line:find('^%s*~~~') then
      if block_start then
        local widest = math.max(unpack(widths, block_start, i))
        for j = block_start, i do
          pad_width[j] = widest
        end
        block_start = nil
      else
        block_start = i
      end
    end
  end

  local rows = 0
  for i, w in ipairs(widths) do
    rows = rows + math.max(1, math.ceil(w / width))
    local pad = math.floor((width - pad_width[i]) / 2)
    if w > 0 and pad > 0 then
      vim.api.nvim_buf_set_extmark(state.buf, H.ns, i - 1, 0, {
        virt_text = { { string.rep(' ', pad) } },
        virt_text_pos = 'inline',
        right_gravity = false,
      })
    end
  end

  local fill = math.floor((height - rows) / 2)
  if fill > 0 then
    local virt_lines = {}
    for _ = 1, fill do
      virt_lines[#virt_lines + 1] = { { '' } }
    end
    vim.api.nvim_buf_set_extmark(
      state.buf,
      H.ns,
      0,
      0,
      { virt_lines = virt_lines, virt_lines_above = true }
    )
  end
  vim.api.nvim_win_call(
    win,
    function() vim.fn.winrestview({ topline = 1, topfill = math.max(fill, 0) }) end
  )
end

--- Reads the current slide from disk into the buffer and titles the window.
H.show = function()
  local state = H.state
  local file = state.files[state.index]
  local ok, lines = pcall(vim.fn.readfile, file)
  if not ok then lines = { ('Could not read %s'):format(file) } end
  state.meta, lines = H.parse_front_matter(lines)

  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false
  vim.bo[state.buf].modified = false

  vim.api.nvim_win_set_config(state.win, { title = H.title(), title_pos = 'center' })
  vim.api.nvim_win_set_cursor(state.win, { 1, 0 })
  H.layout()
end

--- @private exported for 'tests/test_presentation.lua'
HueyPresentation.H = H

return HueyPresentation
