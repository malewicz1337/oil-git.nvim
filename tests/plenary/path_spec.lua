describe("path", function()
	local path

	before_each(function()
		package.loaded["oil-git.path"] = nil
		path = require("oil-git.path")
	end)

	describe("platform detection", function()
		it("should have correct is_windows and sep values", function()
			assert.is_boolean(path.is_windows)
			assert.is_string(path.sep)
			assert.equals(1, #path.sep)

			if path.is_windows then
				assert.equals("\\", path.sep)
			else
				assert.equals("/", path.sep)
			end
		end)
	end)

	describe("split", function()
		it("uses both slash styles on Windows only", function()
			path.is_windows, path.sep = true, "\\"
			assert.same({ "foo", "bar", "baz" }, path.split("foo/bar/baz"))
			assert.same({ "foo", "bar", "baz" }, path.split("foo\\bar\\baz"))
			assert.same({ "foo", "bar", "baz" }, path.split("foo/bar\\baz"))
			assert.same(
				{ "C:", "Users", "test" },
				path.split("C:\\Users\\test")
			)
			path.is_windows, path.sep = false, "/"
			assert.same({ "foo", "bar\\baz" }, path.split("foo/bar\\baz"))
			assert.same({ "foo\\bar\\" }, path.split("foo\\bar\\"))
		end)

		it("should handle leading and trailing separators", function()
			assert.same({ "foo", "bar" }, path.split("/foo/bar"))
			assert.same({ "foo", "bar" }, path.split("foo/bar/"))
			assert.same({ "foo", "bar" }, path.split("/foo/bar/"))
		end)

		it("should handle edge cases", function()
			assert.same({}, path.split(""))
			assert.same({}, path.split("///"))
			assert.same({ "foo" }, path.split("foo"))
			assert.same(
				{ "a", "b", "c", "d", "e", "f", "g" },
				path.split("a/b/c/d/e/f/g")
			)
		end)

		it("should handle nil input", function()
			assert.same({}, path.split(nil))
		end)

		it("should handle special path components", function()
			assert.same({ "src", "file.lua" }, path.split("src/file.lua"))
			assert.same(
				{ "my folder", "my file.txt" },
				path.split("my folder/my file.txt")
			)
			assert.same(
				{ "home", ".config", "nvim" },
				path.split("/home/.config/nvim")
			)
			assert.same(
				{ "home", "..", "etc", "passwd" },
				path.split("/home/../etc/passwd")
			)
		end)
	end)

	describe("join", function()
		it("should join path segments with separator", function()
			local expected = "foo" .. path.sep .. "bar" .. path.sep .. "baz"
			assert.equals(expected, path.join("foo", "bar", "baz"))
		end)

		it("should handle edge cases", function()
			assert.equals("", path.join())
			assert.equals("foo", path.join("foo"))
			local expected = "foo" .. path.sep .. "bar"
			assert.equals(expected, path.join("foo", "bar"))
		end)
	end)

	describe("git_to_os", function()
		it("should convert git paths to OS-specific paths", function()
			if path.is_windows then
				assert.equals("foo\\bar\\baz", path.git_to_os("foo/bar/baz"))
				assert.equals(
					"\\home\\user\\project",
					path.git_to_os("/home/user/project")
				)
				assert.equals(
					".\\src\\file.lua",
					path.git_to_os("./src/file.lua")
				)
			else
				assert.equals("foo/bar/baz", path.git_to_os("foo/bar/baz"))
				assert.equals(
					"/home/user/project",
					path.git_to_os("/home/user/project")
				)
				assert.equals(
					"./src/file.lua",
					path.git_to_os("./src/file.lua")
				)
			end
		end)

		it("should handle edge cases", function()
			assert.equals("", path.git_to_os(""))
			assert.equals("file.txt", path.git_to_os("file.txt"))
		end)
	end)

	describe("git_to_os with mocked Windows", function()
		it("should convert forward slashes on mocked Windows", function()
			local orig_is_windows = path.is_windows

			path.is_windows = true
			local result = path.git_to_os("C:/Users/test/project")
			assert.equals("C:\\Users\\test\\project", result)

			path.is_windows = orig_is_windows
		end)

		it("should not convert on mocked Unix", function()
			local orig_is_windows = path.is_windows

			path.is_windows = false
			local result = path.git_to_os("C:/Users/test/project")
			assert.equals("C:/Users/test/project", result)

			path.is_windows = orig_is_windows
		end)

		it("should handle UNC paths on mocked Windows", function()
			local orig_is_windows = path.is_windows

			path.is_windows = true
			local result = path.git_to_os("//server/share/folder")
			assert.equals("\\\\server\\share\\folder", result)

			path.is_windows = orig_is_windows
		end)

		it("should handle mixed slashes on mocked Windows", function()
			local orig_is_windows = path.is_windows

			path.is_windows = true
			local result = path.git_to_os("C:/Users\\test/project")
			assert.equals("C:\\Users\\test\\project", result)

			path.is_windows = orig_is_windows
		end)

		it("should handle git rev-parse output on mocked Windows", function()
			local orig_is_windows = path.is_windows

			path.is_windows = true
			local git_output = "C:/Users/newholder/projects/my-repo"
			local normalized = path.git_to_os(git_output)
			assert.equals("C:\\Users\\newholder\\projects\\my-repo", normalized)

			path.is_windows = orig_is_windows
		end)
	end)

	describe("POSIX paths", function()
		before_each(function()
			path.is_windows, path.sep = false, "/"
		end)

		it("trims only separators and preserves filesystem roots", function()
			assert.equals("", path.remove_trailing_slash(""))
			assert.equals("/", path.remove_trailing_slash("/"))
			assert.equals("/", path.remove_trailing_slash("///"))
			assert.equals(
				"/repo/dir",
				path.remove_trailing_slash("/repo/dir///")
			)
			assert.equals("/repo\\", path.remove_trailing_slash("/repo\\/"))
			assert.equals("/repo/\\", path.remove_trailing_slash("/repo/\\"))
			assert.equals("C:\\", path.remove_trailing_slash("C:\\"))
		end)

		it("joins without changing POSIX filenames", function()
			assert.equals("/file", path.join("/", "file"))
			assert.equals(
				"/repo/src/file",
				path.join("/repo/", "src/", "/file")
			)
			assert.equals("/repo/dir\\", path.join("/repo///", "dir\\"))
			assert.equals("/repo\\/file", path.join("/repo\\", "file"))
		end)

		it("stops at the filesystem root", function()
			assert.equals("/repo", path.dirname("/repo/dir///"))
			assert.equals("/", path.dirname("/repo\\dir/"))
			assert.is_nil(path.dirname("/"))
			assert.equals("file", path.relative("/", "/file"))
			assert.equals("", path.relative("/", "/"))
		end)

		it("matches only whole components with the same case", function()
			assert.is_true(path.is_within("/repo/", "/repo"))
			assert.is_true(path.is_within("/repo", "/repo/nested/dir"))
			assert.is_true(path.is_within("/", "/repo"))
			assert.is_false(path.is_within("/repo", "/repo2/dir"))
			assert.is_false(path.is_within("/repo", "/repo\\dir"))
			assert.is_false(path.is_within("/repo", "/Repo/dir"))
			assert.is_false(path.is_within("/repo/", "/re"))
			assert.is_false(path.is_within("", "/repo"))
			assert.is_false(path.is_within("repo", "repo/file"))
			assert.is_false(path.is_within(nil, "/repo"))
			assert.is_false(path.is_within("/repo", nil))
			assert.is_nil(path.relative("/repo", "/repo2/file"))
			assert.equals("a\\b", path.relative("/repo/", "/repo/a\\b/"))
		end)
	end)

	describe("Windows paths", function()
		before_each(function()
			path.is_windows, path.sep = true, "\\"
		end)

		it("keeps drive and UNC roots absolute", function()
			assert.equals("C:\\", path.remove_trailing_slash("C:\\\\"))
			assert.equals("C:/", path.remove_trailing_slash("C:/"))
			assert.equals("C:\\repo", path.remove_trailing_slash("C:\\repo/\\"))
			local share = "\\\\server\\share\\"
			assert.equals(share, path.remove_trailing_slash(share))
			assert.equals(share, path.remove_trailing_slash(share .. "/"))
			assert.equals("C:\\file", path.join("C:/", "file"))
			assert.equals(
				share .. "dir\\file",
				path.join(share, "dir/", "file")
			)
			assert.equals("C:\\", path.dirname("C:\\repo\\"))
			assert.is_nil(path.dirname("C:/"))
			assert.equals(share, path.dirname(share .. "dir/"))
			assert.is_nil(path.dirname(share))
			assert.is_nil(path.dirname("//server/share"))
		end)

		it("compares whole components across slash styles and case", function()
			assert.is_true(path.is_within("C:/", "c:\\"))
			assert.is_true(path.is_within("C:\\Repo\\", "c:/repo/file"))
			assert.equals("Src\\File", path.relative("C:/", "c:\\Src/File"))
			assert.is_false(path.is_within("C:", "C:/file"))
			assert.is_false(path.is_within("C:repo", "C:repo/file"))
			assert.is_false(path.is_within("C:/", "C:file"))
			assert.is_false(path.is_within("C:/repo", "c:\\repo2\\file"))
			assert.is_false(path.is_within("C:/repo", "D:/repo/file"))
		end)

		it("does not cross UNC servers, shares or prefix boundaries", function()
			local share = "\\\\Server\\Share\\"
			assert.is_true(path.is_within(share, "//server/share"))
			assert.is_true(path.is_within("//server/share", share))
			assert.equals("File", path.relative(share, "//server/share/File"))
			assert.is_false(path.is_within(share, "//other/share/file"))
			assert.is_false(path.is_within(share, "//server/share2/file"))
			assert.is_false(path.is_within("//server", share))
			assert.is_false(path.is_within("/", share))
		end)
	end)
end)
