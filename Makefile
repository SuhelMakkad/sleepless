# The Command Line Tools ship the Swift Testing macro plugin outside the default search path.
TESTING_PLUGINS := $(abspath $(dir $(shell xcrun --find swift))../lib/swift/host/plugins/testing)
TEST_FLAGS := $(if $(wildcard $(TESTING_PLUGINS)),-Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGINS))

.PHONY: build test run install uninstall icon clean

build:
	./scripts/build-app.sh

test:
	swift test $(TEST_FLAGS)

run: build
	-pkill -x Sleepless
	open build/Sleepless.app

install: build
	-pkill -x Sleepless
	rm -rf /Applications/Sleepless.app
	ditto build/Sleepless.app /Applications/Sleepless.app
	open /Applications/Sleepless.app

# Removes the app and, if present, the password-free sudoers rule. Sleep is left as it is:
# turn "Prevent Sleep" off first if you want normal sleep back.
uninstall:
	-pkill -x Sleepless
	rm -rf /Applications/Sleepless.app
	@if [ -e /private/etc/sudoers.d/sleepless ]; then sudo rm -f /private/etc/sudoers.d/sleepless; fi
	@pmset -g | awk '$$1 == "SleepDisabled" { print "Sleep is " ($$2 == 1 ? "still disabled: run sudo pmset -a disablesleep 0" : "enabled") }'

icon:
	swift scripts/make-icon.swift Resources/AppIcon.icns

clean:
	rm -rf .build build
