# huey.term

### Agent status in terminal buffers

See more details in [Features](#features) and [Documentation](../doc/huey-term.txt).

---

⦿ This is a part of [huey](https://github.com/pfesenmeier/huey.nvim). See its
page for installation, dependencies and common design principles.

---

## Features

- Reads agent status from OSC 7501 escape sequences in terminal buffers, and
  answers the probe programs such as Claude Code send before they report.
- An icon per terminal for the tabline: `∿` working (a moon `○◔◑◕` with
  progress), `⏸` blocked, `●` done, `⊘` error, `·` idle.
- Notifies when an agent is done, errors, or needs input, with what it is
  blocked on.
- Tells your terminal emulator the most urgent status of all terminals, so
  its tab can show it: those of the nvim your UI is attached to. After
  `:connect` to another, the tab shows that one's.
- Fires `User HueyTermStatus` with `{ buf, status }` on every change, and lets
  a task runner that owns a terminal report for it with
  `HueyTerm.report_buf()`.

## Protocol

```
ESC ] 7501 ; key=value:key=value ESC \
```

| Key | Value |
| --- | --- |
| `state` | `idle`, `working`, `done`, `blocked`, `error`, or `clear` |
| `kind` | `permission`, `question` or `auth`, with `blocked` |
| `progress` | 0-100, with `working` or `blocked` |
| `title` | base64, what it is working on |
| `msg` | base64, why it is blocked |
| `app` | who reports, e.g. `claude-code` |
| `id` | a sub-record, ignored |

Any agent that speaks this protocol gets the same icons, notifications and
listing in huey.projects and huey.explorer; nothing is specific to Claude
Code. One that doesn't can be wrapped by a program that reports for it, or
report from Lua with `HueyTerm.report_buf()`.

Not supported on Windows: ConPTY, which nvim's terminal runs on there, drops
OSC 7501.

## Installation

Part of [huey](https://github.com/pfesenmeier/huey.nvim); install that. Needs no
other module.

## Setup

```lua
require('huey.term').setup()

-- Show the icons in 'mini.tabline'
require('mini.tabline').setup({
  format = function(buf_id, label)
    local icon = HueyTerm.get_icon(buf_id)
    return MiniTabline.default_format(buf_id, label) .. (icon and icon .. ' ' or '')
  end,
})
```

It has no config. Set it up in every project server too, so
[huey.projects](huey-projects.md) and [huey.explorer](huey-explorer.md) can
show agent states.

## Similar plugins

- [herdr-core](https://github.com/herdrdev/herdr-core), which reads the same
  OSC 7501 statuses outside nvim.
