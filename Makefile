# Run from the repo root. `make deps` clones what the tests and docs need.
NVIM_EXEC ?= nvim
FILE ?=

all: test documentation lint

deps: deps/mini.nvim

deps/mini.nvim:
	@mkdir -p deps
	git clone --filter=blob:none https://github.com/nvim-mini/mini.nvim $@

test: deps
	$(NVIM_EXEC) --headless --noplugin -u ./scripts/minimal_init.lua -c "lua MiniTest.run()"

test_file: deps
	$(NVIM_EXEC) --headless --noplugin -u ./scripts/minimal_init.lua -c "lua MiniTest.run_file('$(FILE)')"

documentation: deps
	$(NVIM_EXEC) --headless --noplugin -u ./scripts/minimal_init.lua -c "luafile scripts/minidoc.lua" -c "qa!"

lint:
	stylua --check lua tests scripts bin/huey

format:
	stylua lua tests scripts bin/huey

.PHONY: all deps test test_file documentation lint format
