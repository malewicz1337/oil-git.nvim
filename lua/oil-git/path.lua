local M = {}

M.sep = package.config:sub(1, 1)
M.is_windows = M.sep == "\\"

local function is_separator(char)
	return char == "/" or (M.is_windows and char == "\\")
end

local function is_unc_root(p)
	return p:match("^[/\\][/\\][^/\\]+[/\\][^/\\]+$") ~= nil
end

function M.split(p)
	if not p or p == "" then
		return {}
	end
	local sep = M.is_windows and "[/\\]" or "/"
	return vim.split(p, sep, { trimempty = true })
end

function M.git_to_os(git_path)
	if M.is_windows and git_path:find("/", 1, true) then
		return (git_path:gsub("/", "\\"))
	end
	return git_path
end

function M.remove_trailing_slash(p)
	if not is_separator(p:sub(-1)) then
		return p
	end
	local trimmed = p:gsub(M.is_windows and "[/\\]+$" or "/+$", "")
	if
		trimmed == ""
		or (M.is_windows and (trimmed:match("^%a:$") or is_unc_root(trimmed)))
	then
		return p:sub(1, #trimmed + 1)
	end
	return trimmed
end

function M.join(base, ...)
	if not base then
		return ""
	end
	base = M.git_to_os(base)
	for i = 1, select("#", ...) do
		local part = M.git_to_os(select(i, ...))
		if is_separator(part:sub(1, 1)) then
			part = part:gsub(M.is_windows and "^[/\\]+" or "^/+", "")
		end
		if is_separator(base:sub(-1)) then
			if is_separator(base:sub(-2, -2)) then
				base = base:gsub(M.is_windows and "\\+$" or "/+$", M.sep)
			end
			base = base .. part
		elseif base == "" then
			base = part
		else
			base = base .. M.sep .. part
		end
	end
	return base
end

function M.dirname(p)
	p = M.remove_trailing_slash(M.git_to_os(p))
	if is_separator(p:sub(-1)) or (M.is_windows and is_unc_root(p)) then
		return nil
	end
	local parent = p:match(M.is_windows and "^.*\\" or "^.*/")
	return parent and M.remove_trailing_slash(parent)
end

local function relative_start(root, p)
	if not root or root == "" or not p then
		return nil
	end
	root = M.remove_trailing_slash(M.git_to_os(root))
	p = M.remove_trailing_slash(M.git_to_os(p))
	if M.is_windows then
		if root:sub(1, 2) == "\\\\" then
			-- UNC shares may be spelled with or without a final separator.
			root = root:gsub("\\$", "")
			if not root:match("^\\\\[^\\]+\\[^\\]+") then
				return nil
			end
		elseif
			p:sub(1, 2) == "\\\\"
			or (root:sub(1, 1) ~= "\\" and not root:match("^%a:\\"))
		then
			return nil
		end
		if root:lower() ~= p:sub(1, #root):lower() then
			return nil
		end
	elseif root:sub(1, 1) ~= "/" or root ~= p:sub(1, #root) then
		return nil
	end

	if #root == #p or is_separator(root:sub(-1)) then
		return #root + 1, p
	end
	if is_separator(p:sub(#root + 1, #root + 1)) then
		return #root + 2, p
	end
	return nil
end

function M.relative(root, p)
	local start, normalized = relative_start(root, p)
	return start and normalized:sub(start)
end

function M.is_within(root, p)
	return relative_start(root, p) ~= nil
end

return M
