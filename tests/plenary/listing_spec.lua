local api = vim.api
local helpers = require("tests.helpers")
local status_ns = api.nvim_create_namespace("oil_git_status")
local branch_ns = api.nvim_create_namespace("oil_git_branch")

local function marks(buf, ns)
	return api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
end

local function labeled(buf, name, group)
	local lines = api.nvim_buf_get_lines(buf, 0, -1, true)
	for _, mark in ipairs(marks(buf, status_ns)) do
		local line = lines[mark[2] + 1]
		local opts = mark[4]
		if
			line
			and opts.hl_group == group
			and line:sub(mark[3] + 1, opts.end_col) == name
		then
			return true
		end
	end
	return false
end

describe("Oil listing lifecycle", function()
	local repo, plugin, process, run

	before_each(function()
		helpers.reset_oil_git_modules()
		plugin = require("oil-git")
		process = require("oil-git.process")
		run = process.run
		repo = helpers.create_temp_git_repo()
	end)

	after_each(function()
		process.run = run
		helpers.close_oil_buffers()
		helpers.cleanup(repo)
	end)

	it(
		"retains staged changes while excluding ignored-only directories",
		function()
			helpers.create_and_commit_file(repo, "new/debug.log", "tracked")
			helpers.git(repo, "rm", "--cached", "new/debug.log")
			helpers.create_gitignore(repo, { "*.log" })
			helpers.create_file(repo, "new/logs/debug.log")
			helpers.create_file(repo, "new/mixed/debug.log")
			helpers.create_file(repo, "new/mixed/source")
			local buf = helpers.open_oil(repo .. "/new", "debug.log")
			assert.is_true(helpers.wait_for(function()
				return labeled(buf, "debug.log", "OilGitDeleted")
					and labeled(buf, "mixed/", "OilGitUntracked")
			end))
			assert.equals(2, helpers.count_extmarks(buf))
			plugin.setup({ show_ignored_directories = true })
			assert.is_true(helpers.wait_for(function()
				return labeled(buf, "logs/", "OilGitIgnored")
			end))
			assert.is_true(labeled(buf, "mixed/", "OilGitUntracked"))
			assert.is_true(labeled(buf, "debug.log", "OilGitDeleted"))
		end
	)

	it(
		"handles a listing replaced entirely by drafts without new Git jobs",
		function()
			helpers.create_file(repo, "new/source")
			plugin.setup({ debounce_ms = 1 })
			local buf = helpers.open_oil(repo .. "/new", "source")
			assert.is_true(helpers.wait_for(function()
				return labeled(buf, "source", "OilGitUntracked")
			end))
			local queries = 0
			process.run = function(...)
				queries = queries + 1
				return run(...)
			end
			local line = api.nvim_buf_get_lines(buf, 0, 1, true)[1]
			api.nvim_buf_set_lines(
				buf,
				0,
				1,
				true,
				{ (line:gsub("source$", "edit")) }
			)
			assert.is_true(helpers.wait_for(function()
				return labeled(buf, "edit", "OilGitUntracked")
			end))
			api.nvim_buf_set_lines(buf, 0, 1, true, { "new entry" })
			assert.is_true(helpers.wait_for(function()
				return helpers.count_extmarks(buf) == 0
			end))
			assert.equals(0, queries)
		end
	)

	it("drops old marks if a different Git root fails", function()
		helpers.create_file(repo, "new/source")
		plugin.setup({ show_branch = true })
		local buf = helpers.open_oil(repo .. "/new", "source")
		assert.is_true(helpers.wait_for(function()
			return labeled(buf, "source", "OilGitUntracked")
				and #marks(buf, branch_ns) == 1
		end))
		helpers.create_file(repo, "new/.git", "invalid")
		plugin.refresh()
		assert.is_true(helpers.wait_for(function()
			return #marks(buf, branch_ns) == 0
				and helpers.count_extmarks(buf) == 0
		end))
	end)

	it(
		"does not restart an invalidated status job in branch-only mode",
		function()
			local release, calls = nil, 0
			process.run = function(dir, args, callback)
				if args[1] == "status" then
					calls = calls + 1
					release = callback
					return
				end
				run(dir, args, callback)
			end
			helpers.create_file(repo, "source")
			plugin.setup({ show_ignored_files = true })
			local buf = helpers.open_oil(repo, "source")
			assert.is_true(helpers.wait_for(function()
				return release ~= nil
			end))
			plugin.setup({
				show_branch = true,
				symbol_position = "none",
				show_file_highlights = false,
				show_directory_highlights = false,
			})
			assert.is_true(helpers.wait_for(function()
				return #marks(buf, branch_ns) == 1
			end))
			plugin.refresh()
			release("?? source\0")
			local found
			require("oil-git.git").get_root_async(repo, function(root)
				found = root
			end)
			assert.is_true(helpers.wait_for(function()
				return found == repo
			end))
			assert.equals(1, calls)
			assert.equals(0, helpers.count_extmarks(buf))
		end
	)
end)
