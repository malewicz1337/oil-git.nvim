local M = {}

local api = vim.api
local config = require("oil-git.config")
local highlights = require("oil-git.highlights")
local path = require("oil-git.path")
local signcolumn = require("oil-git.signcolumn")
local util = require("oil-git.util")

local initialized = false
local user_configured = false
local deferred_init_group
local watched = {}

local function defer_init()
	if deferred_init_group then
		return
	end
	deferred_init_group =
		api.nvim_create_augroup("OilGitDeferredInit", { clear = true })
	local function retry(args)
		if args.match ~= "LazyLoad" or args.data == "oil.nvim" then
			vim.schedule(M.init)
		end
	end
	api.nvim_create_autocmd("FileType", {
		group = deferred_init_group,
		pattern = "oil",
		callback = retry,
	})
	api.nvim_create_autocmd("User", {
		group = deferred_init_group,
		pattern = { "OilEnter", "LazyLoad" },
		callback = retry,
	})
end

local function stop_timer(job)
	if job.timer then
		vim.fn.timer_stop(job.timer)
		job.timer = nil
	end
end

local function forget(args)
	local job = watched[args.buf]
	if job then
		stop_timer(job)
		watched[args.buf] = nil
	end
	highlights.clear(args.buf)
end

local function flush(bufnr, job)
	if
		watched[bufnr] ~= job
		or not job.queued
		or not api.nvim_buf_is_loaded(bufnr)
	then
		return
	end
	if vim.fn.bufwinid(bufnr) == -1 and #vim.fn.win_findbuf(bufnr) == 0 then
		job.queued = false
		job.hidden = true
		highlights.suspend(bufnr)
		return
	end
	local refresh = job.refresh
	job.queued = false
	job.refresh = false
	stop_timer(job)
	if not refresh and vim.bo[bufnr].modified then
		-- Typing in Oil changes the listing, not the working tree.
		job.timer = vim.fn.timer_start(config.get().debounce_ms, function()
			job.timer = nil
			if watched[bufnr] == job and not job.hidden then
				highlights.redraw(bufnr)
			end
		end)
	elseif refresh or not vim.b[bufnr].oil_rendering then
		highlights.apply(bufnr)
	end
end

local function enqueue(bufnr, job, refresh)
	job.refresh = job.refresh or refresh
	if not job.queued and not job.hidden then
		job.queued = true
		vim.schedule(function()
			flush(bufnr, job)
		end)
	end
end

local function request(bufnr)
	if not api.nvim_buf_is_loaded(bufnr) or vim.bo[bufnr].filetype ~= "oil" then
		return
	end
	local job = watched[bufnr]
	if not job then
		if not highlights.directory(bufnr) then
			return
		end
		job = {}
		watched[bufnr] = job
		local function changed()
			if watched[bufnr] ~= job then
				return true
			end
			enqueue(bufnr, job, false)
		end
		-- Oil can replace all lines in a non-current split, where TextChanged
		-- is not delivered. Work is scheduled outside the textlock.
		api.nvim_buf_attach(bufnr, false, {
			on_lines = changed,
			on_reload = changed,
		})
	end
	job.hidden = false
	enqueue(bufnr, job, true)
end

local function refresh_visible(file)
	for _, win in ipairs(api.nvim_list_wins()) do
		local buf = api.nvim_win_get_buf(win)
		if highlights.affected(buf, file) then
			request(buf)
		end
	end
end

local function invalidate(file)
	highlights.invalidate(file)
	refresh_visible(file)
end

local function on_git_event(args)
	local buf = type(args.data) == "table" and args.data.buffer
	if buf and api.nvim_buf_is_valid(buf) then
		local file = api.nvim_buf_get_name(buf)
		if file ~= "" then
			invalidate(file)
			return
		end
	end
	invalidate()
end

local function on_actions(args)
	local dirs = {}
	local function add(url)
		local file = url and url:match("^oil://(.+)$")
		if file then
			if path.is_windows then
				file = file:gsub("^/(%a)/", "%1:/")
			end
			dirs[path.dirname(file) or file] = true
		end
	end
	for _, action in ipairs(args.data.actions) do
		add(action.url or action.src_url)
		add(action.dest_url)
	end
	for dir in pairs(dirs) do
		highlights.invalidate(dir)
		-- On partial failure Oil rerenders but skips OilMutationComplete.
		if args.data.err then
			refresh_visible(dir)
		end
	end
end

local function setup_autocmds()
	local group = api.nvim_create_augroup("OilGitStatus", { clear = true })
	local function on(events, pattern, callback)
		api.nvim_create_autocmd(events, {
			group = group,
			pattern = pattern,
			callback = callback,
		})
	end
	on({ "BufEnter", "WinEnter", "BufWinEnter" }, "oil://*", function(args)
		highlights.restore_signs(args.buf)
		request(args.buf)
	end)
	on("User", "OilEnter", function(args)
		request(args.data and args.data.buf or args.buf)
	end)
	on("User", "OilActionsPost", on_actions)
	on("User", "OilMutationComplete", function()
		refresh_visible()
	end)
	on("BufHidden", "oil://*", function(args)
		local job = watched[args.buf]
		if job then
			job.hidden = true
			job.queued = false
			stop_timer(job)
		end
		highlights.suspend(args.buf)
	end)
	on({ "BufUnload", "BufWipeout" }, "oil://*", forget)
	on("BufWinLeave", "oil://*", function(args)
		signcolumn.sync(args.buf, nil)
	end)
	on("WinNew", "oil://*", signcolumn.on_split)
	on("WinClosed", "*", function(args)
		signcolumn.release(tonumber(args.match))
	end)
	on({ "FocusGained", "TermClose" }, "*", on_git_event)
	local events = { "FugitiveChanged", "LazyGitClosed" }
	if not config.get().ignore_gitsigns_update then
		events[#events + 1] = "GitSignsUpdate"
	end
	on("User", events, on_git_event)
	on("BufWritePost", "*", function(args)
		if vim.bo[args.buf].filetype ~= "oil" then
			invalidate(api.nvim_buf_get_name(args.buf))
		end
	end)
	on("ColorScheme", "*", highlights.setup)
end

function M.init()
	if initialized then
		return true
	end
	if not util.is_oil_available() then
		defer_init()
		return false
	end
	if deferred_init_group then
		api.nvim_del_augroup_by_id(deferred_init_group)
		deferred_init_group = nil
	end
	config.ensure()
	highlights.setup()
	setup_autocmds()
	initialized = true
	refresh_visible()
	return true
end

function M.setup(opts)
	config.setup(opts)
	user_configured = true
	if initialized then
		highlights.setup()
		setup_autocmds()
		refresh_visible()
	else
		M.init()
	end
end

function M._is_configured()
	return user_configured
end

function M._is_initialized()
	return initialized
end

function M.refresh()
	if initialized then
		local dir = highlights.directory(api.nvim_get_current_buf())
		if dir then
			invalidate(dir)
		end
	end
end

return M
