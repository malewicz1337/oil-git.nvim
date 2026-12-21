local M = {}

local constants = require("oil-git.constants")

local INDEX_STATUS_MAP = {
	A = { constants.HIGHLIGHT_GROUPS.ADDED, "added", constants.PRIORITY.ADDED },
	M = {
		constants.HIGHLIGHT_GROUPS.MODIFIED_STAGED,
		"modified",
		constants.PRIORITY.MODIFIED_STAGED,
	},
	R = {
		constants.HIGHLIGHT_GROUPS.RENAMED,
		"renamed",
		constants.PRIORITY.RENAMED,
	},
	D = {
		constants.HIGHLIGHT_GROUPS.DELETED,
		"deleted",
		constants.PRIORITY.DELETED,
	},
	C = {
		constants.HIGHLIGHT_GROUPS.COPIED,
		"copied",
		constants.PRIORITY.COPIED,
	},
	U = {
		constants.HIGHLIGHT_GROUPS.CONFLICT,
		"conflict",
		constants.PRIORITY.CONFLICT,
	},
}

INDEX_STATUS_MAP.T = INDEX_STATUS_MAP.M

local WORKTREE_STATUS_MAP = {
	A = INDEX_STATUS_MAP.A,
	C = INDEX_STATUS_MAP.C,
	D = INDEX_STATUS_MAP.D,
	R = INDEX_STATUS_MAP.R,
	M = {
		constants.HIGHLIGHT_GROUPS.MODIFIED_UNSTAGED,
		"modified",
		constants.PRIORITY.MODIFIED_UNSTAGED,
	},
}
WORKTREE_STATUS_MAP.T = WORKTREE_STATUS_MAP.M

local SPECIAL_STATUS_MAP = {
	["??"] = {
		constants.HIGHLIGHT_GROUPS.UNTRACKED,
		"untracked",
		constants.PRIORITY.UNTRACKED,
	},
	["!!"] = {
		constants.HIGHLIGHT_GROUPS.IGNORED,
		"ignored",
		constants.PRIORITY.IGNORED,
	},
}

local function resolve(status_code)
	if not status_code or #status_code ~= 2 then
		return nil
	end

	local special = SPECIAL_STATUS_MAP[status_code]
	if special then
		return special
	end

	local index = status_code:sub(1, 1)
	local worktree = status_code:sub(2, 2)
	if
		index == "U"
		or worktree == "U"
		or status_code == "AA"
		or status_code == "DD"
	then
		return INDEX_STATUS_MAP.U
	end

	return INDEX_STATUS_MAP[index] or WORKTREE_STATUS_MAP[worktree]
end

function M.map(status_code, symbols)
	local status = symbols and resolve(status_code)
	if not status then
		return nil, nil
	end
	return status[1], symbols[status[2]]
end

function M.get_priority(status_code)
	local status = resolve(status_code)
	return status and status[3] or constants.PRIORITY.NONE
end

return M
