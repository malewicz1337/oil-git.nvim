.PHONY: test test-file lint luacheck format check setup fl

TESTS_DIR := tests/plenary
MINIMAL_INIT := tests/minimal_init.lua
LUA_DIRS := lua/ plugin/ ftplugin/ tests/
TEST_CMD = nvim --headless --noplugin -u $(MINIMAL_INIT) \
	-c "PlenaryBustedDirectory $(1) {minimal_init='$(MINIMAL_INIT)', sequential=true}" \
	-c "1cquit"

test:
	@test -n "$(wildcard $(TESTS_DIR)/*_spec.lua)" || { echo "No specs found"; exit 1; }
	@$(call TEST_CMD,$(TESTS_DIR))

test-file:
	@test -f "$(FILE)" && test -n "$(filter %_spec.lua,$(FILE))" || \
		{ echo "Usage: make test-file FILE=tests/plenary/path_spec.lua"; exit 1; }
	@$(call TEST_CMD,$(FILE))

lint:
	@stylua --check $(LUA_DIRS)

luacheck:
	@luacheck $(LUA_DIRS)

format:
	@stylua $(LUA_DIRS)

check: lint luacheck test
	@echo "All checks passed"

setup:
	@git config core.hooksPath .githooks
	@echo "Git hooks configured to use .githooks/"

fl: format lint luacheck
