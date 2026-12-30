OUT ?= build
APP = $(OUT)/Release/Eric Wi-Fi Display.app
FLAGS = -swift-version 5 -target x86_64-apple-macos14.0
SOURCES = $(wildcard Sources/*.swift)

.PHONY: app test package
app:
	mkdir -p "$(OUT)"
	bash scripts/sparkle.sh "$(OUT)"
	xcodebuild -project EricWiFiDisplay.xcodeproj -target 'Eric Wi-Fi Display' -configuration Release SYMROOT="$$(cd "$(OUT)" && pwd)" OBJROOT="$$(cd "$(OUT)" && pwd)/obj" FRAMEWORK_SEARCH_PATHS='"$$(SYMROOT)/Sparkle"' LD_RUNPATH_SEARCH_PATHS='@executable_path/../Frameworks' build
	mkdir -p "$(APP)/Contents/Frameworks"
	ditto "$(OUT)/Sparkle/Sparkle.framework" "$(APP)/Contents/Frameworks/Sparkle.framework"
	cp "$(OUT)/Sparkle/LICENSE" "$(APP)/Contents/Resources/Sparkle-LICENSE"
	cp Assets/AirportItlwm.png Assets/GitHub.svg Assets/Octicons-LICENSE "$(APP)/Contents/Resources/"
	mkdir -p "$(APP)/Contents/Helpers"
	Radio/build.sh "$$(cd "$(APP)/Contents/Helpers" && pwd)/DisplayRadio" "$$(cd "$(OUT)" && pwd)"
	cp "$(OUT)/wpa-COPYING" "$(APP)/Contents/Resources/"
	codesign --force --sign - "$(APP)/Contents/Helpers/DisplayRadio"
	codesign --force --sign - "$(APP)"
	codesign --verify --deep --strict "$(APP)"

test:
	mkdir -p "$(OUT)"
	xcrun swiftc $(FLAGS) -g $(filter-out Sources/App.swift Sources/Window.swift,$(SOURCES)) Tests/Host.swift -o "$(OUT)/Host"
	"$(OUT)/Host"
	python3 Tests/loopback.py "$(OUT)/Host" --direct
	python3 Tests/loopback.py "$(OUT)/Host"

package:
	bash scripts/package.sh "$(OUT)"
