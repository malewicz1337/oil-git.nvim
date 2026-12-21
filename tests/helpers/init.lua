local M = {}

local uv = vim.uv or vim.loop

function M.git(repo_dir, ...)
	local cmd = { "git", "-C", repo_dir, ... }
	local output = vim.fn.system(cmd)
	local code = vim.v.shell_error
	if code ~= 0 then
		local msg = "%s exited %d:\n%s"
		error(msg:format(table.concat(cmd, " "), code, output), 2)
	end
	return output
end

function M.create_temp_git_repo()
	local tmp_dir = vim.fn.tempname()
	vim.fn.mkdir(tmp_dir, "p")

	M.git(tmp_dir, "init")
	M.git(tmp_dir, "config", "user.email", "test@test.com")
	M.git(tmp_dir, "config", "user.name", "Test")

	return tmp_dir
end

function M.create_file(repo_dir, filename, content)
	content = content or ""
	local filepath = repo_dir .. "/" .. filename

	local parent = vim.fn.fnamemodify(filepath, ":h")
	if vim.fn.isdirectory(parent) == 0 then
		vim.fn.mkdir(parent, "p")
	end

	assert(vim.fn.writefile(vim.split(content, "\n"), filepath) == 0)
end

function M.stage_file(repo_dir, filename)
	M.git(repo_dir, "add", "--", filename)
end

function M.commit(repo_dir, message)
	message = message or "test commit"
	M.git(repo_dir, "commit", "-m", message)
end

function M.create_and_commit_file(repo_dir, filename, content)
	M.create_file(repo_dir, filename, content)
	M.stage_file(repo_dir, filename)
	M.commit(repo_dir, "add " .. filename)
end

function M.delete_file(repo_dir, filename)
	local filepath = repo_dir .. "/" .. filename
	assert(vim.fn.delete(filepath) == 0, "Could not delete " .. filepath)
end

function M.rename_file(repo_dir, old_name, new_name)
	M.git(repo_dir, "mv", "--", old_name, new_name)
end

function M.create_directory(repo_dir, dirname)
	local dirpath = repo_dir .. "/" .. dirname
	vim.fn.mkdir(dirpath, "p")
end

function M.get_git_status(repo_dir)
	return M.git(repo_dir, "status", "--porcelain=v1", "--ignored")
end

function M.cleanup(dir)
	if dir and vim.fn.isdirectory(dir) == 1 then
		vim.fn.delete(dir, "rf")
	end
end

function M.wait_for(condition, timeout_ms)
	local ready = vim.wait(timeout_ms or 5000, condition, 10)
	return ready
end

function M.reset_oil_git_modules()
	for _, group in ipairs({ "OilGitStatus", "OilGitDeferredInit" }) do
		if vim.fn.exists("#" .. group) == 1 then
			vim.api.nvim_del_augroup_by_name(group)
		end
	end
	for name in pairs(package.loaded) do
		if name == "oil-git" or name:match("^oil%-git%.") then
			package.loaded[name] = nil
		end
	end
end

function M.close_oil_buffers()
	for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_valid(bufnr) then
			local ft = vim.bo[bufnr].filetype
			if ft == "oil" then
				vim.api.nvim_buf_delete(bufnr, { force = true })
			end
		end
	end
end

function M.now()
	return uv.now()
end

function M.create_gitignore(repo_dir, patterns)
	local content = table.concat(patterns, "\n")
	M.create_file(repo_dir, ".gitignore", content)
end

function M.count_extmarks(bufnr)
	local ns = vim.api.nvim_create_namespace("oil_git_status")
	return #vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {})
end

function M.get_highlight(name)
	if vim.api.nvim_get_hl then
		return vim.api.nvim_get_hl(0, { name = name })
	end
	local hl = vim.api.nvim_get_hl_by_name(name, true)
	return { fg = hl.foreground }
end

function M.wait_for_oil_entries(bufnr, timeout_ms, expected_name)
	local oil = require("oil")
	return M.wait_for(function()
		if not vim.b[bufnr].oil_ready or vim.b[bufnr].oil_rendering then
			return false
		end
		for line = 1, vim.api.nvim_buf_line_count(bufnr) do
			local entry = oil.get_entry_on_line(bufnr, line)
			if entry and entry.id and entry.name ~= ".." then
				if not expected_name or entry.name == expected_name then
					return true
				end
			end
		end
		return false
	end, timeout_ms or 2000)
end

function M.open_oil(dir, expected_name)
	assert(expected_name, "Expected an Oil entry name")
	require("oil").open(dir)
	local buf = vim.api.nvim_get_current_buf()
	local ready = M.wait_for_oil_entries(buf, 5000, expected_name)
	assert(ready, "Timed out waiting for " .. expected_name .. " in " .. dir)
	return buf
end

return M
