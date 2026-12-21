local helpers = require("tests.helpers")
local uv = vim.uv or vim.loop
local spawn, stat, now, hrtime = uv.spawn, uv.fs_stat, uv.now, uv.hrtime

local function wait_for(condition)
	assert.is_true(helpers.wait_for(condition), "Git callback timed out")
end

local function await(method, ...)
	local result
	local args = { ... }
	args[#args + 1] = function(...)
		result = { ... }
	end
	method(unpack(args))
	wait_for(function()
		return result ~= nil
	end)
	return unpack(result, 1, 4)
end

local function watch_git()
	local calls = { status = {}, branch = {}, ignore = {}, probes = 0 }
	local commands = {
		status = calls.status,
		["symbolic-ref"] = calls.branch,
		["ls-files"] = calls.ignore,
	}
	uv.spawn = function(command, opts, callback)
		if command == "git" then
			local args = opts.args
			local list = commands[args[1]] or commands[args[2]]
			if list then
				list[#list + 1] = args
			end
		end
		return spawn(command, opts, callback)
	end
	uv.fs_stat = function(name, callback)
		if name:sub(-4) == ".git" then
			calls.probes = calls.probes + 1
		end
		return stat(name, callback)
	end
	return calls
end

describe("git", function()
	local git, config, path, trie, process, run, dirs

	before_each(function()
		helpers.reset_oil_git_modules()
		config = require("oil-git.config")
		config.setup({ debug = false })
		git = require("oil-git.git")
		path = require("oil-git.path")
		trie = require("oil-git.trie")
		process = require("oil-git.process")
		run = process.run
		dirs = {}
	end)

	after_each(function()
		uv.spawn, uv.fs_stat, uv.now, uv.hrtime = spawn, stat, now, hrtime
		process.run = run
		for _, dir in ipairs(dirs) do
			helpers.cleanup(dir)
		end
	end)

	local function repository()
		local dir = helpers.create_temp_git_repo()
		dirs[#dirs + 1] = dir
		return dir
	end

	local function directory()
		local dir = vim.fn.tempname()
		vim.fn.mkdir(dir, "p")
		dirs[#dirs + 1] = dir
		return dir
	end

	local function status(dir)
		local files, tree, root, err = await(git.get_status_async, dir)
		assert.is_nil(err)
		assert.is_table(files)
		assert.is_table(tree)
		assert.is_string(root)
		return files, tree, root
	end

	local function hold_queries()
		local jobs = {}
		process.run = function(_, _, callback)
			jobs[#jobs + 1] = callback
		end
		return function(index)
			wait_for(function()
				return #jobs >= index
			end)
			assert.equals(index, #jobs)
			return jobs[index]
		end
	end

	it("finds the closest .git file or directory in both APIs", function()
		local repo = repository()
		helpers.create_and_commit_file(repo, "file", "initial")
		local linked = directory()
		helpers.git(repo, "worktree", "add", "--detach", linked, "HEAD")
		local nested = path.join(linked, "nested")
		helpers.git(linked, "init", nested)
		helpers.create_directory(nested, "src/deep")
		local sub = path.join(nested, "src", "deep")
		for _, case in ipairs({
			{ repo, repo, "finddir" },
			{ linked, linked, "findfile" },
			{ sub .. path.sep, nested, "finddir" },
		}) do
			local root, method, err = git.get_root(case[1])
			assert.is_nil(err)
			assert.equals(case[2], root)
			assert.equals(case[3], method)
			assert.equals(root, await(git.get_root_async, case[1]))
			local _, _, reported = status(case[1])
			assert.equals(root, reported)
		end
	end)

	it("shares negative roots and invalidates them on file writes", function()
		local dir = directory()
		local root, method, err = git.get_root(dir)
		assert.is_nil(root)
		assert.is_nil(method)
		assert.is_nil(err)
		local calls = watch_git()
		local files, tree, found, failure = await(git.get_status_async, dir)
		assert.same({}, files)
		assert.is_nil(tree)
		assert.is_nil(found)
		assert.is_nil(failure)
		local probes = calls.probes
		local branch, branch_root, branch_err = await(git.get_branch_async, dir)
		assert.is_nil(branch)
		assert.is_nil(branch_root)
		assert.is_nil(branch_err)
		assert.is_nil(await(git.get_root_async, dir))
		assert.equals(probes, calls.probes)
		assert.equals(0, #calls.status + #calls.branch)
		helpers.git(dir, "init")
		helpers.create_file(dir, "new", "changed")
		local name = path.join(dir, "new")
		git.invalidate_cache(name)
		assert.equals("??", status(dir)[name])
	end)

	it("does not cache root probe failures as non-repositories", function()
		local repo = repository()
		uv.fs_stat = function(_, callback)
			callback("EACCES: permission denied")
			return true
		end
		local files, _, _, err = await(git.get_status_async, repo)
		assert.is_nil(files)
		assert.matches("EACCES", err)
		uv.fs_stat = stat
		assert.same({}, status(repo))
	end)

	it("rejects a missing directory even under a valid repository", function()
		local missing = path.join(repository(), "deleted")
		local files, _, root, err = await(git.get_status_async, missing)
		assert.is_nil(files)
		assert.is_nil(root)
		assert.matches("ENOENT", err)
	end)

	it("refreshes branch and falls back to the detached HEAD hash", function()
		local repo = repository()
		helpers.create_and_commit_file(repo, "file.lua", "content")
		local expected = helpers.git(repo, "symbolic-ref", "--short", "HEAD")
		local branch, root, err = await(git.get_branch_async, repo)
		assert.equals(vim.trim(expected), branch)
		assert.equals(repo, root)
		assert.is_nil(err)
		helpers.git(repo, "checkout", "-b", "feature")
		git.invalidate_cache(repo)
		assert.equals("feature", await(git.get_branch_async, repo))
		helpers.git(repo, "checkout", "--detach", "HEAD")
		git.invalidate_cache()
		local hash = helpers.git(repo, "rev-parse", "--short", "HEAD")
		assert.equals(vim.trim(hash), await(git.get_branch_async, repo))
	end)

	it("distinguishes a failed Git command from a clean snapshot", function()
		local repo = directory()
		helpers.create_file(repo, ".git", "invalid gitfile")
		local files, tree, root, err = await(git.get_status_async, repo)
		assert.is_nil(files)
		assert.is_nil(tree)
		assert.equals(repo, root)
		assert.matches("exit code", err)
		local branch, _, failure = await(git.get_branch_async, repo)
		assert.is_nil(branch)
		assert.matches("symbolic%-ref", failure)
		helpers.delete_file(repo, ".git")
		helpers.git(repo, "init")
		assert.same({}, status(repo))
	end)

	it(
		"tracks untracked, staged, clean, modified and deleted states",
		function()
			local repo = repository()
			local name = "directory with spaces/file with spaces.lua"
			local absolute = path.join(repo, name)
			helpers.create_file(repo, name, "original")
			local directory_name = path.join(repo, "directory with spaces")
			assert.equals("??", status(repo)[directory_name])
			helpers.stage_file(repo, name)
			git.invalidate_cache(absolute)
			assert.equals("A ", status(repo)[absolute])
			helpers.commit(repo, "initial")
			git.invalidate_cache()
			assert.same({}, status(repo))
			helpers.create_file(repo, name, "changed")
			helpers.create_file(repo, "directory with spaces/new.lua", "new")
			helpers.create_file(repo, "staged.lua", "another")
			helpers.stage_file(repo, "staged.lua")
			git.invalidate_cache(repo)
			local files = status(repo)
			assert.equals(" M", files[absolute])
			assert.equals("??", files[path.join(directory_name, "new.lua")])
			assert.equals("A ", files[path.join(repo, "staged.lua")])
			helpers.delete_file(repo, name)
			git.invalidate_cache(absolute)
			assert.equals(" D", status(repo)[absolute])
		end
	)

	it("consumes staged and worktree rename sources as bare paths", function()
		local repo = repository()
		helpers.create_and_commit_file(repo, "A  fake", "rename me")
		helpers.create_and_commit_file(repo, " M phantom", "another file")
		helpers.rename_file(repo, "A  fake", "staged")
		helpers.delete_file(repo, " M phantom")
		helpers.create_file(repo, "worktree", "another file")
		helpers.git(repo, "add", "-N", "worktree")
		helpers.create_file(repo, "z", "untracked")
		assert.same({
			[path.join(repo, "staged")] = "R ",
			[path.join(repo, "worktree")] = " R",
			[path.join(repo, "z")] = "??",
		}, status(repo))
	end)

	it("detects a real staged copy from a modified source", function()
		local repo = repository()
		helpers.git(repo, "config", "status.renames", "copies")
		helpers.create_and_commit_file(repo, "source", "original")
		helpers.create_file(repo, "copy", "original")
		helpers.create_file(repo, "source", "replacement")
		helpers.git(repo, "add", "source", "copy")
		-- status.renames=copies was introduced in Git 2.18.
		local copies = process.at_least(helpers.git(repo, "--version"), 2, 18)
		assert.same({
			[path.join(repo, "copy")] = copies and "C " or "A ",
			[path.join(repo, "source")] = "M ",
		}, status(repo))
	end)

	it("requires an actual unmerged UU status on the initial branch", function()
		local repo = repository()
		helpers.create_and_commit_file(repo, "file", "base")
		local base =
			vim.trim(helpers.git(repo, "symbolic-ref", "--short", "HEAD"))
		helpers.git(repo, "checkout", "-b", "feature")
		helpers.create_and_commit_file(repo, "file", "feature")
		helpers.git(repo, "checkout", base)
		helpers.create_and_commit_file(repo, "file", "different")
		local merged = pcall(helpers.git, repo, "merge", "feature")
		assert.is_false(merged)
		assert.equals("UU", status(repo)[path.join(repo, "file")])
	end)

	it(
		"parses mixed binary-safe records without publishing partial data",
		function()
			local repo = repository()
			local output = "?? partial\0 R new\0"
			process.run = function(_, args, finish)
				if args[1] == "--version" then
					return finish("git version 2.16.3")
				end
				finish(output)
			end
			local files, _, _, err = await(git.get_status_async, repo)
			assert.is_nil(files)
			assert.matches("source", err)
			output = " C copied\0?? fake\0C  staged\0 M ignored\0"
				.. "??  leading \0 M tab\tline\nname\0!! dir/\0"
				.. "?? literal\\\0?? tail\0"
			assert.same({
				[path.join(repo, "copied")] = " C",
				[path.join(repo, "staged")] = "C ",
				[path.join(repo, " leading ")] = "??",
				[path.join(repo, "tab\tline\nname")] = " M",
				[path.join(repo, "dir")] = "!!",
				[path.join(repo, "literal\\")] = "??",
				[path.join(repo, "tail")] = "??",
			}, status(repo))
		end
	)

	it("drains more than one pipe buffer of real status output", function()
		local repo = repository()
		local expected = {}
		for i = 1, 750 do
			local name = ("%04d-%s"):format(i, string.rep("x", 100))
			helpers.create_file(repo, name)
			expected[path.join(repo, name)] = "??"
		end
		assert.same(expected, status(repo))
	end)

	it("keeps ignored and ordinary snapshots separate", function()
		local repo = repository()
		helpers.create_gitignore(repo, { "*.log", "!keep.log", "new/cache/" })
		helpers.create_file(repo, "new/a/b/c/d/file", "deep")
		helpers.create_file(repo, "new/cache/data", "ignored")
		helpers.create_file(repo, "debug.log", "ignored")
		helpers.create_file(repo, "keep.log", "not ignored")
		local calls = watch_git()
		local files, tree, root = status(repo)
		assert.equals("??", files[path.join(repo, "new")])
		assert.is_nil(files[path.join(repo, "debug.log")])
		local deep = path.join(root, "new/a/b/c/d")
		assert.equals("??", trie.lookup(tree, deep, root))
		local lookup = trie.directory(tree, deep, root)
		assert.equals("??", lookup("file", false))
		config.setup({ show_ignored_files = true })
		local ignored, ignored_tree = status(repo)
		assert.equals("!!", ignored[path.join(repo, "debug.log")])
		assert.equals("??", ignored[path.join(repo, "keep.log")])
		local cache = path.join(root, "new/cache")
		assert.equals("!!", trie.lookup(ignored_tree, cache, root))
		lookup = trie.directory(ignored_tree, cache, root)
		assert.equals("!!", lookup("data", false))
		config.setup({ show_ignored_directories = true })
		assert.is_true(ignored == status(repo))
		config.setup({})
		assert.is_true(files == status(repo))
		assert.same(
			{ "--no-optional-locks", "status", "--porcelain=v1", "-z" },
			calls.status[1]
		)
		assert.equals(2, #calls.status)
		assert.equals("--ignored", calls.status[2][5])
	end)

	it("classifies whole directories, negations and special paths", function()
		local repo = repository()
		helpers.create_gitignore(repo, { "*.log", "!keep.log", "cache/" })
		helpers.create_file(repo, "new/cache/inside", "data")
		helpers.create_file(repo, "new/keep.log", "included")
		helpers.create_file(repo, "new/two words.log", "ignored")
		helpers.create_file(repo, "new/-option", "included")
		helpers.create_file(repo, "new/mixed/source", "included")
		helpers.create_file(repo, "new/mixed/a.log", "ignored")
		helpers.create_file(repo, "new/logs_only/a.log", "ignored")
		local expected =
			{ ["keep.log"] = true, ["-option"] = true, mixed = true }
		if not path.is_windows then
			local special = ":name\nwith\ttab\\"
			helpers.create_file(repo, "new/" .. special, "included")
			expected[special] = true
		end
		local calls = watch_git()
		local names, err =
			await(git.get_untracked_async, repo, path.join(repo, "new"))
		assert.is_nil(err)
		assert.same(expected, names)
		assert.equals(1, #calls.ignore)
		local none, failure =
			await(git.get_untracked_async, repo, path.join(repo, "new/cache"))
		assert.is_nil(failure)
		assert.same({}, none)
		assert.equals(2, #calls.ignore)
	end)

	it("shares one root, status and branch for 100 cold requests", function()
		local repo = repository()
		helpers.create_file(repo, "file")
		local calls = watch_git()
		local results, branches = {}, {}
		for i = 1, 100 do
			git.get_status_async(repo, function(files)
				results[#results + 1] = { i, files }
			end)
			git.get_branch_async(repo .. path.sep, function(branch)
				branches[#branches + 1] = branch
			end)
		end
		wait_for(function()
			return #results >= 100 and #branches >= 100
		end)
		local snapshot = status(repo)
		assert.equals("??", snapshot[path.join(repo, "file")])
		assert.equals(100, #results)
		assert.equals(100, #branches)
		for i, result in ipairs(results) do
			assert.equals(i, result[1])
			assert.is_true(snapshot == result[2])
			assert.equals(branches[1], branches[i])
		end
		assert.equals(1, calls.probes)
		assert.equals(1, #calls.status)
		assert.equals(1, #calls.branch)
	end)

	it("drops an unsubscribed buffer before starting Git", function()
		local repo = repository()
		local calls = watch_git()
		local delivered = false
		git.get_status_async(repo, function()
			delivered = true
		end, 1)
		git.unsubscribe(1)
		git.unsubscribe(1)
		assert.equals(repo, await(git.get_root_async, repo))
		assert.equals(0, #calls.status)
		assert.is_false(delivered)
	end)

	it("refreshes expired snapshots without manual invalidation", function()
		local repo = repository()
		local clock = 1000
		uv.now = function()
			return clock
		end
		assert.same({}, status(repo))
		helpers.create_file(repo, "new")
		clock = clock + 1000
		assert.equals("??", status(repo)[path.join(repo, "new")])
	end)

	it("invalidates a containing repository but not a sibling", function()
		local a, b = repository(), repository()
		helpers.create_file(a, "one")
		helpers.create_file(b, "two")
		local calls = watch_git()
		local first, second = status(a), status(b)
		assert.same({ [path.join(a, "one")] = "??" }, first)
		assert.same({ [path.join(b, "two")] = "??" }, second)
		helpers.stage_file(a, "one")
		git.invalidate_cache(path.join(a, "one"))
		assert.is_true(second == status(b))
		assert.equals("A ", status(a)[path.join(a, "one")])
		assert.equals(3, #calls.status)
	end)

	it("evicts inactive snapshots but keeps attached repositories", function()
		local parent = directory()
		local function repo(index)
			local dir = path.join(parent, tostring(index))
			helpers.create_directory(dir, ".git")
			return dir
		end
		uv.now = function()
			return 1000
		end
		process.run = function(_, _, finish)
			finish("")
		end
		local pinned, first = repo(0), repo(1)
		local retained
		git.get_status_async(pinned, function(files)
			retained = files
		end, 1)
		wait_for(function()
			return retained ~= nil
		end)
		local old = status(first)
		for i = 2, 20 do
			status(repo(i))
		end
		assert.is_true(retained == status(pinned))
		assert.is_false(old == status(first))
		git.unsubscribe(1)
	end)

	it("coalesces a burst of invalidations into one fresh successor", function()
		local repo = repository()
		local job = hold_queries()
		local results = {}
		local function collect(files)
			results[#results + 1] = files
		end
		git.get_status_async(repo, collect)
		local finish = job(1)
		for _ = 1, 10 do
			git.invalidate_cache(repo)
			git.get_status_async(repo, collect)
		end
		finish("?? stale\0")
		local successor = job(2)
		assert.equals(0, #results)
		successor("A  current\0")
		assert.equals(11, #results)
		assert.same({ [path.join(repo, "current")] = "A " }, status(repo))
		for _, result in ipairs(results) do
			assert.is_true(result == results[1])
		end
	end)

	it("rechecks generation and subscriptions between deliveries", function()
		local repo = repository()
		local job = hold_queries()
		local results = {}
		git.get_branch_async(repo, function(branch)
			results[#results + 1] = branch
			git.invalidate_cache()
			git.unsubscribe(2)
		end, 1)
		git.get_branch_async(repo, function()
			results[#results + 1] = "unsubscribed"
		end, 2)
		git.get_branch_async(repo, function(branch)
			results[#results + 1] = branch
		end, 3)
		job(1)("old\r\n")
		assert.same({ "old" }, results)
		job(2)("new\n")
		assert.same({ "old", "new" }, results)
		assert.equals("new", await(git.get_branch_async, repo))
	end)

	it(
		"unsubscribes only the departing buffer during a shared check",
		function()
			local root = repository()
			local job = hold_queries()
			local dir = path.join(root, "sub")
			local results = {}
			local function callback(ignored, err)
				results[#results + 1] = ignored or err
			end
			git.get_untracked_async(root, dir, callback, 1)
			git.get_untracked_async(root, dir, callback, 2)
			git.unsubscribe(1)
			job(1)("file\0")
			assert.same({ { file = true } }, results)
			git.get_untracked_async(root, dir, callback, 2)
			job(2)(nil, "git ls-files: exit code 128", 128)
			assert.equals("git ls-files: exit code 128", results[2])
		end
	)

	it("discards superseded parsing before publishing a snapshot", function()
		local repo = repository()
		local job = hold_queries()
		local results = {}
		git.get_status_async(repo, function(files)
			results[#results + 1] = files
		end)
		local finish = job(1)
		local elapsed = 0
		uv.hrtime = function()
			elapsed = elapsed + 100000000
			return elapsed
		end
		finish(string.rep("?? old\0", 2048))
		uv.hrtime = hrtime
		git.invalidate_cache(repo)
		assert.equals(0, #results)
		job(2)("")
		assert.same({ {} }, results)
	end)
end)
