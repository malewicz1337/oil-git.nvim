# oil-git.nvim

<div align="center">

[![Tests](https://github.com/malewicz1337/oil-git.nvim/actions/workflows/test.yml/badge.svg)](https://github.com/malewicz1337/oil-git.nvim/actions/workflows/test.yml)
[![Neovim](https://img.shields.io/badge/Neovim-0.8+-blueviolet.svg?style=flat&logo=neovim)](https://neovim.io)
[![Lua](https://img.shields.io/badge/Lua-blue.svg?style=flat&logo=lua)](https://www.lua.org)

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=flat)](LICENSE)
[![GitHub stars](https://img.shields.io/github/stars/malewicz1337/oil-git.nvim?style=flat)](https://github.com/malewicz1337/oil-git.nvim/stargazers)
[![GitHub last commit](https://img.shields.io/github/last-commit/malewicz1337/oil-git.nvim?style=flat)](https://github.com/malewicz1337/oil-git.nvim/commits)

</div>

Git status integration for [oil.nvim](https://github.com/stevearc/oil.nvim) - colors file/directory names and adds status symbols.

> [!NOTE]
> **malewicz1337/oil-git.nvim** is the successor to `benomahony/oil-git.nvim`. It was created to provide a maintained, high-performance alternative with async support, directory highlighting, and debouncing.

<table>
  <tr>
    <td><img src="screenshots/oil-git-screenshot.png" alt="File status" width="400"/></td>
    <td><img src="screenshots/oil-git-directories-screenshot.png" alt="Directory status" width="400"/></td>
  </tr>
</table>

## Features

- **File & directory highlighting** - See Git changes in files and their parent directories.
- **Status symbols** - Customizable symbols (added, modified, deleted, etc.) at the end of lines.
- **Optional branch indicator** - Can show the current Git branch in oil buffers.
- **Asynchronous refresh** - Oil buffers share Git requests for the same worktree. The first result can take longer in large repositories.

## Requirements

- Git 2.15 or newer on `PATH` (`--no-optional-locks` and `--porcelain=v1`).
- Neovim 0.8 or newer and a compatible [oil.nvim](https://github.com/stevearc/oil.nvim#requirements):

| Neovim | Oil branch |
|--------|------------|
| 0.8.x | [`nvim-0.8`](https://github.com/stevearc/oil.nvim/tree/nvim-0.8) |
| 0.9.x | [`nvim-0.9`](https://github.com/stevearc/oil.nvim/tree/nvim-0.9) |
| 0.10+ | `master` (default) |

## Installation

**Oil must be configured.** Only oil-git can be used without calling `setup()`.
With **lazy.nvim**, `opts = {}` on Oil calls `require("oil").setup({})`.
On older Neovim versions, set `branch` on the Oil dependency as shown above.

```lua
{
  "malewicz1337/oil-git.nvim",
  lazy = false,
  dependencies = {
    { "stevearc/oil.nvim", opts = {} },
  },
  -- Optional oil-git settings:
  -- opts = { show_branch = true, show_ignored_files = true },
}
```

If you already configure Oil, keep that configuration and use
`dependencies = { "stevearc/oil.nvim" }` on oil-git. Do not also add oil-git
as a dependency of Oil.

<details>
<summary>Other plugin managers</summary>

**Packer:**
```lua
use { "malewicz1337/oil-git.nvim", requires = { "stevearc/oil.nvim" } }
```

**vim-plug:**
```vim
Plug 'stevearc/oil.nvim'
Plug 'malewicz1337/oil-git.nvim'
```

After loading the plugins, call `require("oil").setup({})` in Lua if you
haven't configured Oil already. Select the matching Oil branch for Neovim
0.8 or 0.9.
</details>

## Configuration

Calling `setup()` again replaces the previous options with the new ones
merged over the defaults. To set both modified colors together, use
`highlights.OilGitModified`; the individual staged and unstaged settings
take precedence.

All options with defaults:

```lua
require("oil-git").setup({
  debounce_ms = 50,
  show_file_highlights = true,
  show_directory_highlights = true,
  show_file_symbols = true,
  show_directory_symbols = true,
  show_ignored_files = false,       -- Show ignored file status
  show_ignored_directories = false, -- Show ignored directory status
  show_branch = false,              -- Show current Git branch in oil buffers
  branch_format = " %s",           -- Format string for branch display
  symbol_position = "eol",  -- "eol", "signcolumn", or "none"
  can_use_signcolumn = nil,  -- Optional callback(bufnr): nil|bool|string
  ignore_gitsigns_update = false,   -- Ignore GitSignsUpdate events (fallback for flickering)
  debug = false,            -- false, "minimal", or "verbose"

  symbols = {
    file = { added = "+", modified = "~", renamed = "->", deleted = "D",
             copied = "C", conflict = "!", untracked = "?", ignored = "o" },
    directory = { added = "*", modified = "*", renamed = "*", deleted = "*",
                  copied = "*", conflict = "!", untracked = "*", ignored = "o" },
  },

  -- Colors (only applied if highlight groups don't exist)
  highlights = {
    OilGitAdded = { fg = "#a6e3a1" },
    OilGitModifiedStaged = { fg = "#f9e2af" },
    OilGitModifiedUnstaged = { fg = "#e5c890" },
    OilGitBranch = { fg = "#89b4fa" },
    OilGitRenamed = { fg = "#cba6f7" },
    OilGitDeleted = { fg = "#f38ba8" },
    OilGitCopied = { fg = "#cba6f7" },
    OilGitConflict = { fg = "#fab387" },
    OilGitUntracked = { fg = "#89b4fa" },
    OilGitIgnored = { fg = "#6c7086" },
  },
})
```

### Signcolumn callback

When `symbol_position = "signcolumn"`, you can optionally provide
`can_use_signcolumn = function(bufnr) ... end` to control behavior per buffer.

- Return `nil` to use the default oil.nvim compatibility check.
- Return `true` to force signcolumn symbols on.
- Return `false` to force signcolumn symbols off.
- Return a string (for example `"yes:2"`) to force signcolumn symbols on and
  set the window `signcolumn` value when symbols are present.

To reserve space even when the directory is clean, set
`win_options = { signcolumn = "yes:2" }` in **Oil's** setup.

## Git Status Reference

| Status | File Symbol | Color | Description |
|--------|-------------|-------|-------------|
| Added | `+` | Green | Staged new file or intent-to-add (`git add -N`) |
| Modified (staged) | `~` | Yellow | Staged content or file type change |
| Modified (unstaged) | `~` | Gold | Worktree-only content or file type change |
| Renamed | `->` | Purple | Rename destination |
| Deleted | `D` | Red | Deleted file |
| Copied | `C` | Purple | Copy destination |
| Conflict | `!` | Orange | Merge conflict |
| Untracked | `?` | Blue | New untracked file |
| Ignored | `o` | Gray | Ignored file |

Conflicts take precedence. If both the index and worktree have changes,
the staged status wins. Renames and copies are recognized in either column
when Git reports them. The ignored options control decorations, not which
entries Oil lists.

### Directory Status Priority

Directories show the highest-priority status among their contents:

| Priority | Status | Description |
|----------|--------|-------------|
| 8 | Conflict | Merge conflicts need immediate attention |
| 7 | Modified (staged) | Staged changes take precedence in directories |
| 6 | Modified (unstaged) | Worktree-only changes |
| 5 | Deleted | Deleted files |
| 4 | Added | New staged files |
| 3 | Renamed/Copied | Renamed or copied files |
| 2 | Untracked | New untracked files |
| 1 | Ignored | Only shown when `show_ignored_directories = true` |

## Usage

Open a local directory with `:Oil`. Status updates on entering Oil, after
Oil file operations, on regaining focus, and when a terminal closes.
Git integrations can also trigger updates through `FugitiveChanged`,
`LazyGitClosed`, and `GitSignsUpdate` (unless disabled).

- `:lua require("oil-git").refresh()` in an Oil buffer requests fresh Git
  data for that worktree, bypassing cached results. It is asynchronous;
  it does not reload Oil's directory listing.
- `:checkhealth oil-git` checks the plugin environment and configuration.

## Credits

- [benomahony/oil-git.nvim](https://github.com/benomahony/oil-git.nvim) - Original project this fork is based on
- [oil.nvim](https://github.com/stevearc/oil.nvim) by stevearc - The file explorer this plugin extends

## License

[MIT](LICENSE)
