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

# Revokes the password-free sudoers rule first (only if Sleepless wrote it), then removes
# the app. Stops if the rule can't be removed. Sleep is left as it is: turn "Prevent Sleep"
# off first if you want normal sleep back.
RULE := /private/etc/sudoers.d/sleepless
RULE_MARKER := \# Managed by Sleepless (https://github.com/SuhelMakkad/sleepless).

uninstall:
	@if [ -e $(RULE) ]; then \
		sudo /usr/bin/grep -qxF '$(RULE_MARKER)' $(RULE) && sudo /bin/rm -f $(RULE) || \
			{ echo "Left $(RULE) in place. Remove it yourself, then run make uninstall again."; exit 1; }; \
	fi
	-pkill -x Sleepless
	rm -rf /Applications/Sleepless.app
	@pmset -g | awk '$$1 == "SleepDisabled" { print "Sleep is " ($$2 == 1 ? "still disabled: run sudo pmset -a disablesleep 0" : "enabled") }'

icon:
	swift scripts/make-icon.swift Resources/AppIcon.icns

clean:
	rm -rf .build build
