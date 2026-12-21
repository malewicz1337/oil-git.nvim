local M = {}

local uv = vim.uv or vim.loop
local config = require("oil-git.config")
local path = require("oil-git.path")
local process = require("oil-git.process")
local porcelain = require("oil-git.porcelain")
local util = require("oil-git.util")

local CACHE_TTL_MS = 500
local ROOT_LIMIT = 64
local REPOSITORY_LIMIT = 8
local roots, repositories = {}, {}
local buffers = {}
local sequence = 0

local function state_for(collection, dir)
	local state = collection[dir]
	if not state then
		state = {
			dir = dir,
			generation = 0,
			cache = {},
			pending = {},
			users = 0,
		}
		collection[dir] = state
	end
	sequence = sequence + 1
	state.used = sequence
	return state
end

-- In-flight queries and repositories attached to Oil buffers stay reachable.
local function trim(collection)
	local limit = collection == roots and ROOT_LIMIT or REPOSITORY_LIMIT
	local inactive, oldest = 0, nil
	for _, state in pairs(collection) do
		if state.users == 0 and not next(state.pending) then
			inactive = inactive + 1
			if not oldest or state.used < oldest.used then
				oldest = state
			end
		end
	end
	if inactive > limit then
		collection[oldest.dir] = nil
	end
end

local function invalidate(state)
	state.generation = state.generation + 1
	state.cache = {}
end

function M.invalidate_cache(changed)
	if changed then
		changed = path.remove_trailing_slash(path.git_to_os(changed))
	end
	for root, state in pairs(repositories) do
		if not changed or path.is_within(root, changed) then
			invalidate(state)
		end
	end
	local parent = changed and path.dirname(changed)
	for dir, state in pairs(roots) do
		local cached = state.cache.root
		local root = cached and cached.value
		if
			not changed
			or path.is_within(root or dir, changed)
			or path.is_within(changed, dir)
			or (not root and parent and path.is_within(parent, dir))
		then
			invalidate(state)
		end
	end
end

local function attach(buffer, repository)
	if not buffer or buffer.repository == repository then
		return
	end
	if buffer.repository then
		buffer.repository.users = buffer.repository.users - 1
		trim(repositories)
	end
	buffer.repository = repository
	if repository then
		repository.users = repository.users + 1
	end
end

function M.unsubscribe(bufnr)
	local buffer = buffers[bufnr]
	if buffer then
		for request in pairs(buffer.waiting) do
			request.callback = nil
		end
		attach(buffer, nil)
		buffers[bufnr] = nil
	end
end

local function marker(stat, err)
	if err and not err:match("^ENOENT:") then
		return nil, err
	end
	if stat and stat.type == "directory" then
		return "finddir"
	end
	if stat and stat.type == "file" then
		return "findfile"
	end
end

local function configured_root(dir, output)
	local root = path.git_to_os(output:gsub("\r?\n$", ""))
	if path.is_within(root, dir) then
		return path.remove_trailing_slash(root)
	end
end

-- Only :checkhealth needs a synchronous answer.
function M.get_root(dir)
	dir = path.remove_trailing_slash(path.git_to_os(dir))
	if vim.env.GIT_DIR or vim.env.GIT_WORK_TREE then
		local output =
			vim.fn.system({ "git", "-C", dir, "rev-parse", "--show-toplevel" })
		if vim.v.shell_error ~= 0 then
			return nil, nil, vim.trim(output)
		end
		return configured_root(dir, output), "git"
	end
	local _, failure = uv.fs_stat(dir)
	if failure then
		return nil, nil, failure
	end
	while dir do
		local method, err = marker(uv.fs_stat(path.join(dir, ".git")))
		if method then
			return dir, method
		elseif err then
			return nil, nil, err
		end
		dir = path.dirname(dir)
	end
	return nil, nil
end

local function find_root(dir, _, current, done)
	if vim.env.GIT_DIR or vim.env.GIT_WORK_TREE then
		return process.run(
			dir,
			{ "rev-parse", "--show-toplevel" },
			function(output, err)
				done(output and configured_root(dir, output), err)
			end
		)
	end
	local function finish(root, err)
		vim.schedule(function()
			done(root, err)
		end)
	end
	local function inspect(name, callback)
		local started, err = uv.fs_stat(name, callback)
		if not started then
			finish(nil, err)
		end
	end
	local function probe(candidate)
		inspect(path.join(candidate, ".git"), function(err, stat)
			local method, failure = marker(stat, err)
			if method then
				return finish(candidate)
			end
			local parent = path.dirname(candidate)
			if failure or not parent or not current() then
				return finish(nil, failure)
			end
			if candidate ~= dir then
				return probe(parent)
			end
			-- ENOENT can mean that the Oil directory itself disappeared.
			inspect(dir, function(dir_err)
				if dir_err then
					return finish(nil, dir_err)
				end
				probe(parent)
			end)
		end)
	end
	probe(dir)
end

local function read_branch(root, _, current, done)
	local function finish(output, err)
		if err then
			return done(nil, err)
		end
		local branch = output:gsub("[\r\n]+$", "")
		if branch == "" then
			return done(nil, "Git returned an empty branch name")
		end
		done(branch)
	end
	local args = { "symbolic-ref", "--quiet", "--short", "HEAD" }
	process.run(root, args, function(output, err, code)
		if code == 1 and current() then
			process.run(root, { "rev-parse", "--short", "HEAD" }, finish)
		else
			finish(output, err)
		end
	end)
end

local function read_untracked(_, dir, current, done)
	-- A path alone cannot tell us if a directory has only ignored files.
	-- ?* selects children without letting Git collapse the listing to './'.
	local args = {
		"ls-files",
		"--others",
		"--directory",
		"--no-empty-directory",
		"--exclude-standard",
		"-z",
		"--",
		"?*",
	}
	process.run(dir, args, function(output, err)
		if err or not current() then
			return done(nil, err)
		end
		local names = {}
		for name in output:gmatch("([^%z]+)%z") do
			names[name:gsub("/$", "")] = true
		end
		done(names)
	end)
end

local dispatch

local function query(collection, dir, key, request, load, deliver)
	local state = state_for(collection, dir)
	if collection == repositories then
		attach(request.buffer, state)
	end
	local cached = state.cache[key]
	if cached and uv.now() < cached.expires then
		util.debug_log("verbose", "Git %s cache hit: %s", key, dir)
		return deliver(request, dir, cached.value)
	end
	local waiting = state.pending[key]
	if waiting then
		waiting[#waiting + 1] = request
		return
	end
	waiting = { request }
	state.pending[key] = waiting
	local generation = state.generation
	local function current()
		return state.generation == generation and collection[dir] == state
	end
	util.debug_log("verbose", "Requesting Git %s for %s", request.kind, dir)
	load(dir, key, current, function(value, err)
		state.pending[key] = nil
		if current() then
			if err then
				util.debug_log("minimal", "%s: %s", dir, err)
			elseif load ~= read_untracked then
				state.cache[key] = {
					value = value,
					expires = uv.now() + CACHE_TTL_MS,
				}
			end
		end
		for _, consumer in ipairs(waiting) do
			if consumer.callback then
				-- A previous callback can invalidate or unsubscribe the next.
				if current() then
					deliver(consumer, dir, value, err)
				else
					dispatch(consumer)
				end
			end
		end
		trim(collection)
	end)
end

local function respond(request, ...)
	if request.buffer then
		request.buffer.waiting[request] = nil
	end
	local ok, err = pcall(request.callback, ...)
	if not ok then
		-- One consumer's error must not starve the other subscribers.
		vim.schedule(function()
			error(err)
		end)
	end
end

local function on_result(request, root, result, err)
	if request.kind == "branch" then
		respond(request, result, root, err)
	elseif request.kind == "untracked" then
		respond(request, result, err)
	elseif err then
		respond(request, nil, nil, root, err)
	else
		respond(request, result.status, result.tree, root)
	end
end

local function on_root(request, _, root, err)
	if request.kind == "root" then
		respond(request, root, err)
	elseif not root then
		if not err then
			attach(request.buffer, nil)
		end
		if request.kind == "branch" then
			respond(request, nil, nil, err)
		else
			respond(request, not err and {} or nil, nil, nil, err)
		end
	else
		local load = request.kind == "branch" and read_branch or porcelain.read
		query(repositories, root, request.kind, request, load, on_result)
	end
end

function dispatch(request)
	if request.kind == "untracked" then
		query(
			repositories,
			request.dir,
			request.listing,
			request,
			read_untracked,
			on_result
		)
	else
		query(roots, request.dir, "root", request, find_root, on_root)
	end
end

local function submit(kind, dir, callback, bufnr, listing)
	local request = {
		dir = path.remove_trailing_slash(path.git_to_os(dir)),
		kind = kind,
		callback = callback,
		listing = listing,
	}
	if bufnr then
		local buffer = buffers[bufnr] or { waiting = {} }
		buffers[bufnr] = buffer
		buffer.waiting[request] = true
		request.buffer = buffer
	end
	dispatch(request)
end

function M.get_root_async(dir, callback)
	submit("root", dir, callback)
end

function M.get_branch_async(dir, callback, bufnr)
	submit("branch", dir, callback, bufnr)
end

function M.get_status_async(dir, callback, bufnr)
	local cfg = config.get()
	local ignored = cfg.show_ignored_files or cfg.show_ignored_directories
	submit(ignored and "ignored_status" or "status", dir, callback, bufnr)
end

function M.get_untracked_async(root, dir, callback, bufnr)
	submit("untracked", root, callback, bufnr, dir)
end

return M
