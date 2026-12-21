describe("trie", function()
	local trie
	local path

	before_each(function()
		package.loaded["oil-git.trie"] = nil
		package.loaded["oil-git.path"] = nil
		package.loaded["oil-git.status_mapper"] = nil
		package.loaded["oil-git.constants"] = nil
		trie = require("oil-git.trie")
		path = require("oil-git.path")
	end)

	describe("create_node", function()
		it("should create node with correct structure", function()
			local node = trie.create_node()
			assert.is_table(node)
			assert.is_table(node.children)
			assert.same({}, node.children)
			assert.is_nil(node.status)
			assert.equals(0, node.priority)
			assert.is_nil(node.marker)
			assert.is_nil(node.subtree_status)
		end)

		it("should create independent nodes", function()
			local node1 = trie.create_node()
			local node2 = trie.create_node()
			node1.priority = 5
			node1.status = "M "
			node1.children["foo"] = trie.create_node()

			assert.equals(0, node2.priority)
			assert.is_nil(node2.status)
			assert.same({}, node2.children)
		end)
	end)

	describe("insert", function()
		it("should create path nodes for single file", function()
			local root = trie.create_node()
			local git_root = "/repo"
			trie.insert(root, "/repo/src/file.lua", "M ", git_root)

			assert.is_not_nil(root.children["src"])
			assert.is_not_nil(root.children["src"].children["file.lua"])
		end)

		it(
			"should set status only on leaf node, not intermediate directories",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/src/file.lua", "M ", git_root)

				assert.is_nil(root.children["src"].status)
				assert.equals(0, root.children["src"].priority)
				assert.equals(
					"M ",
					root.children["src"].children["file.lua"].status
				)
				assert.equals(
					7,
					root.children["src"].children["file.lua"].priority
				)
			end
		)

		it("should handle multiple files in same directory", function()
			local root = trie.create_node()
			local git_root = "/repo"

			trie.insert(root, "/repo/src/a.lua", "A ", git_root) -- ADDED = 4
			trie.insert(root, "/repo/src/b.lua", "M ", git_root) -- MODIFIED_STAGED = 7
			trie.insert(root, "/repo/src/c.lua", "??", git_root) -- UNTRACKED = 2

			assert.is_nil(root.children["src"].status)
			assert.equals("A ", root.children["src"].children["a.lua"].status)
			assert.equals("M ", root.children["src"].children["b.lua"].status)
			assert.equals("??", root.children["src"].children["c.lua"].status)
		end)

		it("should handle deeply nested paths", function()
			local root = trie.create_node()
			local git_root = "/repo"
			trie.insert(root, "/repo/a/b/c/d/file.lua", "A ", git_root)

			assert.is_not_nil(root.children["a"])
			assert.is_not_nil(root.children["a"].children["b"])
			assert.is_not_nil(root.children["a"].children["b"].children["c"])
			local d_node =
				root.children["a"].children["b"].children["c"].children["d"]
			assert.is_not_nil(d_node)
			assert.is_not_nil(d_node.children["file.lua"])
			assert.equals("A ", d_node.children["file.lua"].status)
		end)

		it("should ignore zero priority status codes", function()
			local root = trie.create_node()
			local git_root = "/repo"
			trie.insert(root, "/repo/file.lua", "XX", git_root)

			assert.same({}, root.children)
		end)

		it("should handle files in different directories", function()
			local root = trie.create_node()
			local git_root = "/repo"

			trie.insert(root, "/repo/src/file.lua", "A ", git_root)
			trie.insert(root, "/repo/tests/test.lua", "M ", git_root)

			assert.is_not_nil(root.children["src"])
			assert.is_not_nil(root.children["tests"])
			assert.equals(
				"A ",
				root.children["src"].children["file.lua"].status
			)
			assert.equals(
				"M ",
				root.children["tests"].children["test.lua"].status
			)
		end)

		it("should handle root-level files", function()
			local root = trie.create_node()
			local git_root = "/repo"
			trie.insert(root, "/repo/file.lua", "M ", git_root)

			assert.is_not_nil(root.children["file.lua"])
			assert.equals("M ", root.children["file.lua"].status)
		end)

		it("only inherits explicit directory markers", function()
			for _, code in ipairs({ "!!", "??" }) do
				local root = trie.create_node()
				trie.insert(root, "/repo/dir", code, "/repo", true)
				trie.insert(root, "/repo/file", code, "/repo", false)
				assert.equals(code, trie.lookup(root, "/repo/dir/a", "/repo"))
				assert.is_nil(trie.lookup(root, "/repo/file/a", "/repo"))
			end
		end)

		it("resolves rename/copy ties in either insertion order", function()
			for _, order in ipairs({ { "R ", "C " }, { "C ", "R " } }) do
				local root = trie.create_node()
				trie.insert_relative(root, "dir/a", order[1])
				trie.insert_relative(root, "dir/b", order[2])
				assert.equals("R ", trie.lookup(root, "/repo/dir", "/repo"))

				for _, code in ipairs(order) do
					trie.insert_relative(root, "same", code)
					trie.insert_relative(root, "wt/a", code:reverse())
				end
				assert.equals("R ", trie.lookup(root, "/repo/same", "/repo"))
				assert.equals(" R", trie.lookup(root, "/repo/wt", "/repo"))
			end
		end)
	end)

	describe("lookup", function()
		it("should return nil for nil root", function()
			local result = trie.lookup(nil, "/repo/src", "/repo")
			assert.is_nil(result)
		end)

		it("should return nil for nil git_root", function()
			local root = trie.create_node()
			local result = trie.lookup(root, "/repo/src", nil)
			assert.is_nil(result)
		end)

		it("should return nil for non-existent path", function()
			local root = trie.create_node()
			local result = trie.lookup(root, "/repo/nonexistent", "/repo")
			assert.is_nil(result)
		end)

		it("should return status for file path", function()
			local root = trie.create_node()
			local git_root = "/repo"
			trie.insert(root, "/repo/src/file.lua", "A ", git_root)

			local result = trie.lookup(root, "/repo/src/file.lua", git_root)
			assert.equals("A ", result)
		end)

		it(
			"should compute directory status from children (highest priority)",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/src/a.lua", "??", git_root) -- UNTRACKED = 2
				trie.insert(root, "/repo/src/b.lua", "M ", git_root) -- MODIFIED_STAGED = 7

				local result = trie.lookup(root, "/repo/src", git_root)
				assert.equals("M ", result)
			end
		)

		it(
			"should compute unstaged modified directory status from children",
			function()
				local root = trie.create_node()
				local git_root = "/repo"

				trie.insert(root, "/repo/src/a.lua", " M", git_root)
				trie.insert(root, "/repo/src/b.lua", "??", git_root)

				local result = trie.lookup(root, "/repo/src", git_root)
				assert.equals(" M", result)
			end
		)

		it(
			"should prefer staged modified over unstaged for directories",
			function()
				local root = trie.create_node()
				local git_root = "/repo"

				trie.insert(root, "/repo/src/a.lua", " M", git_root)
				trie.insert(root, "/repo/src/b.lua", "M ", git_root)

				local result = trie.lookup(root, "/repo/src", git_root)
				assert.equals("M ", result)
			end
		)

		it("should handle trailing forward slash in lookup path", function()
			local root = trie.create_node()
			local git_root = "/repo"
			trie.insert(root, "/repo/src/file.lua", "M ", git_root)

			local result = trie.lookup(root, "/repo/src/", git_root)
			assert.equals("M ", result)
		end)

		it("treats POSIX backslashes as part of the filename", function()
			path.is_windows, path.sep = false, "/"
			local root = trie.create_node()
			trie.insert(root, "/repo/src/file.lua", "M ", "/repo")
			trie.insert(root, "/repo/src\\file.lua", "A ", "/repo")
			assert.is_nil(trie.lookup(root, "/repo/src\\", "/repo"))
			local lookup = trie.directory(root, "/repo", "/repo")
			assert.equals("A ", lookup("src\\file.lua", false))
			assert.equals("M ", lookup("src", true))
		end)

		it("folds Windows paths and preserves root-level names", function()
			path.is_windows, path.sep = true, "\\"
			for _, dir in ipairs({ "C:/", "//Server/Share/" }) do
				local root = trie.create_node()
				trie.insert(root, dir .. "Src\\File", "M ", dir)
				local lookup = trie.directory(root, dir .. "src", dir:lower())
				assert.equals("M ", lookup("file", false))
				assert.equals("M ", trie.lookup(root, dir .. "SRC\\", dir))
			end
		end)

		it(
			"preserves exact Windows spellings when folded names collide",
			function()
				path.is_windows, path.sep = true, "\\"
				local root = trie.create_node()
				trie.insert_relative(root, "Foo", " M")
				trie.insert_relative(root, "foo", "??")
				local lookup = trie.directory(root, "C:/repo", "C:/repo")
				assert.equals(" M", lookup("Foo", false))
				assert.equals("??", lookup("foo", false))
				assert.is_nil(lookup("FOO", false))
			end
		)

		it("should return nil for partial path match", function()
			local root = trie.create_node()
			local git_root = "/repo"
			trie.insert(root, "/repo/src/deep/file.lua", "M ", git_root)

			local result = trie.lookup(root, "/repo/sr", git_root)
			assert.is_nil(result)
		end)

		it(
			"should compute status for intermediate directories from descendants",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/a/b/c/file.lua", "UU", git_root)

				assert.equals("UU", trie.lookup(root, "/repo/a", git_root))
				assert.equals("UU", trie.lookup(root, "/repo/a/b", git_root))
				assert.equals("UU", trie.lookup(root, "/repo/a/b/c", git_root))
			end
		)

		it("should return nil for empty path relative to git_root", function()
			local root = trie.create_node()
			local git_root = "/repo"
			trie.insert(root, "/repo/file.lua", "M ", git_root)

			local result = trie.lookup(root, "/repo", git_root)
			assert.is_nil(result)
		end)

		it("should handle complex directory hierarchies", function()
			local root = trie.create_node()
			local git_root = "/repo"

			trie.insert(root, "/repo/src/components/Button.tsx", "M ", git_root)
			trie.insert(root, "/repo/src/components/Input.tsx", "A ", git_root)
			trie.insert(root, "/repo/src/utils/helpers.ts", "??", git_root)
			trie.insert(root, "/repo/tests/unit/test.ts", "UU", git_root)

			assert.equals(
				"M ",
				trie.lookup(root, "/repo/src/components", git_root)
			)

			assert.equals("??", trie.lookup(root, "/repo/src/utils", git_root))

			assert.equals("UU", trie.lookup(root, "/repo/tests", git_root))

			assert.equals("M ", trie.lookup(root, "/repo/src", git_root))
		end)
	end)

	describe("exclude_ignored parameter", function()
		it(
			"should exclude ignored files when exclude_ignored is true",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/src/.DS_Store", "!!", git_root, false)

				local result =
					trie.lookup(root, "/repo/src/.DS_Store", git_root, true)
				assert.is_nil(result)

				result =
					trie.lookup(root, "/repo/src/.DS_Store", git_root, false)
				assert.equals("!!", result)
			end
		)

		it(
			"should exclude ignored status from directory when exclude_ignored",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/src/.DS_Store", "!!", git_root, false)
				trie.insert(root, "/repo/src/file.lua", "M ", git_root, false)

				local result = trie.lookup(root, "/repo/src", git_root, true)
				assert.equals("M ", result)
			end
		)

		it(
			"should return nil for directory with only ignored when exclude_ignored",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/src/.DS_Store", "!!", git_root, false)
				trie.insert(root, "/repo/src/.env", "!!", git_root, false)

				local result = trie.lookup(root, "/repo/src", git_root, true)
				assert.is_nil(result)

				result = trie.lookup(root, "/repo/src", git_root, false)
				assert.equals("!!", result)
			end
		)

		it(
			"should return ignored status when exclude_ignored is false",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/node_modules", "!!", git_root, true)

				local result =
					trie.lookup(root, "/repo/node_modules", git_root, false)
				assert.equals("!!", result)
			end
		)

		it(
			"should return nil for ignored directory when exclude_ignored is true",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/node_modules", "!!", git_root, true)

				local result =
					trie.lookup(root, "/repo/node_modules", git_root, true)
				assert.is_nil(result)
			end
		)
	end)

	describe("ignored directory inheritance", function()
		it(
			"should inherit ignored status for paths inside ignored directory",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/node_modules", "!!", git_root, true)

				assert.equals(
					"!!",
					trie.lookup(
						root,
						"/repo/node_modules/lodash",
						git_root,
						false
					)
				)
				assert.equals(
					"!!",
					trie.lookup(
						root,
						"/repo/node_modules/lodash/index.js",
						git_root,
						false
					)
				)
			end
		)

		it(
			"should return nil for ignored dir children when exclude_ignored",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/node_modules", "!!", git_root, true)

				assert.is_nil(
					trie.lookup(
						root,
						"/repo/node_modules/lodash",
						git_root,
						true
					)
				)
				assert.is_nil(
					trie.lookup(
						root,
						"/repo/node_modules/lodash/index.js",
						git_root,
						true
					)
				)
			end
		)

		it(
			"should NOT inherit ignored status from file to sibling paths",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/src/.DS_Store", "!!", git_root, false)

				assert.is_nil(
					trie.lookup(root, "/repo/src/file.lua", git_root, false)
				)
				assert.is_nil(
					trie.lookup(root, "/repo/src/subdir", git_root, false)
				)
			end
		)
	end)

	describe("untracked directory inheritance", function()
		it(
			"should inherit untracked status for paths inside untracked directory",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/untracked_dir", "??", git_root, true)

				assert.equals(
					"??",
					trie.lookup(root, "/repo/untracked_dir", git_root)
				)
				assert.equals(
					"??",
					trie.lookup(root, "/repo/untracked_dir/subdir", git_root)
				)
				assert.equals(
					"??",
					trie.lookup(root, "/repo/untracked_dir/file.txt", git_root)
				)
			end
		)

		it(
			"should NOT inherit untracked status from file to sibling paths",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(
					root,
					"/repo/src/new_file.lua",
					"??",
					git_root,
					false
				)

				assert.equals("??", trie.lookup(root, "/repo/src", git_root))
				assert.is_nil(
					trie.lookup(root, "/repo/src/other_file.lua", git_root)
				)
			end
		)

		it(
			"should not inherit non-untracked status to non-existent paths",
			function()
				local root = trie.create_node()
				local git_root = "/repo"
				trie.insert(root, "/repo/src/file.lua", "M ", git_root)

				assert.equals("M ", trie.lookup(root, "/repo/src", git_root))
				assert.is_nil(
					trie.lookup(root, "/repo/src/nonexistent", git_root)
				)
			end
		)
	end)

	describe("directory", function()
		it("selects specific records before filtering ignored", function()
			for _, order in ipairs({ { 1, 2, 3, 4 }, { 4, 3, 2, 1 } }) do
				local records = {
					{ "new", "??", true },
					{ "new/cache", "!!", true },
					{ "new/cache/tracked", " T" },
					{ "new/cache/nested", "??", true },
				}
				local root = trie.create_node()
				for _, i in ipairs(order) do
					trie.insert_relative(root, unpack(records[i]))
				end
				local new, marker = trie.directory(root, "/new", "/")
				assert.equals("??", marker)
				assert.equals(" T", new("cache", true, true))
				assert.equals("??", new("other", false))
				local cache, inherited = trie.directory(root, "/new/cache", "/")
				assert.equals("!!", inherited)
				assert.equals(" T", cache("tracked", false, true))
				assert.equals("??", cache("nested", true, true))
				assert.equals("!!", cache("other", false))
				assert.is_nil(cache("other", false, true))
				local deep = trie.directory(root, "/new/cache/nested/more", "/")
				assert.equals("??", deep("file", false, true))
			end
		end)

		it(
			"keeps mixed directories untracked inside a collapsed tree",
			function()
				local root = trie.create_node()
				trie.insert_relative(root, "new/sub/log", "!!")
				trie.insert_relative(root, "new", "??", true)
				local lookup = trie.directory(root, "/new", "/")
				assert.equals("??", lookup("sub", true))
				assert.equals("??", lookup("sub", true, true))
				assert.equals("??", trie.lookup(root, "/new/sub", "/"))
				assert.equals("!!", trie.lookup(root, "/new/sub/log", "/"))
			end
		)

		it("does not fall back to ?? when a specific !! is hidden", function()
			local root = trie.create_node()
			trie.insert_relative(root, "new", "??", true)
			trie.insert_relative(root, "new/cache", "!!", true)
			trie.insert_relative(root, "new/log", "!!", false)
			local lookup = trie.directory(root, "/new/", "/")
			assert.equals("!!", lookup("cache", true))
			assert.is_nil(lookup("cache", true, true))
			assert.is_nil(lookup("log", false, true))
			assert.is_nil(trie.lookup(root, "/new/cache/more", "/", true))
			assert.equals("!!", trie.lookup(root, "/new/cache/more", "/"))
		end)

		it("never assigns deleted descendants to a replacement file", function()
			local root = trie.create_node()
			trie.insert_relative(root, "old/removed", "D ")
			local lookup = trie.directory(root, "/repo", "/repo")
			assert.equals("D ", lookup("old", true))
			assert.is_nil(lookup("old", false))
			assert.is_nil(lookup("sibling", false))
			assert.is_nil(lookup("sibling", true))
			assert.is_nil(trie.directory(root, "/repo/clean", "/repo"))
			trie.insert_relative(root, "old", "??")
			assert.equals("??", lookup("old", false))
			assert.equals("D ", lookup("old", true))
		end)
	end)

	describe("path validation edge cases", function()
		it("rejects missing, root, parent, and sibling paths", function()
			local root = trie.create_node()
			trie.insert(root, nil, "M ", "/repo")
			trie.insert(root, "/repo/file.lua", "M ", nil)
			for _, p in ipairs({ "/re", "/repo", "/repo2/a", "/other/file" }) do
				trie.insert(root, p, "M ", "/repo")
				assert.is_nil(trie.lookup(root, p, "/repo"))
			end
			assert.same({}, root.children)
			trie.insert(root, "/repo/a", "M ", "/repo")
			assert.is_nil(trie.lookup(root, "/repo2/a", "/repo"))
			assert.is_nil(trie.directory(root, "/repo2", "/repo"))
		end)
	end)

	describe("trailing slash normalization", function()
		it("should handle filepath with trailing slash", function()
			local root = trie.create_node()
			trie.insert(root, "/repo/untracked_dir/", "??", "/repo")

			assert.is_not_nil(root.children["untracked_dir"])
			assert.equals("??", root.children["untracked_dir"].status)
		end)

		it("should handle git_root with trailing slash in insert", function()
			local root = trie.create_node()
			trie.insert(root, "/repo/src/file.lua", "M ", "/repo/")

			assert.is_not_nil(root.children["src"])
			assert.equals(
				"M ",
				root.children["src"].children["file.lua"].status
			)
		end)

		it(
			"should handle mismatched trailing slashes between insert and lookup",
			function()
				local root = trie.create_node()
				trie.insert(root, "/repo/dir/", "??", "/repo/")

				local result = trie.lookup(root, "/repo/dir", "/repo")
				assert.equals("??", result)
			end
		)
	end)
end)
