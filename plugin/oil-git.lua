if vim.g.loaded_oil_git then
	return
end
vim.g.loaded_oil_git = true

local group = vim.api.nvim_create_augroup("OilGitAutoInit", { clear = true })

local function initialize()
	require("oil-git").init()
end

-- FileType also covers installations with filetype plugins disabled.
vim.api.nvim_create_autocmd("FileType", {
	group = group,
	pattern = "oil",
	callback = initialize,
	once = true,
})

if vim.bo.filetype == "oil" then
	initialize()
end
