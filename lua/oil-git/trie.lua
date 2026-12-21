local M = {}

local constants = require("oil-git.constants")
local path = require("oil-git.path")
local status_mapper = require("oil-git.status_mapper")

local ignored = constants.GIT_STATUS.IGNORED
local untracked = constants.GIT_STATUS.UNTRACKED

local function segments(relative)
	if path.is_windows then
		return relative:gmatch("[^/\\]+")
	end
	return relative:gmatch("[^/]+")
end

function M.create_node()
	return {
		children = {},
		priority = constants.PRIORITY.NONE,
		subtree_priority = constants.PRIORITY.NONE,
	}
end

local function wins(code, priority, previous, previous_priority)
	-- Equal priorities prefer index records over worktree, then R over C.
	return priority > previous_priority
		or (priority == previous_priority and code > previous)
end

function M.insert_relative(root, relative, code, is_directory)
	local priority = status_mapper.get_priority(code)
	if priority == constants.PRIORITY.NONE then
		return
	end

	local node = root
	for segment in segments(relative) do
		-- Most nodes are files. Allocate children only when descending.
		if not node.children then
			node.children = {}
		end
		local child = node.children[segment]
		if not child then
			child = {
				priority = constants.PRIORITY.NONE,
				subtree_status = code,
				subtree_priority = priority,
			}
			node.children[segment] = child
			if path.is_windows then
				-- Windows worktrees can contain distinct case-sensitive names.
				-- Only use a folded spelling when it is unambiguous.
				node.folded = node.folded or {}
				local key = segment:lower()
				node.folded[key] = node.folded[key] == nil and child or false
			end
		elseif
			wins(code, priority, child.subtree_status, child.subtree_priority)
		then
			child.subtree_status = code
			child.subtree_priority = priority
		end
		node = child
	end

	if wins(code, priority, node.status, node.priority) then
		node.status = code
		node.priority = priority
	end
	if is_directory and (code == untracked or code == ignored) then
		if node.marker ~= untracked then
			node.marker = code
		end
	end
	return node.status
end

function M.insert(root, filepath, code, git_root, is_directory)
	local relative = path.relative(git_root, filepath)
	if relative and relative ~= "" then
		M.insert_relative(root, relative, code, is_directory)
	end
end

local function child_of(node, name)
	local child = node.children and node.children[name]
	if not child and node.folded then
		child = node.folded[name:lower()]
	end
	return child
end

local function descend(root, relative)
	local node = root
	local inherited
	for segment in segments(relative) do
		node = child_of(node, segment)
		if not node then
			break
		end
		inherited = node.marker or inherited
	end
	return node, inherited
end

local function resolve(node, inherited, is_directory, exclude_ignored)
	local status = inherited
	if node then
		-- A file may replace a directory with deleted descendants.
		if is_directory then
			status = node.subtree_status
			-- With --ignored Git can list only the excluded files below a
			-- collapsed ?? tree. That does not make their parent ignored.
			if
				inherited == untracked
				and status == ignored
				and not node.status
			then
				status = untracked
			end
		else
			status = node.status or inherited
		end
	end
	if exclude_ignored and status == ignored then
		return nil
	end
	return status
end

function M.lookup(root, dir_path, git_root, exclude_ignored)
	local relative = path.relative(git_root, dir_path)
	if not root or not relative or relative == "" then
		return nil
	end
	local node, inherited = descend(root, relative)
	return resolve(node, inherited, true, exclude_ignored)
end

function M.directory(root, dir, git_root)
	local relative = path.relative(git_root, dir)
	if not root or not relative then
		return nil
	end
	local node, inherited = descend(root, relative)
	local children = node and node.children
	if not inherited and (not children or not next(children)) then
		return nil
	end

	local function lookup(name, is_directory, exclude_ignored)
		local child = node and child_of(node, name)
		return resolve(child, inherited, is_directory, exclude_ignored)
	end
	return lookup, inherited
end

return M
