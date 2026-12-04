#!/usr/bin/env bash
# Builds build/Sleepless.app from the SwiftPM executable and signs it ad hoc.
set -euo pipefail

cd "$(dirname "$0")/.."

swift build -c release --product Sleepless
bin_dir=$(swift build -c release --show-bin-path)

rm -rf build/Sleepless.app
mkdir -p build/Sleepless.app/Contents/MacOS build/Sleepless.app/Contents/Resources

cp "$bin_dir/Sleepless" build/Sleepless.app/Contents/MacOS/Sleepless
cp Resources/Info.plist build/Sleepless.app/Contents/Info.plist
cp Resources/AppIcon.icns build/Sleepless.app/Contents/Resources/AppIcon.icns

plutil -lint -s build/Sleepless.app/Contents/Info.plist
codesign --force --sign - --timestamp=none build/Sleepless.app
codesign --verify --strict build/Sleepless.app

echo "Built build/Sleepless.app"
