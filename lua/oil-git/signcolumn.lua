local api = vim.api
local util = require("oil-git.util")

local M = {}
local managed = {}

local function capacity(value)
	if value == "yes" or value == "auto" or value == "number" then
		return 1
	end
	local limit = value:match("^yes:([1-9])$") or value:match("^auto:([1-9])$")
	if limit then
		return tonumber(limit)
	end
	local low, high = value:match("^auto:([1-8])%-([2-9])$")
	if low and low < high then
		return tonumber(high)
	end
	return 0
end

function M.resolve(bufnr, cfg)
	if cfg.symbol_position ~= "signcolumn" then
		return false
	end
	if cfg.can_use_signcolumn then
		local ok, value = pcall(cfg.can_use_signcolumn, bufnr)
		if not ok then
			util.debug_log("minimal", "Signcolumn callback failed: %s", value)
		elseif type(value) == "boolean" then
			return value, value
		elseif type(value) == "string" then
			if capacity(value) > 0 then
				return true, value
			end
			util.debug_log("minimal", "Invalid signcolumn value: %s", value)
			return false
		end
	end
	-- By default keep a slot available for Oil's own signs.
	local options = require("oil.config").win_options
	return not options.signcolumn or capacity(options.signcolumn) >= 2
end

function M.text(symbol)
	-- A sign has two screen cells, not necessarily two characters.
	local text = symbol
	local width = vim.fn.strdisplaywidth(text)
	for count = 2, 1, -1 do
		if width <= 2 then
			break
		end
		text = vim.fn.strcharpart(text, 0, count)
		width = vim.fn.strdisplaywidth(text)
	end
	if width > 0 and width <= 2 and not text:find("%c") then
		return text
	end
end

local function set(win, value)
	api.nvim_set_option_value("signcolumn", value, {
		win = win,
		scope = "local",
	})
end

function M.release(win)
	local old = managed[win]
	if not old then
		return
	end
	managed[win] = nil
	if
		api.nvim_win_is_valid(win)
		and api.nvim_win_get_buf(win) == old.buf
		and vim.wo[win].signcolumn == old.applied
	then
		set(win, old.original)
	end
end

function M.on_split(args)
	local source = managed[vim.fn.win_getid(vim.fn.winnr("#"))]
	local win = api.nvim_get_current_win()
	if
		source
		and source.buf == args.buf
		and vim.wo[win].signcolumn == source.applied
	then
		-- The new window copied our override, not the user's original value.
		managed[win] = {
			buf = args.buf,
			original = source.original,
			applied = source.applied,
		}
	end
end

function M.sync(bufnr, value)
	if not value then
		for win, old in pairs(managed) do
			if old.buf == bufnr then
				M.release(win)
			end
		end
		return
	end

	for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
		local current = vim.wo[win].signcolumn
		local old = managed[win]
		if not old or old.buf ~= bufnr then
			old = { buf = bufnr, original = current }
			managed[win] = old
		end
		-- Oil restores its option on re-entry. Leave unrelated changes alone.
		if current == old.original or current == old.applied then
			local target = value
			if value == true then
				target = old.original == "no" and "yes" or old.original
			end
			if current ~= target then
				set(win, target)
			end
			old.applied = target
		end
	end
end

return M
