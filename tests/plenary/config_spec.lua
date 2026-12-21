describe("config", function()
	local config

	before_each(function()
		package.loaded["oil-git.config"] = nil
		config = require("oil-git.config")
	end)

	describe("setup", function()
		it("should accept nil and empty opts", function()
			assert.has_no.errors(function()
				config.setup(nil)
			end)
			package.loaded["oil-git.config"] = nil
			config = require("oil-git.config")
			assert.has_no.errors(function()
				config.setup({})
			end)
		end)

		it("should merge user options with defaults", function()
			config.setup({ debounce_ms = 100 })
			local cfg = config.get()
			assert.equals(100, cfg.debounce_ms)
			assert.is_true(cfg.show_file_highlights)
		end)

		it("should override boolean and string defaults", function()
			config.setup({
				show_file_highlights = false,
				show_directory_highlights = false,
				show_file_symbols = false,
				show_directory_symbols = false,
				show_ignored_files = true,
				show_ignored_directories = true,
				show_branch = true,
				branch_format = "branch:%s",
				symbol_position = "signcolumn",
			})
			local cfg = config.get()
			assert.is_false(cfg.show_file_highlights)
			assert.is_false(cfg.show_directory_highlights)
			assert.is_false(cfg.show_file_symbols)
			assert.is_false(cfg.show_directory_symbols)
			assert.is_true(cfg.show_ignored_files)
			assert.is_true(cfg.show_ignored_directories)
			assert.is_true(cfg.show_branch)
			assert.equals("branch:%s", cfg.branch_format)
			assert.equals("signcolumn", cfg.symbol_position)
		end)

		it("should deep merge nested options", function()
			config.setup({
				symbols = {
					file = { added = "A" },
				},
				highlights = {
					OilGitAdded = { fg = "#ffffff" },
				},
			})
			local cfg = config.get()
			assert.equals("A", cfg.symbols.file.added)
			assert.equals("~", cfg.symbols.file.modified)
			assert.equals("*", cfg.symbols.directory.added)
			assert.equals("#ffffff", cfg.highlights.OilGitAdded.fg)
			assert.is_not_nil(cfg.highlights.OilGitModified)
			assert.is_not_nil(cfg.highlights.OilGitModifiedStaged)
			assert.is_not_nil(cfg.highlights.OilGitModifiedUnstaged)
		end)

		it(
			"should apply legacy modified highlight to both new groups",
			function()
				config.setup({
					highlights = {
						OilGitModified = { fg = "#111111" },
					},
				})
				local cfg = config.get()

				assert.equals("#111111", cfg.highlights.OilGitModified.fg)
				assert.equals("#111111", cfg.highlights.OilGitModifiedStaged.fg)
				assert.equals(
					"#111111",
					cfg.highlights.OilGitModifiedUnstaged.fg
				)
			end
		)

		it("preserves staged overrides and legacy links", function()
			local legacy = { link = "DiffChange" }
			config.setup({
				highlights = {
					OilGitModified = legacy,
					OilGitModifiedStaged = { fg = "#112233" },
				},
			})
			local groups = config.get_raw().highlights
			assert.same(legacy, groups.OilGitModified)
			assert.same(legacy, groups.OilGitModifiedUnstaged)
			assert.same({ fg = "#112233" }, groups.OilGitModifiedStaged)
			groups.OilGitModified.link = "Other"
			assert.equals("DiffChange", groups.OilGitModifiedUnstaged.link)
			assert.equals("DiffChange", legacy.link)
		end)

		it("isolates raw configuration from options and defaults", function()
			local group = { fg = "#123456" }
			config.setup({ highlights = { Custom = group } })
			local raw = config.get_raw()
			group.fg = "#abcdef"
			assert.equals("#123456", raw.highlights.Custom.fg)
			raw.highlights.Custom.bold = true
			assert.is_nil(group.bold)

			raw.symbols.file.added = "X"
			raw.highlights.OilGitAdded.bold = true
			config.setup()
			assert.equals("+", config.get().symbols.file.added)
			assert.is_nil(config.get().highlights.OilGitAdded.bold)
			assert.is_nil(config.get().highlights.Custom)
		end)

		it("should handle debug option", function()
			config.setup({ debug = "verbose" })
			local cfg = config.get()
			assert.equals("verbose", cfg.debug)
		end)

		it("should handle ignore_gitsigns_update option", function()
			config.setup({ ignore_gitsigns_update = true })
			local cfg = config.get()
			assert.is_true(cfg.ignore_gitsigns_update)
		end)
	end)

	describe("get", function()
		it("should return readonly config", function()
			config.setup({})
			local cfg = config.get()
			assert.has_error(function()
				cfg.debounce_ms = 999
			end, "Attempt to modify read-only config")
		end)

		it("should make nested tables readonly", function()
			config.setup({})
			local cfg = config.get()
			assert.has_error(function()
				cfg.symbols.file.added = "X"
			end, "Attempt to modify read-only config")
			assert.has_error(function()
				cfg.highlights.OilGitAdded.fg = "#000000"
			end, "Attempt to modify read-only config")
		end)

		it("keeps one readonly view per configuration revision", function()
			local empty = config.get()
			config.ensure()
			local original = config.get()
			local file = original.symbols.file
			assert.is_nil(empty.symbols)
			assert.is_nil(original.nonexistent_key)
			config.ensure()
			assert.equals(original, config.get())
			assert.equals(file, config.get().symbols.file)
			assert.has_error(function()
				file.new = "X"
			end, "Attempt to modify read-only config")

			config.setup({ symbols = { file = { added = "A" } } })
			local current = config.get()
			assert.is_false(original == current)
			assert.is_false(file == current.symbols.file)
			assert.equals("A", current.symbols.file.added)
			assert.equals("+", file.added)
			assert.equals(file, original.symbols.file)
			assert.equals(current.symbols.file, config.get().symbols.file)
		end)
	end)

	describe("debug output", function()
		local notify = vim.notify

		after_each(function()
			vim.notify = notify
			package.loaded["oil-git.util"] = nil
		end)

		it("applies the active log level across setup calls", function()
			package.loaded["oil-git.util"] = nil
			local log = require("oil-git.util").debug_log
			local messages = {}
			vim.notify = function(message, ...)
				if message:find("[oil-git]", 1, true) == 1 then
					table.insert(messages, message)
				else
					notify(message, ...)
				end
			end

			log("minimal", "before setup")
			config.setup({ debug = "minimal" })
			log("verbose", "hidden")
			log("minimal", "message %d", 1)
			config.setup({ debug = "verbose" })
			log("verbose", "message %d", 2)
			config.setup()
			log("minimal", "disabled")

			local done = false
			vim.schedule(function()
				done = true
			end)
			assert.is_true(vim.wait(1000, function()
				return done
			end))
			local expected = { "[oil-git] message 1", "[oil-git] message 2" }
			assert.same(expected, messages)
		end)
	end)

	describe("ensure", function()
		it("should populate empty config with defaults", function()
			config.ensure()
			local cfg = config.get()
			assert.equals(50, cfg.debounce_ms)
			assert.is_true(cfg.show_file_symbols)
		end)

		it("should not overwrite existing config", function()
			config.setup({ debounce_ms = 200 })
			config.ensure()
			local cfg = config.get()
			assert.equals(200, cfg.debounce_ms)
		end)
	end)

	describe("default values", function()
		it("should have all required default values", function()
			config.setup({})
			local cfg = config.get()

			assert.equals(50, cfg.debounce_ms)
			assert.is_true(cfg.show_file_highlights)
			assert.is_true(cfg.show_directory_highlights)
			assert.is_true(cfg.show_file_symbols)
			assert.is_true(cfg.show_directory_symbols)
			assert.is_false(cfg.show_ignored_files)
			assert.is_false(cfg.show_ignored_directories)
			assert.is_false(cfg.show_branch)
			assert.equals(" %s", cfg.branch_format)
			assert.equals("eol", cfg.symbol_position)
			assert.is_nil(cfg.can_use_signcolumn)
			assert.is_false(cfg.ignore_gitsigns_update)
			assert.is_false(cfg.debug)

			assert.is_table(cfg.symbols.file)
			assert.is_table(cfg.symbols.directory)
			assert.is_table(cfg.highlights)
		end)

		it("should have all file and directory symbols", function()
			config.setup({})
			local cfg = config.get()

			local expected_file = {
				added = "+",
				modified = "~",
				renamed = "->",
				deleted = "D",
				copied = "C",
				conflict = "!",
				untracked = "?",
				ignored = "o",
			}
			for k, v in pairs(expected_file) do
				assert.equals(v, cfg.symbols.file[k], "file." .. k)
			end

			assert.equals("*", cfg.symbols.directory.added)
			assert.equals("!", cfg.symbols.directory.conflict)
			assert.equals("o", cfg.symbols.directory.ignored)
		end)

		it("should have all highlight groups with valid fg colors", function()
			config.setup({})
			local cfg = config.get()

			local expected_groups = {
				"OilGitAdded",
				"OilGitModified",
				"OilGitModifiedStaged",
				"OilGitModifiedUnstaged",
				"OilGitBranch",
				"OilGitRenamed",
				"OilGitDeleted",
				"OilGitCopied",
				"OilGitConflict",
				"OilGitUntracked",
				"OilGitIgnored",
			}
			for _, name in ipairs(expected_groups) do
				assert.is_table(cfg.highlights[name], name .. " missing")
				assert.matches(
					"^#%x%x%x%x%x%x$",
					cfg.highlights[name].fg,
					name .. " fg"
				)
			end
		end)
	end)
end)
