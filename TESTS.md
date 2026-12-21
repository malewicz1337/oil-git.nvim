# Tests

## Run the suite

Use GNU Make on Linux, Git, and a [compatible Neovim and Oil pair](README.md#requirements).
Install [plenary.nvim](https://github.com/nvim-lua/plenary.nvim) and
[oil.nvim](https://github.com/stevearc/oil.nvim) as `plenary.nvim` and
`oil.nvim` under Neovim's `stdpath("data")` in `lazy/`, `site/pack/packer/start/`,
`plugged/`, or `site/pack/vendor/start/`. Alternatively, set `OIL_GIT_TEST_DEPS`
to the directory containing both checkouts. When set, only this directory is
searched. See [CI](.github/workflows/test.yml) for the pinned revisions,
including the older Plenary used with Neovim 0.8 and 0.9.

From the repository root:

```sh
make test
make test-file FILE=tests/plenary/path_spec.lua
make test-file FILE=tests/plenary/startup_spec.lua
```

Both targets run Plenary with `tests/minimal_init.lua` in the parent and each
child Neovim process. This configuration loads the plugin entrypoint and
configures Oil, without sourcing your init file. A missing dependency is a
test failure. `make check` also runs StyLua and Luacheck without formatting
files.

On Windows, run the startup smoke directly in PowerShell:

```powershell
nvim --headless --noplugin -u tests/minimal_init.lua -c "lua require('plenary.busted').run('tests/plenary/startup_spec.lua')" -c "1cquit"
```

## Adding tests

Create `tests/plenary/<module>_spec.lua` using Plenary's `describe` and `it`.
Use `local helpers = require("tests.helpers")` inside the spec.

- `helpers.create_temp_git_repo()` initializes a fixture and configures a
  local author. `helpers.git(repo, ...)` returns command output and raises on
  nonzero exit. For a deliberately failing command, assert the exit code and
  the resulting state explicitly.
- `helpers.open_oil(repo, "example.txt")` waits for that entry and returns the
  buffer number. Create the entry before opening the directory.
- `assert.is_true(helpers.wait_for(condition, timeout_ms))` checks an observable
  result. Do not rely on a sleep or skip assertions after a timeout.
- `helpers.count_extmarks(bufnr)` counts status marks, not branch marks. Check
  the expected location, group and symbol when testing rendering.
- Close Oil buffers with `helpers.close_oil_buffers()` and remove fixtures
  with `helpers.cleanup(repo)` in `after_each`. Use
  `helpers.reset_oil_git_modules()` between independent setups and restore
  any replaced functions or editor settings.
