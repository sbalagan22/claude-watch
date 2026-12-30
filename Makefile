# claude_watch
#
# make build      release build of the app (universal)
# make debug      debug build
# make test       all tests
# make previews   draw the screens to build/previews
# make run SUFFIX=x    build and launch a development copy of its own
# make stop SUFFIX=x   quit that copy and nothing else
# make remove SUFFIX=x quit that copy and delete everything it made
# make install-hooks   add the hooks to Claude Code's settings.json
# make uninstall-hooks remove them again
# make idle-cpu   measure idle CPU of a running instance
#
# SUFFIX gives a copy its own bundle ID, name, data folder, socket and Claude
# Code settings. Without it you build the real app.

# pipefail needs bash. Without it a failed xcodebuild is hidden by the grep after it.
SHELL    := /bin/bash

PROJECT  := ClaudeWatch.xcodeproj
SCHEME   := ClaudeWatch
CONFIG   := Release
SUFFIX   ?=
DERIVED  := build$(if $(SUFFIX),/$(SUFFIX))
# Outside Documents, where macOS would ask for permission at every new build.
TEST_HOME := $(HOME)/Library/Caches/claude-watch/test-home
IDENTITY := $(if $(SUFFIX),CW_SUFFIX=-$(SUFFIX) CW_NAME_SUFFIX=" $(SUFFIX)")
APP      := $(DERIVED)/Build/Products/$(CONFIG)/ClaudeWatch.app

.PHONY: all build debug test previews run stop clean generate install-hooks uninstall-hooks idle-cpu lint

all: build

generate: $(PROJECT)

# Sources are listed in the project, so a new file needs a new project.
$(PROJECT): project.yml $(shell find macapp tests -type d)
	@command -v xcodegen >/dev/null || { echo "xcodegen not found: brew install xcodegen"; exit 1; }
	xcodegen generate

build: generate
	@set -o pipefail; xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIG) \
		-derivedDataPath $(DERIVED) $(IDENTITY) ONLY_ACTIVE_ARCH=NO build 2>&1 | \
		{ grep -E '(: (error|warning):|BUILD|^xcodebuild: error)' || true; }
	@echo "built: $(APP)"
	@lipo -archs "$(APP)/Contents/MacOS/ClaudeWatch" | sed 's/^/architectures: /'

debug: generate
	@set -o pipefail; xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DERIVED) $(IDENTITY) build 2>&1 | \
		{ grep -E '(: (error|warning):|BUILD|^xcodebuild: error)' || true; }

# The test host is the real app, so it gets a throwaway home directory and
# never reads or prunes the sessions of a copy you are actually using.
test: generate
	@mkdir -p $(TEST_HOME)
	@set -o pipefail; TEST_RUNNER_CFFIXED_USER_HOME=$(TEST_HOME) \
		xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DERIVED) test 2>&1 | tee $(DERIVED)/test.log | \
		{ grep -E '(Test Case.*(failed|skipped)|: error:|^xcodebuild: error|\*\* TEST|Executed)' || true; }
	@grep -q 'TEST SUCCEEDED' $(DERIVED)/test.log || { echo "tests did not succeed: see $(DERIVED)/test.log"; exit 1; }

# Draws every screen in RenderPreviewTests from fixtures.
previews: generate
	@rm -rf $(DERIVED)/previews; mkdir -p $(DERIVED)/previews $(TEST_HOME)
	@set -o pipefail; TEST_RUNNER_CFFIXED_USER_HOME=$(TEST_HOME) \
		TEST_RUNNER_CW_PREVIEWS=$(CURDIR)/$(DERIVED)/previews \
		xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug -derivedDataPath $(DERIVED) \
		-only-testing:ClaudeWatchTests/RenderPreviewTests test 2>&1 | \
		{ grep -E '(: error:|\*\* TEST|Executed)' || true; }
	@ls $(DERIVED)/previews

# Only ever a development copy, so it cannot touch the installed app or the
# real ~/.claude. The pattern matches this copy's own path.
run stop install-hooks uninstall-hooks: PATTERN = $(CURDIR)/$(APP)/Contents/MacOS/ClaudeWatch
run: need-suffix build stop
	open -n "$(APP)" $(if $(OPEN),--args -open $(OPEN))

stop: need-suffix
	@pkill -f "^$(PATTERN)" || true

# Quits a development copy and deletes its data, settings and build.
remove: need-suffix stop
	rm -rf "$(HOME)/Library/Application Support/claude_watch-$(SUFFIX)" "$(CURDIR)/build/$(SUFFIX)"
	@defaults delete com.sukhman.claudewatch-$(SUFFIX) 2>/dev/null || true

.PHONY: need-suffix remove
need-suffix:
	@[[ "$(SUFFIX)" =~ ^[a-z0-9]{1,12}$$ ]] || { echo "Give the copy a short name of its own: make run SUFFIX=x"; exit 1; }

# Honours CLAUDE_CONFIG_DIR.
install-hooks: build
	"$(APP)/Contents/MacOS/ClaudeWatch" --install-hooks

uninstall-hooks: build
	"$(APP)/Contents/MacOS/ClaudeWatch" --uninstall-hooks

idle-cpu:
	@bash scripts/measure-idle-cpu.sh

clean:
	rm -rf $(DERIVED) $(PROJECT)
