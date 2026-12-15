APP := build/staging.noindex/Tunage.app
INSTALL_DIR := $(HOME)/Applications
INSTALLED_APP := $(INSTALL_DIR)/Tunage.app
SOURCES := $(wildcard Sources/*.swift)
ARCH := $(shell uname -m)
MIN_MACOS := 14.0
SIGNATURE := $(APP)/Contents/_CodeSignature/CodeResources
ICON := $(APP)/Contents/Resources/Tunage.icns
ICONSET := $(dir $(APP))Tunage.iconset

.PHONY: all install uninstall run
all: $(SIGNATURE)

$(SIGNATURE): $(SOURCES) Info.plist Entitlements.plist Makefile $(ICON)
	mkdir -p "$(APP)/Contents/MacOS"
	cp Info.plist "$(APP)/Contents/Info.plist"
	xcrun swiftc -swift-version 6 -O -whole-module-optimization \
		-target $(ARCH)-apple-macosx$(MIN_MACOS) -parse-as-library \
		-o "$(APP)/Contents/MacOS/Tunage" $(SOURCES)
	codesign --force --sign - --options runtime --entitlements Entitlements.plist "$(APP)"

$(ICON): assets/tunage-icon.png Makefile
	mkdir -p "$(ICONSET)" "$(dir $(ICON))"
	set -e; for size in 16 32 128 256 512; do \
		for scale in 1 2; do \
			pixels=$$((size * scale)); \
			suffix=; if [ $$scale = 2 ]; then suffix=@2x; fi; \
			sips -s format png -z $$pixels $$pixels "$<" \
				--out "$(ICONSET)/icon_$${size}x$${size}$$suffix.png" >/dev/null; \
		done; \
	done
	iconutil -c icns "$(ICONSET)" -o "$@"

install: all
	mkdir -p "$(INSTALL_DIR)"
	ditto "$(APP)" "$(INSTALLED_APP)"

uninstall:
	@set -eu; app="$(INSTALLED_APP)"; \
	refuse() { printf 'Cannot uninstall %s: %s.\n' "$$app" "$$1" >&2; exit 1; }; \
	if [ ! -e "$$app" ] && [ ! -L "$$app" ]; then \
		printf 'No source install at %s.\n' "$$app"; exit 0; \
	fi; \
	[ ! -L "$$app" ] || refuse 'it is a symbolic link'; \
	[ ! "$$app" -ef /Applications/Tunage.app ] || refuse 'it is the system Applications copy'; \
	[ "$$(plutil -extract CFBundleIdentifier raw "$$app/Contents/Info.plist")" = com.blackmichael.tunage ] \
		|| refuse 'it is not a Tunage bundle'; \
	if command -v brew >/dev/null 2>&1; then \
		caskroom=$$(brew --caskroom); \
		for managed in "$$caskroom"/tunage/*/Tunage.app; do \
			[ ! "$$app" -ef "$$managed" ] || refuse 'Homebrew manages this copy'; \
		done; \
	fi; \
	swift -e 'import Foundation; do { try FileManager.default.trashItem(at: URL(fileURLWithPath: CommandLine.arguments[1]), resultingItemURL: nil) } catch { print(error.localizedDescription); exit(1) }' "$$app"; \
	printf 'Moved to Trash: %s\n' "$$app"

run: install
	open "$(INSTALLED_APP)"
