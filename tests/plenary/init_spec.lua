describe("init", function()
	local oil_git
	local helpers = require("tests.helpers")

	before_each(function()
		helpers.reset_oil_git_modules()
		oil_git = require("oil-git")
	end)

	describe("setup", function()
		it("should accept nil and empty options", function()
			assert.has_no.errors(function()
				oil_git.setup(nil)
			end)
			helpers.reset_oil_git_modules()
			oil_git = require("oil-git")
			assert.has_no.errors(function()
				oil_git.setup({})
			end)
		end)

		it("should mark as configured after setup", function()
			assert.is_false(oil_git._is_configured())
			oil_git.setup({})
			assert.is_true(oil_git._is_configured())
		end)

		it("should apply custom options", function()
			oil_git.setup({
				debounce_ms = 200,
				symbols = { file = { added = "A" } },
				highlights = { OilGitAdded = { fg = "#123456" } },
			})
			local config = require("oil-git.config")
			local cfg = config.get()
			assert.equals(200, cfg.debounce_ms)
			assert.equals("A", cfg.symbols.file.added)
			assert.equals("#123456", cfg.highlights.OilGitAdded.fg)
		end)
	end)

	describe("autocmds", function()
		it(
			"should create OilGitStatus augroup with expected autocmds",
			function()
				oil_git.setup({})

				local autocmds =
					vim.api.nvim_get_autocmds({ group = "OilGitStatus" })
				assert.is_true(#autocmds > 0)

				local events = {}
				for _, ac in ipairs(autocmds) do
					events[ac.event] = true
				end

				assert.is_true(events["BufEnter"], "BufEnter autocmd missing")
				assert.is_true(events["TermClose"], "TermClose autocmd missing")
				assert.is_true(events["User"], "User autocmd missing")
			end
		)

		it("should create autocmds for oil://* pattern", function()
			oil_git.setup({})

			local events_to_check = { "BufEnter", "BufUnload", "BufWipeout" }
			for _, event in ipairs(events_to_check) do
				local autocmds = vim.api.nvim_get_autocmds({
					group = "OilGitStatus",
					event = event,
				})

				local found = false
				for _, ac in ipairs(autocmds) do
					if ac.pattern == "oil://*" then
						found = true
						assert.is_function(ac.callback)
						break
					end
				end
				assert.is_true(found, event .. " autocmd for oil://* not found")
			end
		end)

		it("should clear existing autocmds on re-init", function()
			oil_git.setup({})
			local first_count =
				#vim.api.nvim_get_autocmds({ group = "OilGitStatus" })

			helpers.reset_oil_git_modules()
			oil_git = require("oil-git")
			oil_git.setup({})
			local second_count =
				#vim.api.nvim_get_autocmds({ group = "OilGitStatus" })

			assert.equals(first_count, second_count)
		end)

		it(
			"should include GitSignsUpdate in User autocmd by default",
			function()
				oil_git.setup({})

				local autocmds = vim.api.nvim_get_autocmds({
					group = "OilGitStatus",
					event = "User",
				})

				local has_gitsigns = false
				for _, ac in ipairs(autocmds) do
					if ac.pattern and ac.pattern:find("GitSignsUpdate") then
						has_gitsigns = true
						break
					end
				end
				assert.is_true(
					has_gitsigns,
					"GitSignsUpdate should be in User autocmd patterns"
				)
			end
		)

		it(
			"should exclude GitSignsUpdate when ignore_gitsigns_update is true",
			function()
				oil_git.setup({ ignore_gitsigns_update = true })

				local autocmds = vim.api.nvim_get_autocmds({
					group = "OilGitStatus",
					event = "User",
				})

				local has_gitsigns = false
				for _, ac in ipairs(autocmds) do
					if ac.pattern and ac.pattern:find("GitSignsUpdate") then
						has_gitsigns = true
						break
					end
				end
				assert.is_false(
					has_gitsigns,
					"GitSignsUpdate should NOT be in User autocmd patterns"
				)
			end
		)
	end)

	describe("highlight groups", function()
		it("should create all highlight groups on setup", function()
			oil_git.setup({})

			local groups = {
				"OilGitAdded",
				"OilGitModified",
				"OilGitModifiedStaged",
				"OilGitModifiedUnstaged",
				"OilGitBranch",
				"OilGitDeleted",
				"OilGitRenamed",
				"OilGitUntracked",
				"OilGitIgnored",
				"OilGitConflict",
				"OilGitCopied",
			}
			for _, group in ipairs(groups) do
				assert.equals(
					1,
					vim.fn.hlexists(group),
					group .. " should exist"
				)
			end
		end)

		describe("colorscheme changes", function()
			local colorscheme
			local added_hl

			before_each(function()
				colorscheme = vim.g.colors_name or "default"
				added_hl = helpers.get_highlight("OilGitAdded")
			end)

			after_each(function()
				vim.cmd.colorscheme(colorscheme)
				vim.api.nvim_set_hl(0, "OilGitAdded", added_hl)
			end)

			it("should restore configured colors after a change", function()
				vim.api.nvim_set_hl(0, "OilGitAdded", {})
				oil_git.setup({
					highlights = { OilGitAdded = { fg = "#123456" } },
				})

				vim.cmd("colorscheme default")

				local hl = helpers.get_highlight("OilGitAdded")
				assert.equals(0x123456, hl.fg)
			end)
		end)
	end)

	describe("refresh", function()
		it("should work before and after initialization", function()
			assert.has_no.errors(function()
				oil_git.refresh()
			end)

			oil_git.setup({})
			assert.has_no.errors(function()
				oil_git.refresh()
			end)
		end)
	end)

	describe("deferred initialization", function()
		it("should return true when already initialized", function()
			oil_git.setup({})
			local result = oil_git.init()
			assert.is_true(result)
		end)

		it("should return true when oil is available", function()
			if pcall(require, "oil") then
				local result = oil_git.init()
				assert.is_true(result)
			end
		end)

		it("should expose _is_initialized correctly", function()
			assert.is_false(oil_git._is_initialized())
			oil_git.setup({})
			assert.is_true(oil_git._is_initialized())
		end)

		it(
			"should return false and create deferred autocmds when oil unavailable",
			function()
				helpers.reset_oil_git_modules()

				local util = require("oil-git.util")
				local original = util.is_oil_available
				util.is_oil_available = function()
					return false
				end

				oil_git = require("oil-git")

				local result = oil_git.init()
				assert.is_false(result)
				assert.is_false(oil_git._is_initialized())

				local autocmds =
					vim.api.nvim_get_autocmds({ group = "OilGitDeferredInit" })
				assert.is_true(
					#autocmds > 0,
					"Deferred init autocmds should exist"
				)

				local has_filetype = false
				local has_oil_enter = false
				local has_lazy_load = false
				for _, ac in ipairs(autocmds) do
					if ac.event == "FileType" and ac.pattern == "oil" then
						has_filetype = true
					end
					if ac.event == "User" and ac.pattern == "OilEnter" then
						has_oil_enter = true
					end
					if ac.event == "User" and ac.pattern == "LazyLoad" then
						has_lazy_load = true
					end
				end

				assert.is_true(
					has_filetype,
					"FileType oil autocmd should exist"
				)
				assert.is_true(
					has_oil_enter,
					"User OilEnter autocmd should exist"
				)
				assert.is_true(
					has_lazy_load,
					"User LazyLoad autocmd should exist"
				)

				util.is_oil_available = original
				pcall(vim.api.nvim_del_augroup_by_name, "OilGitDeferredInit")
			end
		)

		it("should not create duplicate deferred autocmds", function()
			helpers.reset_oil_git_modules()

			local util = require("oil-git.util")
			local original = util.is_oil_available
			util.is_oil_available = function()
				return false
			end

			oil_git = require("oil-git")

			oil_git.init()
			oil_git.init()
			oil_git.init()

			local autocmds =
				vim.api.nvim_get_autocmds({ group = "OilGitDeferredInit" })
			assert.equals(3, #autocmds)

			util.is_oil_available = original
			pcall(vim.api.nvim_del_augroup_by_name, "OilGitDeferredInit")
		end)

		it("should clear deferred autocmds when init succeeds", function()
			helpers.reset_oil_git_modules()

			local util = require("oil-git.util")
			local original = util.is_oil_available
			local call_count = 0

			util.is_oil_available = function()
				call_count = call_count + 1
				return call_count > 1
			end

			oil_git = require("oil-git")

			local result1 = oil_git.init()
			assert.is_false(result1)

			local autocmds_before =
				vim.api.nvim_get_autocmds({ group = "OilGitDeferredInit" })
			assert.is_true(#autocmds_before > 0)

			local result2 = oil_git.init()
			assert.is_true(result2)

			local ok, autocmds_after = pcall(
				vim.api.nvim_get_autocmds,
				{ group = "OilGitDeferredInit" }
			)
			if ok then
				assert.equals(0, #autocmds_after)
			end

			util.is_oil_available = original
		end)
	end)

	describe("refreshing visible worktrees", function()
		local api = vim.api
		local repo, buf
		local ns = api.nvim_create_namespace("oil_git_status")

		local function wait_group(group)
			assert.is_true(
				helpers.wait_for(function()
					local marks = api.nvim_buf_get_extmarks(buf, ns, 0, -1, {
						details = true,
					})
					return #marks == 1 and marks[1][4].hl_group == group
				end),
				group
			)
		end

		before_each(function()
			repo = helpers.create_temp_git_repo()
			helpers.create_file(repo, "test.lua", "one")
			oil_git.setup()
			buf = helpers.open_oil(repo, "test.lua")
			wait_group("OilGitUntracked")
		end)

		after_each(function()
			vim.cmd("silent! only!")
			helpers.close_oil_buffers()
			local file = vim.fn.bufnr(repo .. "/test.lua")
			if file ~= -1 then
				api.nvim_buf_delete(file, { force = true })
			end
			helpers.cleanup(repo)
		end)

		it("forces fresh status within the cache TTL", function()
			helpers.stage_file(repo, "test.lua")
			oil_git.refresh()
			wait_group("OilGitAdded")
		end)

		it("refreshes a non-current split after a file write", function()
			helpers.stage_file(repo, "test.lua")
			helpers.commit(repo, "initial")
			vim.cmd("vsplit " .. vim.fn.fnameescape(repo .. "/test.lua"))
			api.nvim_buf_set_lines(0, 0, -1, false, { "two" })
			vim.cmd("silent write")
			wait_group("OilGitModifiedUnstaged")
			helpers.stage_file(repo, "test.lua")
			api.nvim_exec_autocmds("User", {
				pattern = "GitSignsUpdate",
				data = { buffer = api.nvim_get_current_buf() },
			})
			wait_group("OilGitModifiedStaged")
		end)

		it("targets the OilEnter payload, not the focused buffer", function()
			vim.cmd("vnew")
			helpers.stage_file(repo, "test.lua")
			require("oil-git.git").invalidate_cache()
			api.nvim_exec_autocmds("User", {
				pattern = "OilEnter",
				data = { buf = buf },
			})
			wait_group("OilGitAdded")
			assert.equals(0, helpers.count_extmarks(0))
		end)

		it(
			"reconfigures event subscriptions without resetting modules",
			function()
				oil_git.setup({ ignore_gitsigns_update = true })
				assert.equals(
					0,
					vim.fn.exists("#OilGitStatus#User#GitSignsUpdate")
				)
				oil_git.setup({ ignore_gitsigns_update = false })
				helpers.stage_file(repo, "test.lua")
				api.nvim_exec_autocmds("User", { pattern = "GitSignsUpdate" })
				wait_group("OilGitAdded")
			end
		)

		for _, event in ipairs({ "TermClose", "FocusGained" }) do
			it("refreshes on " .. event .. " from another split", function()
				vim.cmd("vnew")
				helpers.stage_file(repo, "test.lua")
				api.nvim_exec_autocmds(event, { group = "OilGitStatus" })
				wait_group("OilGitAdded")
			end)
		end
	end)
end)
