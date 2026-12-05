-- Minimal init for the tests. Run from the repo root:
--   make test
--   make test_file FILE=tests/test_term.lua

-- This repo and its test dependency, cloned by `make deps`
vim.cmd('set rtp+=.')
vim.cmd('set rtp+=deps/mini.nvim')

-- Children started by MiniTest get a UI attached; only the runner sets up MiniTest
if #vim.api.nvim_list_uis() == 0 then require('mini.test').setup() end
