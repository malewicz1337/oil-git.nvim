local M = {}

M.NAMESPACES = {
	STATUS = "oil_git_status",
	BRANCH = "oil_git_branch",
}

M.DEFAULTS = {
	DEBOUNCE_MS = 50,
}

M.HIGHLIGHT_GROUPS = {
	ADDED = "OilGitAdded",
	MODIFIED = "OilGitModified",
	MODIFIED_STAGED = "OilGitModifiedStaged",
	MODIFIED_UNSTAGED = "OilGitModifiedUnstaged",
	BRANCH = "OilGitBranch",
	RENAMED = "OilGitRenamed",
	DELETED = "OilGitDeleted",
	COPIED = "OilGitCopied",
	CONFLICT = "OilGitConflict",
	UNTRACKED = "OilGitUntracked",
	IGNORED = "OilGitIgnored",
}

M.GIT_STATUS = {
	UNTRACKED = "??",
	IGNORED = "!!",
}

M.ENTRY_TYPES = {
	FILE = "file",
	DIRECTORY = "directory",
	LINK = "link",
}

M.SYMBOL_POSITIONS = {
	EOL = "eol",
	SIGNCOLUMN = "signcolumn",
	NONE = "none",
}

M.PRIORITY = {
	NONE = 0,
	IGNORED = 1,
	UNTRACKED = 2,
	RENAMED = 3,
	COPIED = 3,
	ADDED = 4,
	DELETED = 5,
	MODIFIED_UNSTAGED = 6,
	MODIFIED_STAGED = 7,
	MODIFIED = 7,
	CONFLICT = 8,
}

return M
