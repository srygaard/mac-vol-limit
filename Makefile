LABEL  := com.user.vol-limit
BIN    := $(HOME)/.local/bin/vol-limit
PLIST  := $(HOME)/Library/LaunchAgents/$(LABEL).plist
LOG    := $(HOME)/Library/Logs/vol-limit.log
DOMAIN := gui/$(shell id -u)
CONFIG_DIR := $(HOME)/.config/vol-limit
CONFIG     := $(CONFIG_DIR)/config
CONTAINER  := $(HOME)/Library/Containers/$(LABEL)

.PHONY: build config run install uninstall purge restart status logs clean

build: build/vol-limit

SOURCES := $(wildcard Sources/*.swift)

# The App Sandbox needs a bundle identifier, so an Info.plist is embedded in
# the binary. Signed ad hoc with the hardened runtime and the sandbox
# entitlements: no network, and read-only access to ~/.config/vol-limit only.
build/vol-limit: $(SOURCES) signing/Info.plist signing/vol-limit.entitlements
	@mkdir -p build
	swiftc -O -swift-version 5 -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker signing/Info.plist -o $@ $(SOURCES)
	codesign --force --sign - --options runtime --identifier $(LABEL) --entitlements signing/vol-limit.entitlements $@

# The program only reads its config, so create it here (private to you) if missing.
config:
	@install -d -m 700 $(CONFIG_DIR)
	@chmod 700 $(CONFIG_DIR)
	@test -f $(CONFIG) || { install -m 600 config.default $(CONFIG) && echo "Created $(CONFIG)"; }
	@chmod 600 $(CONFIG)

run: build config
	./build/vol-limit

# bootout returns before the service is fully gone; wait for it (up to ~5s)
# so the following bootstrap doesn't fail with "Input/output error".
define unload
	@launchctl bootout $(DOMAIN)/$(LABEL) 2>/dev/null || true
	@for i in $$(seq 50); do launchctl print $(DOMAIN)/$(LABEL) >/dev/null 2>&1 || exit 0; sleep 0.1; done; \
		echo "timed out waiting for $(LABEL) to unload" >&2; exit 1
endef

install: build config
	@mkdir -p $(dir $(BIN)) $(dir $(PLIST)) $(dir $(LOG))
	$(unload)
	install -m 700 build/vol-limit $(BIN)
	sed -e 's|@BIN@|$(BIN)|' -e 's|@LOG@|$(LOG)|' launchd/$(LABEL).plist > build/$(LABEL).plist
	install -m 600 build/$(LABEL).plist $(PLIST)
	@test ! -f $(LOG) || chmod 600 $(LOG)
	launchctl bootstrap $(DOMAIN) $(PLIST)
	@echo "Installed. Settings: ~/.config/vol-limit/config  Logs: $(LOG)"

# Removes the program but keeps your settings, like `brew uninstall`.
uninstall:
	$(unload)
	rm -f $(PLIST) $(BIN)
	@echo "Kept your config ($(CONFIG_DIR)), the log and the sandbox container. Run 'make purge' to remove them too."

# uninstall, plus the config, the log and the sandbox container macOS created.
purge: uninstall
	rm -rf $(CONFIG_DIR)
	rm -f $(LOG)
	@rm -rf $(CONTAINER) 2>/dev/null || true
	@if [ -e $(CONTAINER) ]; then \
		echo "macOS would not let 'rm' delete $(CONTAINER) (sandbox containers can be protected)."; \
		echo "Delete it in Finder: Go > Go to Folder... > ~/Library/Containers"; \
	fi

restart:
	launchctl kickstart -k $(DOMAIN)/$(LABEL)

status:
	launchctl print $(DOMAIN)/$(LABEL) | head -20

logs:
	tail -f $(LOG)

clean:
	rm -rf build
