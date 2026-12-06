# huey.presentation

### Present a folder of Markdown files

See more details in [Features](#features) and [Documentation](../doc/huey-presentation.txt).

---

⦿ This is a part of [huey](https://github.com/pfesenmeier/huey.nvim). See its
page for installation, dependencies and common design principles.

---

## Features

- Shows a folder of Markdown files as slides, one file per slide, in a
  floating window over the editor.
- Slides are in file name order, so name them `01-intro.md`,
  `02-problem.md`, ... Other files in the folder are left out.
- Move with `l` / `<Right>` and `h` / `<Left>`, with a count to skip. Close
  with `q` / `<Esc>`.
- Toggle the window: it comes back on the slide you left.
- Each slide is read from disk when it is shown, so edits made while
  presenting appear the next time you land on it.
- Front matter per slide, left out of what is shown. `center: true`
  centers the slide in the window. See [Front matter](#front-matter).
- Slides use the `markdown` filetype, so its highlighting and any Markdown
  renderer you have apply.

## Commands

| Command | Action |
| --- | --- |
| `:HueyPresentation [dir]` | Toggle the presentation of `dir`, of `dir` from the config, or of the current directory |

## Front matter

A slide can start with front matter between `---` lines:

```markdown
---
center: true
---

# Huey

Agents side by side
```

- `center: true` centers each line across the window and, when it fits, the
  whole slide up and down. A fenced code block moves as one, so it stays
  aligned. `center: false` shows the slide as written. Without the key,
  `center` from the config applies.
- Only one-line `key: value` pairs are read, not full YAML. Other keys are
  ignored, so front matter written for other tools does no harm.
- Centering is virtual text: the buffer holds the slide as written. Widths are
  measured before Markdown is concealed, so a line with concealed markup sits
  a little left of center.

## Installation

Part of [huey](https://github.com/pfesenmeier/huey.nvim); install that. Needs no
other module.

## Setup

```lua
require('huey.presentation').setup()

vim.keymap.set('n', '<Leader>tp', function() HueyPresentation.toggle() end,
  { desc = 'Toggle presentation' })
```

## Default config

```lua
{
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

  -- Size and border of the floating window. Sizes up to 1 are a fraction of
  -- the editor; a nil border uses 'winborder', else 'single'.
  window = {
    width = 0.8,
    height = 0.8,
    border = nil,
  },
}
```

## Similar plugins

- [presenting.nvim](https://github.com/sotte/presenting.nvim)
- [present.nvim](https://github.com/tjdevries/present.nvim)
