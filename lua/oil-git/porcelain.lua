local M = {}

local uv = vim.uv or vim.loop
local path = require("oil-git.path")
local process = require("oil-git.process")
local trie = require("oil-git.trie")

local PARSE_BUDGET_NS = 4000000
local paired_worktree_names

-- Before Git 2.16.3, status emitted only the original name for unstaged
-- renames. Recover destinations from diff-files, never by guessing whether
-- the next arbitrary pathname looks like another status record.
local function worktree_names(root, current, done)
	if paired_worktree_names == nil then
		return process.run(root, { "--version" }, function(version, err)
			if err or not current() then
				return done(nil, err)
			end
			paired_worktree_names = process.at_least(version, 2, 16, 3)
			worktree_names(root, current, done)
		end)
	end
	if paired_worktree_names then
		return done(false)
	end

	local args = {
		"diff-files",
		"--name-status",
		"--find-copies",
		"--ita-invisible-in-index",
		"--diff-filter=RC",
		"-z",
	}
	process.run(root, args, function(output, err)
		if err or not current() then
			return done(nil, err)
		end
		local names = {}
		for old, new in output:gmatch("[RC]%d+%z([^%z]+)%z([^%z]+)%z") do
			names[old] = new
		end
		done(names)
	end)
end

local function parse_status(output, root, current, done)
	local status, tree = {}, trie.create_node()
	local prefix = path.join(root, "")
	local offset = 1
	local destinations
	local function parse()
		if not current() then
			return done()
		end
		local deadline = uv.hrtime() + PARSE_BUDGET_NS
		local count = 0
		while offset <= #output do
			local last = output:find("\0", offset, true)
			local first = offset + 3
			if not last or last <= first or output:byte(first - 1) ~= 32 then
				return done(nil, "Malformed Git status record")
			end
			local code = output:sub(offset, offset + 1)
			local worktree = code == " R" or code == " C"
			if
				worktree
				and destinations == nil
				and not paired_worktree_names
			then
				return worktree_names(root, current, function(names, err)
					if err then
						return done(nil, err)
					end
					destinations = names
					parse()
				end)
			end
			offset = last + 1
			local is_dir = output:byte(last - 1) == 47
			local name = output:sub(first, is_dir and last - 2 or last - 1)
			if worktree and destinations then
				name = destinations[name]
				if not name then
					return done(nil, "Missing worktree rename destination")
				end
			elseif code:find("[RC]") then
				-- In porcelain v1 -z the destination precedes a bare source.
				local source = output:find("\0", offset, true)
				if not source or source == offset then
					return done(nil, "Missing Git rename or copy source")
				end
				offset = source + 1
			end
			name = path.git_to_os(name)
			-- Git can report a staged deletion and a new file at the same path.
			status[prefix .. name] = trie.insert_relative(
				tree,
				name,
				code,
				is_dir
			) or code
			count = count + 1
			if
				count % 256 == 0
				and offset <= #output
				and uv.hrtime() >= deadline
			then
				vim.defer_fn(parse, 1)
				return
			end
		end
		done({ status = status, tree = tree })
	end
	parse()
end

function M.read(root, key, current, done)
	local args = { "status", "--porcelain=v1", "-z" }
	if key == "ignored_status" then
		args[#args + 1] = "--ignored"
	end
	process.run(root, args, function(output, err)
		if err or not current() then
			return done(nil, err)
		end
		parse_status(output, root, current, done)
	end)
end

return M
