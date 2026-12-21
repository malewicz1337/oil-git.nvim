local source = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(source, ":p:h:h")

local function add_plugin(name)
	local data = vim.fn.stdpath("data")
	local dirs = {
		data .. "/lazy",
		data .. "/site/pack/packer/start",
		data .. "/plugged",
		data .. "/site/pack/vendor/start",
	}
	if vim.env.OIL_GIT_TEST_DEPS then
		dirs = { vim.env.OIL_GIT_TEST_DEPS }
	end
	for _, dir in ipairs(dirs) do
		local path = dir .. "/" .. name
		if vim.fn.isdirectory(path) == 1 then
			vim.opt.rtp:prepend(path)
			return
		end
	end
	error(name .. " not found; see TESTS.md")
end

local function setup()
	vim.o.shadafile = "NONE"
	vim.o.swapfile = false
	vim.o.backup = false
	vim.o.writebackup = false
	vim.o.runtimepath = vim.env.VIMRUNTIME
	local prefix = vim.fn.fnamemodify(vim.fn.resolve(vim.v.progpath), ":h:h")
	vim.opt.rtp:append(prefix .. "/lib/nvim")
	vim.o.packpath = vim.env.VIMRUNTIME
	package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

	assert(vim.fn.executable("git") == 1, "Git is required")
	add_plugin("plenary.nvim")
	add_plugin("oil.nvim")

	-- Plenary starts child editors. Keep their plugin search path while
	-- hiding user Git config and XDG ignore files, even on older Git.
	if not vim.env.XDG_DATA_HOME then
		vim.env.XDG_DATA_HOME = vim.fn.fnamemodify(vim.fn.stdpath("data"), ":h")
	end
	local home = vim.fn.fnamemodify(vim.fn.tempname(), ":h")
	vim.env.HOME = home
	vim.env.XDG_CONFIG_HOME = home
	vim.env.GIT_CONFIG_NOSYSTEM = "1"
	vim.env.GIT_CONFIG_GLOBAL = vim.fn.tempname()
	local vars = vim.fn.systemlist({ "git", "rev-parse", "--local-env-vars" })
	assert(vim.v.shell_error == 0, "Cannot identify Git environment")
	for _, name in ipairs(vars) do
		vim.env[name] = nil
	end
	vim.opt.rtp:prepend(root)
	-- Plenary launches each spec with --noplugin.
	vim.cmd("filetype plugin on")
	vim.cmd("runtime plugin/plenary.vim")
	assert(vim.fn.exists(":PlenaryBustedDirectory") == 2)
	require("plenary.test_harness")
	require("oil").setup({
		default_file_explorer = false,
		skip_confirm_for_simple_edits = true,
	})
	vim.cmd("runtime plugin/oil-git.lua")
end

local ok, err = xpcall(setup, debug.traceback)
if not ok then
	io.stderr:write(err .. "\n")
	vim.cmd("1cquit")
end
