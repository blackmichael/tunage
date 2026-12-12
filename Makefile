APP := build/staging.noindex/Tunage.app
INSTALL_DIR := $(HOME)/Applications
INSTALLED_APP := $(INSTALL_DIR)/Tunage.app
SOURCES := $(wildcard Sources/*.swift)
ARCH := $(shell uname -m)
MIN_MACOS := 14.0
SIGNATURE := $(APP)/Contents/_CodeSignature/CodeResources
ICON := $(APP)/Contents/Resources/Tunage.icns
ICONSET := $(dir $(APP))Tunage.iconset

.PHONY: all install run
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

run: install
	open "$(INSTALLED_APP)"
