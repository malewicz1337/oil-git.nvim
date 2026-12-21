describe("health", function()
	local helpers = require("tests.helpers")
	local health = vim.health
	local system = vim.fn.system
	local executable = vim.fn.executable
	local exists = vim.fn.exists
	local lines

	local function record(level)
		return function(message)
			table.insert(lines, level .. ": " .. message)
		end
	end

	local function check()
		lines = {}
		require("oil-git.health").check()
		return table.concat(lines, "\n")
	end

	before_each(function()
		helpers.reset_oil_git_modules()
		vim.health = {
			report_start = record("START"),
			report_ok = record("OK"),
			report_error = record("ERROR"),
			report_info = record("INFO"),
			report_warn = record("WARN"),
		}
	end)

	after_each(function()
		vim.health = health
		vim.fn.system = system
		vim.fn.executable = executable
		vim.fn.exists = exists
		helpers.reset_oil_git_modules()
	end)

	it("reports configuration without initializing it", function()
		local config = require("oil-git.config")
		local before = check()
		assert.matches("INFO: Configuration not loaded", before)
		assert.is_nil(next(config.get_raw()))
		assert.matches("OK: oil.nvim is installed and ready", before)
		assert.matches("OK: git: git version", before)

		config.setup({ debug = "minimal", symbol_position = "none" })
		local after = check()
		assert.matches("OK: Configuration loaded", after)
		assert.matches("OK: Debug mode: minimal", after)
		assert.matches("INFO: Symbol position: none", after)
	end)

	it("distinguishes importable Oil from ready Oil", function()
		vim.fn.exists = function(name)
			if name == "#Oil#BufReadCmd" then
				return 0
			end
			return exists(name)
		end
		local report = check()
		assert.matches("WARN: oil.nvim is installed but not ready", report)
		assert.is_nil(report:find("OK: oil.nvim"))
	end)

	it("skips Git probes when the executable is missing", function()
		vim.fn.executable = function(name)
			if name == "git" then
				return 0
			end
			return executable(name)
		end
		require("oil-git.git").get_root = function()
			error("unexpected root probe")
		end
		local report = check()
		assert.matches("ERROR: git is not installed", report)
		assert.is_nil(report:find("OK: git"))
		assert.matches("INFO: Configuration not loaded", report)
	end)

	it("reports failed version commands and spawn errors", function()
		require("oil-git.git").get_root = function()
			error("unexpected root probe")
		end
		vim.fn.system = function()
			-- Set the read-only v:shell_error independently of stdout.
			system({ "git", "--invalid-option" })
			return "git version 2.0\n"
		end
		local report = check()
		assert.matches("ERROR: git %-%-version failed", report)
		assert.is_nil(report:find("OK: git"))

		vim.fn.system = function()
			error("cannot spawn git")
		end
		assert.matches("ERROR: git %-%-version failed: .*cannot", check())
	end)

	it("does not report Git without optional-lock support as ready", function()
		vim.fn.system = function()
			system({ "git", "--version" })
			return "git version 2.14.6\n"
		end
		local report = check()
		assert.matches("ERROR: Git >= 2.15 required", report)
		assert.is_nil(report:find("OK: git"))
	end)

	it("distinguishes root errors from non-repositories", function()
		require("oil-git.git").get_root = function()
			return nil, nil, "permission denied"
		end
		local report = check()
		assert.matches("ERROR: Git root detection failed: permission", report)
		assert.is_nil(report:find("not a git repository"))
	end)
end)
