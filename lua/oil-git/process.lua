local M = {}

local uv = vim.uv or vim.loop

function M.at_least(version, major, minor, patch)
	local x, y, z = version:match("^git version (%d+)%.(%d+)%.?(%d*)")
	if not x then
		return false
	end
	if tonumber(x) ~= major then
		return tonumber(x) > major
	end
	if tonumber(y) ~= minor then
		return tonumber(y) > minor
	end
	return (tonumber(z) or 0) >= (patch or 0)
end

-- The exit code is available only for a normal exit with complete I/O.
-- Some Git commands use 1 to communicate an expected negative result.
function M.run(cwd, args, callback)
	local command = "git " .. args[1]
	local function deliver(output, err, code)
		vim.schedule(function()
			callback(output, err and (command .. ": " .. err), code)
		end)
	end

	local stdout, err = uv.new_pipe(false)
	if not stdout then
		return deliver(nil, err)
	end

	local chunks = {}
	local handle, exit_code, failure
	local function finish()
		-- The child can exit before the last buffered stdout bytes arrive.
		if exit_code == nil or stdout then
			return
		end
		if failure then
			deliver(nil, failure)
		elseif exit_code ~= 0 then
			deliver(nil, "exit code " .. exit_code, exit_code)
		else
			local output = #chunks == 1 and chunks[1] or table.concat(chunks)
			deliver(output, nil, exit_code)
		end
	end

	table.insert(args, 1, "--no-optional-locks")
	handle, err = uv.spawn("git", {
		args = args,
		cwd = cwd,
		stdio = { nil, stdout, nil },
	}, function(code, signal)
		handle:close()
		exit_code = code
		if signal ~= 0 then
			failure = failure or ("signal " .. signal)
		end
		finish()
	end)
	if not handle then
		stdout:close()
		return deliver(nil, "spawn: " .. err)
	end

	local function read(read_err, chunk)
		if read_err then
			failure = "read: " .. read_err
		elseif chunk then
			chunks[#chunks + 1] = chunk
			return
		end
		stdout:close()
		stdout = nil
		finish()
	end
	local reading, read_err = stdout:read_start(read)
	if not reading then
		read(read_err)
	end
end

return M
