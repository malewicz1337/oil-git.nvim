local M = {}

local api = vim.api
local config = require("oil-git.config")
local constants = require("oil-git.constants")
local git = require("oil-git.git")
local path = require("oil-git.path")
local render = require("oil-git.render")
local signcolumn = require("oil-git.signcolumn")
local util = require("oil-git.util")

local branch_ns = api.nvim_create_namespace(constants.NAMESPACES.BRANCH)
local buffers = {}
local owned_groups = {}

local function get_group(name)
	if vim.fn.hlexists(name) == 0 then
		return
	end
	if api.nvim_get_hl then
		return api.nvim_get_hl(0, { name = name })
	end
	return {
		rgb = api.nvim_get_hl_by_name(name, true),
		cterm = api.nvim_get_hl_by_name(name, false),
		link = vim.fn.synIDtrans(vim.fn.hlID(name)),
	}
end

function M.setup()
	for name, values in pairs(config.get_raw().highlights) do
		local current = get_group(name)
		local owned = owned_groups[name]
		local updating = owned and vim.deep_equal(current, owned)
		-- Neovim 0.8 reports the same sentinel for a cleared group and
		-- some links. Let :highlight default decide whether to fill it.
		local opts = updating and values
			or vim.tbl_extend("force", values, { default = true })
		api.nvim_set_hl(0, name, opts)
		local applied = get_group(name)
		if updating or not vim.deep_equal(applied, current) then
			owned_groups[name] = applied
		else
			owned_groups[name] = nil
		end
	end
end

local function clear_branch(state)
	if state.branch_text and api.nvim_buf_is_loaded(state.buf) then
		api.nvim_buf_del_extmark(state.buf, branch_ns, 1)
	end
	state.branch = nil
	state.branch_text = nil
	state.branch_tick = nil
end

local function show_branch(state, cfg, tick)
	if not state.branch or not cfg.show_branch then
		clear_branch(state)
		return
	end
	local ok, text = pcall(string.format, cfg.branch_format, state.branch)
	if not ok then
		text = state.branch
	end
	if text == state.branch_text and state.branch_tick == tick then
		return
	end
	api.nvim_buf_set_extmark(state.buf, branch_ns, 0, 0, {
		id = 1,
		virt_text = { { " " .. text, constants.HIGHLIGHT_GROUPS.BRANCH } },
		virt_text_pos = "right_align",
		hl_mode = "combine",
	})
	state.branch_text = text
	state.branch_tick = tick
end

function M.directory(bufnr)
	if not api.nvim_buf_is_loaded(bufnr) or vim.bo[bufnr].filetype ~= "oil" then
		return
	end
	local ok, dir = pcall(require("oil").get_current_dir, bufnr)
	if ok and dir then
		return path.remove_trailing_slash(path.git_to_os(dir))
	end
end

function M.affected(bufnr, file)
	local state = buffers[bufnr]
	return not file
		or not state
		or not state.root
		or path.is_within(state.root, file)
end

local function supersede(state)
	git.unsubscribe(state.buf)
	state.request = nil
	render.cancel(state)
end

function M.invalidate(file)
	git.invalidate_cache(file)
	for bufnr, state in pairs(buffers) do
		if M.affected(bufnr, file) then
			supersede(state)
		end
	end
end

function M.restore_signs(bufnr)
	local state = buffers[bufnr]
	if state and state.has_signs and state.config == config.get() then
		-- Oil resets window options on entry, before the next scheduled query.
		local _, column = signcolumn.resolve(bufnr, state.config)
		signcolumn.sync(bufnr, column)
	end
end

function M.suspend(bufnr)
	local state = buffers[bufnr]
	if state then
		supersede(state)
		state.status = nil
		state.index = nil
		state.entries = nil
		state.untracked = nil
	end
end

function M.clear(bufnr)
	if type(bufnr) == "table" then
		bufnr = bufnr.buf
	end
	bufnr = bufnr or api.nvim_get_current_buf()
	local state = buffers[bufnr]
	if state then
		buffers[bufnr] = nil
		git.unsubscribe(bufnr)
		render.clear(state)
		clear_branch(state)
	end
end

local function ready(bufnr)
	local b = vim.b[bufnr]
	return b.oil_ready and not b.oil_rendering
end

local function wants_status(cfg)
	local symbols = cfg.symbol_position ~= constants.SYMBOL_POSITIONS.NONE
	return cfg.show_file_highlights
		or cfg.show_directory_highlights
		or (symbols and (cfg.show_file_symbols or cfg.show_directory_symbols))
end

function M.redraw(bufnr)
	local state = buffers[bufnr]
	if not state or not api.nvim_buf_is_loaded(bufnr) or not ready(bufnr) then
		return
	end
	local cfg = config.get()
	local tick = api.nvim_buf_get_changedtick(bufnr)
	show_branch(state, cfg, tick)
	local include_ignored = cfg.show_ignored_files
		or cfg.show_ignored_directories
	if
		state.status
		and state.include_ignored == include_ignored
		and wants_status(cfg)
	then
		render.apply(state, cfg, tick)
	end
end

local function accept_root(state, root, err)
	-- A failed lookup tells us nothing about the root. A failed command
	-- in a different, known root must not keep the previous worktree's UI.
	if not root and err then
		return
	end
	if state.root and state.root ~= root then
		render.clear(state)
		clear_branch(state)
		state.status = nil
		state.index = nil
		state.untracked = nil
	end
	state.root = root
end

function M.apply(bufnr, captured_dir)
	bufnr = bufnr or api.nvim_get_current_buf()
	local dir = M.directory(bufnr)
	if not dir then
		M.clear(bufnr)
		return
	end
	if
		captured_dir
		and path.remove_trailing_slash(path.git_to_os(captured_dir)) ~= dir
	then
		return
	end
	local state = buffers[bufnr]
	if not state or state.dir ~= dir then
		M.clear(bufnr)
		state = { buf = bufnr, dir = dir, marks = {} }
		buffers[bufnr] = state
	end

	local cfg = config.get()
	if state.request and state.request.config ~= cfg then
		supersede(state)
	end
	local request = { config = cfg }
	state.request = request
	local function current()
		return state.request == request
			and buffers[bufnr] == state
			and cfg == config.get()
			and M.directory(bufnr) == dir
	end

	if cfg.show_branch then
		git.get_branch_async(dir, function(branch, root, err)
			if not current() then
				return
			end
			accept_root(state, root, err)
			if not err then
				state.branch = branch
				if ready(bufnr) then
					show_branch(state, cfg, api.nvim_buf_get_changedtick(bufnr))
				end
			end
		end, bufnr)
	else
		clear_branch(state)
	end

	if not wants_status(cfg) then
		render.clear(state)
		state.status = nil
		state.index = nil
		state.entries = nil
		state.untracked = nil
		if not cfg.show_branch then
			git.unsubscribe(bufnr)
		end
		return
	end

	local received = false
	git.get_status_async(dir, function(status, index, root, err)
		if not current() then
			return
		end
		received = true
		accept_root(state, root, err)
		if err then
			util.debug_log("minimal", "Git status failed: %s", err)
			return
		end
		if state.status ~= status then
			state.untracked = nil
		end
		state.status = status
		state.include_ignored = cfg.show_ignored_files
			or cfg.show_ignored_directories
		state.index = index
		M.redraw(bufnr)
	end, bufnr)
	-- A listing can change before Git finishes. Re-anchor only the last
	-- accepted snapshot for this directory; never paint a partial result.
	if not received then
		M.redraw(bufnr)
	end
end

return M
