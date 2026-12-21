describe("plugin startup", function()
	local helpers = require("tests.helpers")
	local api = vim.api
	local repo

	after_each(function()
		helpers.close_oil_buffers()
		helpers.cleanup(repo)
	end)

	it("decorates a tracked change on first :Oil without setup", function()
		repo = helpers.create_temp_git_repo()
		helpers.create_and_commit_file(repo, "sample.txt", "before")
		helpers.create_file(repo, "sample.txt", "after")
		vim.cmd("Oil " .. vim.fn.fnameescape(repo))
		local buf = api.nvim_get_current_buf()
		assert.is_true(helpers.wait_for_oil_entries(buf, 5000, "sample.txt"))
		assert.is_true(helpers.wait_for(function()
			return helpers.count_extmarks(buf) == 1
		end))
		local ns = api.nvim_create_namespace("oil_git_status")
		local mark = api.nvim_buf_get_extmarks(buf, ns, 0, -1, {
			details = true,
		})[1]
		local line = api.nvim_buf_get_lines(buf, mark[2], mark[2] + 1, true)[1]
		assert.equals("sample.txt", line:sub(mark[3] + 1, mark[4].end_col))
		assert.equals("OilGitModifiedUnstaged", mark[4].hl_group)
		assert.equals(" ~", mark[4].virt_text[1][1])
		assert.is_false(require("oil-git")._is_configured())
	end)
end)
