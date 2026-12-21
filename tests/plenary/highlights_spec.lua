describe("highlights", function()
	local helpers = require("tests.helpers")
	local oil = require("oil")
	local api = vim.api
	local uv = vim.uv or vim.loop
	local plugin, highlights, repo
	local status_ns = api.nvim_create_namespace("oil_git_status")
	local branch_ns = api.nvim_create_namespace("oil_git_branch")
	local get_entry = oil.get_entry_on_line
	local set_mark = api.nvim_buf_set_extmark
	local clear_ns = api.nvim_buf_clear_namespace
	local hrtime, spawn = uv.hrtime, uv.spawn

	local function marks(buf, ns)
		return api.nvim_buf_get_extmarks(buf, ns or status_ns, 0, -1, {
			details = true,
		})
	end

	local function sign_text(buf)
		if vim.fn.has("nvim-0.9") == 1 then
			return vim.trim(marks(buf)[1][4].sign_text)
		end
		-- Neovim 0.8 renders signs but omits them from extmark details.
		vim.cmd("redraw")
		local pos = vim.fn.win_screenpos(0)
		return vim.fn.screenstring(pos[1], pos[2])
	end

	local function marked_names(buf)
		local result = {}
		local lines = api.nvim_buf_get_lines(buf, 0, -1, true)
		for _, mark in ipairs(marks(buf)) do
			local line = lines[mark[2] + 1]
			if line then
				local name = line:sub(mark[3] + 1, mark[4].end_col)
				result[name] = mark[4].hl_group
			end
		end
		return result
	end

	local function expect_names(buf, expected)
		local ready = helpers.wait_for(function()
			return vim.deep_equal(expected, marked_names(buf))
		end)
		assert.same(expected, marked_names(buf))
		assert.is_true(ready)
	end

	local function open_file(opts)
		helpers.create_file(repo, "file.lua", "initial")
		plugin.setup(opts)
		local buf = helpers.open_oil(repo, "file.lua")
		expect_names(buf, { ["file.lua"] = "OilGitUntracked" })
		return buf
	end

	before_each(function()
		helpers.reset_oil_git_modules()
		plugin = require("oil-git")
		highlights = require("oil-git.highlights")
	end)

	after_each(function()
		uv.hrtime, uv.spawn = hrtime, spawn
		oil.get_entry_on_line = get_entry
		api.nvim_buf_set_extmark = set_mark
		api.nvim_buf_clear_namespace = clear_ns
		vim.cmd("silent! only!")
		helpers.close_oil_buffers()
		helpers.cleanup(repo)
	end)

	describe("highlight groups", function()
		it("restores cleared groups and preserves user colors", function()
			api.nvim_set_hl(0, "OilGitAdded", { fg = "#123456" })
			plugin.setup()
			assert.equals(0x123456, helpers.get_highlight("OilGitAdded").fg)
			vim.cmd("hi clear OilGitAdded")
			assert.is_nil(helpers.get_highlight("OilGitAdded").fg)
			highlights.setup()
			assert.is_not_nil(helpers.get_highlight("OilGitAdded").fg)
		end)

		it("preserves terminal colors and links with matching RGB", function()
			api.nvim_set_hl(0, "OilGitAdded", {})
			api.nvim_set_hl(0, "OilGitRenamed", {})
			plugin.setup()
			api.nvim_set_hl(0, "OilGitAdded", { fg = "#a6e3a1", ctermfg = 4 })
			api.nvim_set_hl(0, "ProviderColor", { fg = "#cba6f7" })
			api.nvim_set_hl(0, "OilGitRenamed", { link = "ProviderColor" })
			plugin.setup({ highlights = { OilGitRenamed = { fg = "#123456" } } })
			local id = vim.fn.hlID
			assert.equals(
				"4",
				vim.fn.synIDattr(id("OilGitAdded"), "fg", "cterm")
			)
			assert.equals(
				id("ProviderColor"),
				vim.fn.synIDtrans(id("OilGitRenamed"))
			)
		end)

		it("updates plugin-owned colors on repeated setup", function()
			api.nvim_set_hl(0, "OilGitBranch", {})
			plugin.setup()
			plugin.setup({ highlights = { OilGitBranch = { fg = "#123456" } } })
			assert.equals(0x123456, helpers.get_highlight("OilGitBranch").fg)
			api.nvim_set_hl(0, "OilGitBranch", { fg = "#223344" })
			plugin.setup()
			assert.equals(0x223344, helpers.get_highlight("OilGitBranch").fg)
		end)
	end)

	describe("Oil rendering", function()
		before_each(function()
			repo = helpers.create_temp_git_repo()
		end)

		it("leaves unchanged rows and branch untouched on refresh", function()
			local buf = open_file({ show_branch = true })
			assert.is_true(helpers.wait_for(function()
				return #marks(buf, branch_ns) == 1
			end))
			local reads, writes, clears = 0, 0, 0
			oil.get_entry_on_line = function(...)
				reads = reads + 1
				return get_entry(...)
			end
			api.nvim_buf_set_extmark = function(b, ns, ...)
				if ns == status_ns or ns == branch_ns then
					writes = writes + 1
				end
				return set_mark(b, ns, ...)
			end
			api.nvim_buf_clear_namespace = function(b, ns, ...)
				if ns == status_ns or ns == branch_ns then
					clears = clears + 1
				end
				return clear_ns(b, ns, ...)
			end
			for _ = 1, 10 do
				highlights.apply(buf)
			end
			assert.same({ 0, 0, 0 }, { reads, writes, clears })
			helpers.stage_file(repo, "file.lua")
			plugin.refresh()
			expect_names(buf, { ["file.lua"] = "OilGitAdded" })
			assert.same({ 0, 1, 0 }, { reads, writes, clears })
		end)

		it(
			"paints visible rows first and stops pending work on wipe",
			function()
				for i = 1, 384 do
					helpers.create_file(repo, ("%03d"):format(i))
				end
				local buf = helpers.open_oil(repo, "384")
				assert.is_true(helpers.wait_for(function()
					return helpers.count_extmarks(buf) == 384
				end))
				vim.cmd("normal! Gzb")
				vim.cmd("redraw")
				local timers = #vim.fn.timer_info()
				plugin.setup({ symbols = { file = { untracked = "U" } } })
				local elapsed = 0
				uv.hrtime = function()
					elapsed = elapsed + 100000000
					return elapsed
				end
				highlights.apply(buf)
				uv.hrtime = hrtime
				local during = marks(buf)
				assert.equals(" U", during[384][4].virt_text[1][1])
				assert.equals(" ?", during[1][4].virt_text[1][1])
				assert.equals(timers + 1, #vim.fn.timer_info())
				api.nvim_buf_delete(buf, { force = true })
				assert.equals(timers, #vim.fn.timer_info())
			end
		)

		it("skips status collection in branch-only mode", function()
			helpers.create_file(repo, "untracked.txt")
			local calls = 0
			uv.spawn = function(cmd, opts, cb)
				if cmd == "git" and vim.tbl_contains(opts.args, "status") then
					calls = calls + 1
				end
				return spawn(cmd, opts, cb)
			end
			plugin.setup({
				show_branch = true,
				show_file_highlights = false,
				show_directory_highlights = false,
				symbol_position = "none",
			})
			local buf = helpers.open_oil(repo, "untracked.txt")
			assert.is_true(helpers.wait_for(function()
				return #marks(buf, branch_ns) == 1
			end))
			assert.equals(0, calls)
			assert.equals(0, #marks(buf))
			plugin.setup()
			expect_names(buf, { ["untracked.txt"] = "OilGitUntracked" })
			assert.equals(1, calls)
		end)

		it("changes one row without replacing its neighbors", function()
			helpers.create_file(repo, "other.txt", "other")
			helpers.create_file(repo, "sample.txt", "before")
			local buf = helpers.open_oil(repo, "sample.txt")
			expect_names(buf, {
				["other.txt"] = "OilGitUntracked",
				["sample.txt"] = "OilGitUntracked",
			})
			local before = marks(buf)
			helpers.stage_file(repo, "sample.txt")
			plugin.refresh()
			expect_names(buf, {
				["other.txt"] = "OilGitUntracked",
				["sample.txt"] = "OilGitAdded",
			})
			local after = marks(buf)
			assert.same(before[1], after[1])
			assert.equals(before[2][1], after[2][1])
			assert.equals(" +", after[2][4].virt_text[1][1])
		end)

		it(
			"keeps correct marks on failure and ignores late completions",
			function()
				local buf = open_file()
				local git = require("oil-git.git")
				local original = git.get_status_async
				local callbacks = {}
				git.get_status_async = function(_, callback)
					table.insert(callbacks, callback)
				end
				highlights.apply(buf)
				highlights.apply(buf)
				git.get_status_async = original
				callbacks[2](nil, nil, nil, "read failed")
				callbacks[1]({}, nil, repo)
				assert.equals("OilGitUntracked", marks(buf)[1][4].hl_group)
				helpers.stage_file(repo, "file.lua")
				helpers.commit(repo, "clean")
				plugin.refresh()
				assert.is_true(helpers.wait_for(function()
					return #marks(buf) == 0
				end))
			end
		)

		it(
			"matches exact filename bytes, directory suffixes and links",
			function()
				helpers.create_file(repo, "0", "zero")
				helpers.create_file(repo, "dir/a", "x")
				helpers.create_file(repo, "文 space", "unicode")
				assert(uv.fs_symlink("0", repo .. "/alias"))
				local buf = helpers.open_oil(repo, "alias")
				expect_names(buf, {
					["0"] = "OilGitUntracked",
					["dir/"] = "OilGitUntracked",
					["文 space"] = "OilGitUntracked",
					alias = "OilGitUntracked",
				})
				local lines = api.nvim_buf_get_lines(buf, 0, -1, true)
				for _, mark in ipairs(marks(buf)) do
					local line = lines[mark[2] + 1]
					if
						line:sub(-2) == " 0" and not line:find(" -> ", 1, true)
					then
						assert.equals(#line - 1, mark[3])
					end
				end
			end
		)

		it("follows pending edits, ignoring new unsaved entries", function()
			local buf = open_file({ debounce_ms = 1 })
			local line = api.nvim_buf_get_lines(buf, 0, 1, true)[1]
			local renamed = line:gsub("file%.lua$", "other.lua")
			api.nvim_buf_set_lines(buf, 0, 1, true, { "new.lua", renamed })
			expect_names(buf, { ["other.lua"] = "OilGitUntracked" })
			assert.equals(1, marks(buf)[1][2])
			assert.equals(1, #marks(buf))
		end)

		it("tracks untracked and ignored descendants in both modes", function()
			helpers.create_gitignore(repo, { "*.log", "cache/" })
			helpers.create_file(repo, "new/debug.log", "log")
			helpers.create_file(repo, "new/cache/a", "ignored")
			helpers.create_file(repo, "new/source", "visible")
			local buf = helpers.open_oil(repo .. "/new", "source")
			expect_names(buf, { source = "OilGitUntracked" })
			for _, show in ipairs({
				{ true, false },
				{ true, true },
				{ false, true },
				{ false, false },
			}) do
				plugin.setup({
					show_ignored_files = show[1],
					show_ignored_directories = show[2],
				})
				local expected = { source = "OilGitUntracked" }
				if show[1] then
					expected["debug.log"] = "OilGitIgnored"
				end
				if show[2] then
					expected["cache/"] = "OilGitIgnored"
				end
				expect_names(buf, expected)
			end
		end)

		it("keeps branch visibility independent of clean status", function()
			helpers.create_and_commit_file(repo, "file.lua", "test")
			local buf = helpers.open_oil(repo, "file.lua")
			assert.equals(0, #marks(buf, branch_ns))
			plugin.setup({ show_branch = true, branch_format = "branch: %s" })
			assert.is_true(helpers.wait_for(function()
				return #marks(buf, branch_ns) == 1
			end))
			local branch =
				vim.trim(helpers.git(repo, "symbolic-ref", "--short", "HEAD"))
			local text = marks(buf, branch_ns)[1][4].virt_text[1]
			assert.same({ " branch: " .. branch, "OilGitBranch" }, text)
			assert.equals(0, #marks(buf))
			plugin.setup()
			assert.is_true(helpers.wait_for(function()
				return #marks(buf, branch_ns) == 0
			end))
		end)

		it("clears only the selected buffer in shared namespaces", function()
			helpers.create_file(repo, "one/a", "one")
			helpers.create_file(repo, "two/b", "two")
			local a = helpers.open_oil(repo .. "/one", "a")
			expect_names(a, { a = "OilGitUntracked" })
			vim.cmd("vnew")
			local b = helpers.open_oil(repo .. "/two", "b")
			expect_names(b, { b = "OilGitUntracked" })
			highlights.clear(a)
			assert.equals(0, #marks(a))
			assert.equals(1, #marks(b))
			api.nvim_buf_delete(a, { force = true })
			highlights.clear(a)
			assert.equals(1, #marks(b))
		end)

		it("restores signs before the first redraw on warm re-entry", function()
			helpers.create_file(repo, "sub/child", "inside")
			plugin.setup({
				symbol_position = "signcolumn",
				can_use_signcolumn = function()
					return "yes:2"
				end,
			})
			local parent = helpers.open_oil(repo, "sub")
			expect_names(parent, { ["sub/"] = "OilGitUntracked" })
			local child = helpers.open_oil(repo .. "/sub", "child")
			expect_names(child, { child = "OilGitUntracked" })

			local updates = 0
			api.nvim_buf_set_extmark = function(buf, ns, ...)
				if ns == status_ns and buf == parent then
					updates = updates + 1
				end
				return set_mark(buf, ns, ...)
			end
			oil.open(repo)
			assert.equals(parent, api.nvim_get_current_buf())
			assert.equals("yes:2", vim.wo.signcolumn)
			assert.equals("*", sign_text(parent))
			highlights.apply(parent)
			assert.equals(0, updates)
		end)

		it("reconciles varying sign policies without a text change", function()
			local value = false
			local calls = 0
			local buf = open_file({
				symbol_position = "signcolumn",
				can_use_signcolumn = function()
					calls = calls + 1
					return value
				end,
			})
			assert.is_true(calls > 0)
			assert.equals(" ?", marks(buf)[1][4].virt_text[1][1])
			assert.equals("no", vim.wo.signcolumn)
			value = true
			highlights.apply(buf)
			assert.equals("yes", vim.wo.signcolumn)
			assert.equals("?", sign_text(buf))
			value = "invalid"
			highlights.apply(buf)
			assert.equals("no", vim.wo.signcolumn)
			assert.equals(" ?", marks(buf)[1][4].virt_text[1][1])
		end)

		it(
			"restores the original option in splits created after rendering",
			function()
				open_file({
					symbol_position = "signcolumn",
					can_use_signcolumn = function()
						return "yes:2"
					end,
				})
				local one = api.nvim_get_current_win()
				vim.cmd("split")
				local two = api.nvim_get_current_win()
				assert.equals("yes:2", vim.wo[two].signcolumn)
				plugin.setup({ symbol_position = "none" })
				assert.is_true(helpers.wait_for(function()
					return vim.wo[one].signcolumn == "no"
						and vim.wo[two].signcolumn == "no"
				end))
			end
		)

		it("falls back to Oil policy when the callback fails", function()
			local called
			local buf = open_file({
				symbol_position = "signcolumn",
				can_use_signcolumn = function(b)
					called = b
					error("callback error")
				end,
			})
			assert.equals(buf, called)
			assert.equals(" ?", marks(buf)[1][4].virt_text[1][1])
		end)

		it(
			"restores per-window sign columns without overwriting user changes",
			function()
				local buf = open_file()
				local first = api.nvim_get_current_win()
				vim.cmd("split")
				local second = api.nvim_get_current_win()
				vim.wo[first].signcolumn = "yes:3"
				vim.wo[second].signcolumn = "auto:1-3"
				plugin.setup({
					symbol_position = "signcolumn",
					symbols = { file = { untracked = "文a" } },
					can_use_signcolumn = function()
						return "yes:2"
					end,
				})
				assert.is_true(helpers.wait_for(function()
					return vim.wo[first].signcolumn == "yes:2"
						and vim.wo[second].signcolumn == "yes:2"
				end))
				assert.equals("文", sign_text(buf))
				vim.wo[second].signcolumn = "yes:5"
				plugin.setup({ symbol_position = "none" })
				assert.is_true(helpers.wait_for(function()
					return vim.wo[first].signcolumn == "yes:3"
				end))
				assert.equals("yes:5", vim.wo[second].signcolumn)
				local details = marks(buf)[1][4]
				assert.is_nil(details.sign_text)
				assert.is_nil(details.virt_text)
			end
		)
	end)
end)
