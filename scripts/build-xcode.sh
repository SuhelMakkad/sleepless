#!/usr/bin/env bash
# Builds build/Sleepless.app with the desktop widget and Control Center control embedded.
# Needs full Xcode (license accepted, macOS 27 SDK), XcodeGen, and a development team:
# macOS only runs App Intents for apps signed with a Team ID, so ad hoc signing can't
# toggle anything. A free Personal Team works.
set -euo pipefail

cd "$(dirname "$0")/.."

# Use full Xcode even when xcode-select points at the Command Line Tools.
developer_dir=${DEVELOPER_DIR:-$(xcode-select -p)}

if [[ $developer_dir != *.app/Contents/Developer ]]; then
  developer_dir=/Applications/Xcode.app/Contents/Developer
fi

if [[ ! -d $developer_dir ]]; then
  echo "The widget build needs full Xcode. Install it, or set DEVELOPER_DIR to its Contents/Developer folder." >&2
  exit 1
fi

if ! command -v xcodegen > /dev/null; then
  echo "The widget build needs XcodeGen: brew install xcodegen" >&2
  exit 1
fi

# The team comes from DEVELOPMENT_TEAM, or else from the Apple Development certificate
# that Xcode creates once you pick a team; its organizational unit is the Team ID.
team=${DEVELOPMENT_TEAM:-}

if [[ -z $team ]]; then
  team=$(security find-certificate -c "Apple Development" -p 2> /dev/null \
    | openssl x509 -noout -subject -nameopt multiline 2> /dev/null \
    | awk -F' = ' '/organizationalUnitName/ { print $2; exit }')
fi

if [[ -z $team ]]; then
  echo "The widget build needs a development team. Sign in to Xcode (Settings > Apple Accounts), then build once with DEVELOPMENT_TEAM=<your Team ID>, or pick the team in Sleepless.xcodeproj's Signing & Capabilities." >&2
  exit 1
fi

export DEVELOPER_DIR=$developer_dir
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
products=build/DerivedData/Build/Products/Release

xcodegen generate --quiet
xcodebuild -project Sleepless.xcodeproj -scheme Sleepless -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" -quiet build

rm -rf build/Sleepless.app
ditto "$products/Sleepless.app" build/Sleepless.app
codesign --verify --deep --strict build/Sleepless.app

# xcodebuild registers what it builds with Launch Services. Unregister the build copies
# so the widget gallery and Control Center only offer the installed app's extension.
for copy in "$products/Sleepless.app" build/Sleepless.app; do
  "$lsregister" -u "$copy" 2> /dev/null || true
done

echo "Built build/Sleepless.app with widgets"
