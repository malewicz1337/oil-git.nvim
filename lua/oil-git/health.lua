local M = {}

local start = vim.health.start or vim.health.report_start
local ok = vim.health.ok or vim.health.report_ok
local warn = vim.health.warn or vim.health.report_warn
local report_error = vim.health.error or vim.health.report_error
local info = vim.health.info or vim.health.report_info

local function check_git()
	if vim.fn.executable("git") ~= 1 then
		report_error("git is not installed or not in PATH")
		return
	end

	local success, result = pcall(vim.fn.system, { "git", "--version" })
	if not success then
		report_error("git --version failed: " .. tostring(result))
		return
	end

	local code = vim.v.shell_error
	local version = vim.trim(result)
	if code ~= 0 or not version:match("^git version %S") then
		local message = "git --version failed (exit %d): %s"
		report_error(message:format(code, version))
		return
	end
	if not require("oil-git.process").at_least(version, 2, 15) then
		report_error("Git >= 2.15 required; found " .. version)
		return
	end
	ok("git: " .. version)

	local git = require("oil-git.git")
	local root, method, err = git.get_root(vim.fn.getcwd())
	if err then
		report_error("Git root detection failed: " .. tostring(err))
	elseif root then
		ok("Git root detected: " .. root)
		if method then
			info("Detection method: " .. method)
		end
	else
		info("Current directory is not a git repository")
	end
end

function M.check()
	start("oil-git.nvim")

	if vim.fn.has("nvim-0.8") == 1 then
		ok("Neovim >= 0.8")
	else
		report_error("Neovim >= 0.8 required")
	end

	-- A lazy loader can provide :Oil before Oil registers its buffer reader.
	if not require("oil-git.util").is_oil_available() then
		report_error("Cannot load oil.nvim (required dependency)")
	elseif vim.fn.exists("#Oil#BufReadCmd") == 0 then
		warn("oil.nvim is installed but not ready; run require('oil').setup()")
	else
		ok("oil.nvim is installed and ready")
	end

	check_git()

	local cfg = require("oil-git.config").get_raw()
	if next(cfg) then
		ok("Configuration loaded")
		if cfg.debug then
			ok("Debug mode: " .. tostring(cfg.debug))
		end
		info("Symbol position: " .. tostring(cfg.symbol_position))
	else
		info("Configuration not loaded yet; defaults apply without setup()")
	end

	local oil_git = require("oil-git")
	if oil_git._is_initialized() then
		info("Plugin initialized")
	elseif oil_git._is_configured() then
		warn("Plugin configured but not initialized (waiting for oil.nvim)")
	else
		info("Plugin will initialize when an oil buffer opens")
	end
end

return M
