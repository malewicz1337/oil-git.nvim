# Contributing to oil-git.nvim

## Prerequisites

- [Neovim, Oil and Git](README.md#requirements)
- [Plenary and test dependency setup](TESTS.md#run-the-suite)
- GNU Make, StyLua and Luacheck

For better IDE support with LuaLS (autocompletion, type hints), consider using [lazydev.nvim](https://github.com/folke/lazydev.nvim).

## Development Setup

```bash
git clone https://github.com/malewicz1337/oil-git.nvim.git
cd oil-git.nvim
make check
```

Optionally run `make setup` to set this repository's `core.hooksPath` to
`.githooks`. The pre-commit hook runs `make check` without reformatting
files.

## Code Style

- **Indentation**: Tabs (not spaces)
- **Line length**: 80 characters
- **Quotes**: Double quotes preferred
- **Naming**: `snake_case` for functions/variables, `SCREAMING_SNAKE_CASE` for constants
- **Module pattern**: All files use `local M = {}` / `return M`
- **Imports**: All `require()` statements at top of file
- **Error handling**: Use `pcall()` for operations that may fail
- **Async**: Wrap Neovim API calls in `vim.schedule()` when in libuv callbacks

## Running Tests

```bash
make test
make test-file FILE=tests/plenary/path_spec.lua
make lint      # Check formatting
make luacheck  # Check Lua code
make format    # Apply formatting
```

## Pull Request Process

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/my-feature`)
3. Make your changes
4. Add tests for new functionality
5. Run `make check` to check formatting, lint and run tests
6. Commit with clear message
7. Create PR

## PR Checklist

- [ ] Tests pass locally
- [ ] New functionality has tests
- [ ] Code follows style guidelines
- [ ] No breaking changes (or documented if necessary)
