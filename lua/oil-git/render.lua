local api = vim.api
local uv = vim.uv or vim.loop
local constants = require("oil-git.constants")
local git = require("oil-git.git")
local signcolumn = require("oil-git.signcolumn")
local status_mapper = require("oil-git.status_mapper")
local trie = require("oil-git.trie")
local util = require("oil-git.util")

local M = {}
local namespace = api.nvim_create_namespace(constants.NAMESPACES.STATUS)
-- Hidden buffers can reuse marks without pinning old Git snapshots.
local rendered = setmetatable({}, { __mode = "v" })
local kinds = constants.ENTRY_TYPES
local positions = constants.SYMBOL_POSITIONS
local BATCH = 128
local SLICE_NS = 4000000

local function row_info(entry, line)
	if not entry or not entry.id or entry.id == 0 or not entry.name then
		return
	end
	local directory = entry.type == kinds.DIRECTORY
	local stop = #line
	if entry.type == kinds.LINK then
		local target = entry.meta and entry.meta.link
		if target then
			local suffix = " -> " .. target
			if line:sub(-#suffix) == suffix then
				stop = stop - #suffix
			elseif line:sub(-#suffix - 1) == suffix .. "/" then
				stop = stop - #suffix - 1
			else
				return
			end
		end
	elseif not directory and entry.type ~= kinds.FILE then
		return
	end

	-- Oil puts the name last, after a concealed ID and arbitrary columns.
	-- An unsaved rename changes the displayed bytes, not the on-disk key.
	local name = entry.parsed_name or entry.name
	if name ~= entry.name and name == vim.trim(entry.name) then
		name = entry.name
	end
	local last = stop
	if line:sub(last, last) == "/" then
		last = last - 1
	end
	local first = last - #name
	if name == "" or first < 0 or line:sub(first + 1, last) ~= name then
		return
	end
	return {
		name = entry.name,
		directory = directory,
		first = first,
		stop = stop,
	}
end

local function style_for(work, entry, code)
	local styles = entry.directory and work.directories or work.files
	if styles[code] then
		return styles[code]
	end
	local cfg = work.config
	local symbols = cfg.symbols.file
	local highlight = cfg.show_file_highlights
	local show_symbol = cfg.show_file_symbols
	if entry.directory then
		symbols = cfg.symbols.directory
		highlight = cfg.show_directory_highlights
		show_symbol = cfg.show_directory_symbols
	end
	local group, symbol = status_mapper.map(code, symbols)
	local opts = { priority = 120 }
	if highlight then
		opts.hl_group = group
	end
	if
		show_symbol
		and cfg.symbol_position ~= positions.NONE
		and symbol
		and symbol ~= ""
	then
		if work.signs then
			opts.sign_text = signcolumn.text(symbol)
		end
		if opts.sign_text then
			opts.sign_hl_group = group
		else
			opts.virt_text = { { " " .. symbol, group } }
			opts.virt_text_pos = "eol"
			opts.hl_mode = "combine"
		end
	elseif not highlight then
		return
	end
	styles[code] = opts
	return opts
end

local function reconcile(state, work, row, entry)
	local opts
	if entry then
		local enabled = work.show_files
		local exclude = not work.config.show_ignored_files
		if entry.directory then
			enabled = work.show_dirs
			exclude = not work.config.show_ignored_directories
		end
		if enabled then
			local code = work.lookup(entry.name, entry.directory, exclude)
			if
				code == constants.GIT_STATUS.UNTRACKED
				and state.untracked
				and not state.untracked[entry.name]
			then
				code = nil
			end
			if code then
				opts = style_for(work, entry, code)
			end
		end
	end
	local previous = state.marks[row]
	if not opts then
		if previous then
			api.nvim_buf_del_extmark(state.buf, namespace, row)
			state.marks[row] = nil
		end
		return
	end
	-- ID = one-based row. After Oil rewrites lines even unchanged marks may
	-- have moved with the text, so re-anchor them on a new listing tick.
	if work.reanchor or opts ~= previous then
		opts.id = row
		if opts.hl_group then
			opts.end_col = entry.stop
		end
		local ok, err = pcall(
			api.nvim_buf_set_extmark,
			state.buf,
			namespace,
			row - 1,
			entry.first,
			opts
		)
		if not ok then
			work.failed = true
			util.debug_log("minimal", "Cannot decorate row %d: %s", row, err)
			return
		end
		state.marks[row] = opts
	end
	if opts.sign_text and not work.has_signs then
		work.has_signs = true
		if work.column and not state.has_signs then
			signcolumn.sync(state.buf, work.column)
			state.has_signs = true
		end
	end
end

function M.cancel(state)
	if state.work and state.work.timer then
		vim.fn.timer_stop(state.work.timer)
	end
	state.work = nil
end

function M.clear(state)
	M.cancel(state)
	if next(state.marks) then
		if api.nvim_buf_is_loaded(state.buf) then
			api.nvim_buf_clear_namespace(state.buf, namespace, 0, -1)
		end
		state.marks = {}
	end
	rendered[state.buf] = nil
	state.has_signs = nil
	signcolumn.sync(state.buf, nil)
end

local function finish(state, work)
	if work.reanchor then
		for row in pairs(state.marks) do
			if row > work.count then
				api.nvim_buf_del_extmark(state.buf, namespace, row)
				state.marks[row] = nil
			end
		end
	end
	state.work = nil
	state.entries = work.entries
	state.tick = not work.failed and work.tick or nil
	state.has_signs = work.has_signs
	rendered[state.buf] = not work.failed and work.status or nil
	signcolumn.sync(state.buf, work.has_signs and work.column)
end

local function current(state, work)
	return state.work == work
		and api.nvim_buf_is_loaded(state.buf)
		and api.nvim_buf_get_changedtick(state.buf) == work.tick
end

-- Paint the windows showing this buffer first, then finish off-screen rows.
local function batches(buf, count)
	if count <= BATCH then
		return { 1 }
	end
	local order, visible = {}, {}
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		local top = math.max(1, vim.fn.line("w0", win))
		local first = top - (top - 1) % BATCH
		local last = math.min(count, top + api.nvim_win_get_height(win) - 1)
		for start = first, last, BATCH do
			if not visible[start] then
				order[#order + 1] = start
				visible[start] = true
			end
		end
	end
	for start = 1, count, BATCH do
		if not visible[start] then
			order[#order + 1] = start
		end
	end
	return order
end

local function draw(state, work)
	if not current(state, work) then
		return
	end
	local start = uv.hrtime()
	local oil = require("oil")
	while work.batch <= #work.batches do
		local first = work.batches[work.batch]
		local last = math.min(first + BATCH - 1, work.count)
		local lines
		if work.parse then
			lines = api.nvim_buf_get_lines(state.buf, first - 1, last, false)
		end
		for row = first, last do
			if lines then
				local ok, entry = pcall(oil.get_entry_on_line, state.buf, row)
				if ok then
					work.entries[row] = row_info(entry, lines[row - first + 1])
				end
			end
			reconcile(state, work, row, work.entries[row])
		end
		work.batch = work.batch + 1
		if work.batch <= #work.batches and uv.hrtime() - start >= SLICE_NS then
			-- vim.schedule can drain successive batches in a single UI turn.
			work.timer = vim.fn.timer_start(1, function()
				work.timer = nil
				draw(state, work)
			end)
			return
		end
	end

	finish(state, work)
end

function M.apply(state, cfg, tick)
	local signs, column = signcolumn.resolve(state.buf, cfg)
	local same_style = state.config == cfg and state.signs == signs
	local pending = state.work
	if
		pending
		and pending.status == state.status
		and pending.tick == tick
		and same_style
	then
		pending.column = column
		return
	end
	if
		same_style
		and state.tick == tick
		and rendered[state.buf] == state.status
	then
		signcolumn.sync(state.buf, state.has_signs and column)
		return
	end
	local lookup, inherited = trie.directory(state.index, state.dir, state.root)
	if not lookup then
		M.clear(state)
		return
	end
	if not same_style then
		state.config = cfg
		state.signs = signs
		state.files = {}
		state.directories = {}
	end
	M.cancel(state)
	local parse = tick ~= state.tick or not state.entries
	local symbols = cfg.symbol_position ~= positions.NONE
	local count = api.nvim_buf_line_count(state.buf)
	local work = {
		show_files = cfg.show_file_highlights
			or (symbols and cfg.show_file_symbols),
		show_dirs = cfg.show_directory_highlights
			or (symbols and cfg.show_directory_symbols),
		config = cfg,
		status = state.status,
		tick = tick,
		lookup = lookup,
		files = state.files,
		directories = state.directories,
		signs = signs,
		column = column,
		batches = batches(state.buf, count),
		batch = 1,
		count = count,
		parse = parse,
		reanchor = tick ~= state.tick,
		entries = parse and {} or state.entries,
	}
	rendered[state.buf] = nil
	state.work = work
	-- Resolve collapsed directories once per snapshot, not on each keystroke.
	if
		inherited == constants.GIT_STATUS.UNTRACKED
		and not state.include_ignored
		and not state.untracked
	then
		git.get_untracked_async(state.root, state.dir, function(names, err)
			if not current(state, work) then
				return
			end
			if err then
				state.work = nil
				util.debug_log(
					"minimal",
					"Reading untracked entries failed: %s",
					err
				)
				return
			end
			state.untracked = names
			draw(state, work)
		end, state.buf)
	else
		draw(state, work)
	end
end

return M
