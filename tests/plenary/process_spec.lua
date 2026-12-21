local helpers = require("tests.helpers")
local process = require("oil-git.process")
local uv = vim.uv or vim.loop
local new_pipe, spawn = uv.new_pipe, uv.spawn

local function handle()
	local resource = { closes = 0 }
	function resource:close()
		self.closes = self.closes + 1
	end
	return resource
end

describe("Git process", function()
	local stdout, child, exit, results

	before_each(function()
		results = {}
		uv.new_pipe = function()
			local pipe = handle()
			function pipe:read_start(callback)
				self.emit = callback
				return 0
			end
			return pipe
		end
		uv.spawn = function(_, opts, callback)
			stdout = opts.stdio[2]
			exit = callback
			child = handle()
			return child, 1
		end
	end)

	after_each(function()
		uv.new_pipe, uv.spawn = new_pipe, spawn
	end)

	local function run()
		process.run("/repo", { "status" }, function(output, err, code)
			results[#results + 1] = { output = output, err = err, code = code }
		end)
	end

	local function drain()
		local done = false
		vim.schedule(function()
			done = true
		end)
		assert.is_true(helpers.wait_for(function()
			return done
		end))
	end

	local function outcome()
		drain()
		assert.equals(1, #results)
		assert.equals(1, stdout.closes)
		if child then
			assert.equals(1, child.closes)
		end
		return results[1]
	end

	it("waits for delayed EOF and preserves split NUL records", function()
		run()
		stdout.emit(nil, " M fi")
		exit(0, 0)
		drain()
		assert.equals(0, #results)
		assert.equals(0, stdout.closes)
		stdout.emit(nil, "le\0?? tail\n")
		stdout.emit(nil, "\0")
		stdout.emit(nil, nil)
		assert.same({ output = " M file\0?? tail\n\0", code = 0 }, outcome())
	end)

	it("waits for exit after EOF and rejects partial output", function()
		run()
		stdout.emit(nil, "?? file\0")
		stdout.emit(nil, nil)
		drain()
		assert.equals(0, #results)
		exit(128, 0)
		local result = outcome()
		assert.is_nil(result.output)
		assert.equals(128, result.code)
		assert.matches("exit code 128", result.err)
	end)

	it("distinguishes a signal from a successful exit", function()
		run()
		stdout.emit(nil, nil)
		exit(0, 15)
		local result = outcome()
		assert.is_nil(result.output)
		assert.is_nil(result.code)
		assert.matches("signal 15", result.err)
	end)

	it("closes stdout even if spawning Git fails", function()
		uv.spawn = function(_, opts)
			stdout = opts.stdio[2]
			child = nil
			return nil, "ENOENT"
		end
		run()
		local result = outcome()
		assert.is_nil(result.output)
		assert.matches("spawn: ENOENT", result.err)
	end)

	it("propagates asynchronous read errors", function()
		run()
		stdout.emit(nil, "?? file\0")
		stdout.emit("EIO")
		exit(0, 0)
		local result = outcome()
		assert.is_nil(result.output)
		assert.matches("read: EIO", result.err)
	end)

	it("does not wait forever when starting the read fails", function()
		local start = uv.spawn
		uv.spawn = function(...)
			local proc, pid = start(...)
			function stdout:read_start()
				return nil, "EIO"
			end
			return proc, pid
		end
		run()
		exit(0, 0)
		assert.matches("read: EIO", outcome().err)
	end)

	it("reports allocation errors without spawning a process", function()
		uv.new_pipe = function()
			return nil, "EMFILE"
		end
		run()
		drain()
		assert.equals(1, #results)
		assert.matches("git status: EMFILE", results[1].err)
	end)
end)
