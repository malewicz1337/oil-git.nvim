local helpers = require("tests.helpers")
local path = require("oil-git.path")

describe("Git worktree compatibility", function()
	local repo, other, git, process, run
	local git_dir, work_tree = vim.env.GIT_DIR, vim.env.GIT_WORK_TREE

	before_each(function()
		helpers.reset_oil_git_modules()
		require("oil-git.config").setup()
		git = require("oil-git.git")
		process = require("oil-git.process")
		run = process.run
		repo = helpers.create_temp_git_repo()
	end)

	after_each(function()
		vim.env.GIT_DIR, vim.env.GIT_WORK_TREE = git_dir, work_tree
		process.run = run
		helpers.cleanup(repo)
		helpers.cleanup(other)
		other = nil
	end)

	local function snapshot(dir)
		local result
		git.get_status_async(dir, function(files, tree, root, err)
			result = { files = files, tree = tree, root = root, err = err }
		end)
		assert.is_true(helpers.wait_for(function()
			return result ~= nil
		end))
		assert.is_nil(result.err)
		return result
	end

	it("finds a worktree with external Git metadata", function()
		other = vim.fn.tempname()
		helpers.create_file(other, "src/inside", "file")
		vim.env.GIT_DIR = path.join(repo, ".git")
		vim.env.GIT_WORK_TREE = other
		local sub = path.join(other, "src")
		local root, method = git.get_root(sub)
		assert.equals(other, root)
		assert.equals("git", method)
		local result = snapshot(sub)
		assert.equals(other, result.root)
		assert.same({ [sub] = "??" }, result.files)
	end)

	it("keeps staged deletions ahead of duplicate untracked paths", function()
		helpers.create_and_commit_file(repo, "tracked", "file")
		helpers.git(repo, "rm", "--cached", "tracked")
		local result = snapshot(repo)
		local name = path.join(repo, "tracked")
		assert.equals("D ", result.files[name])
		local lookup =
			require("oil-git.trie").directory(result.tree, repo, repo)
		assert.equals(result.files[name], lookup("tracked", false))
	end)

	it(
		"recovers legacy rename destinations without consuming the next file",
		function()
			local output = {
				["--version"] = "git version 2.16.2.windows.1\n",
				status = " R old\0?? real\0 R second\0",
				["diff-files"] = "R100\0old\0new\0R100\0second\0last\0",
			}
			process.run = function(_, args, finish)
				finish(assert(output[args[1]]))
			end
			assert.same({
				[path.join(repo, "new")] = " R",
				[path.join(repo, "real")] = "??",
				[path.join(repo, "last")] = " R",
			}, snapshot(repo).files)
		end
	)

	it(
		"isolates simultaneous repositories completed in reverse order",
		function()
			other = helpers.create_temp_git_repo()
			helpers.create_file(repo, "one")
			helpers.create_file(other, "two")
			local finish, result = {}, {}
			process.run = function(dir, args, done)
				run(dir, args, function(data, err, code)
					finish[dir] = function()
						done(data, err, code)
					end
				end)
			end
			for _, dir in ipairs({ repo, other }) do
				git.get_status_async(dir, function(files)
					result[dir] = files
				end)
			end
			assert.is_true(helpers.wait_for(function()
				return finish[repo] ~= nil and finish[other] ~= nil
			end))
			finish[other]()
			assert.is_nil(result[repo])
			finish[repo]()
			assert.same({ [path.join(repo, "one")] = "??" }, result[repo])
			assert.same({ [path.join(other, "two")] = "??" }, result[other])
			assert.is_true(snapshot(other).files == result[other])
			assert.is_true(snapshot(repo).files == result[repo])
		end
	)
end)
