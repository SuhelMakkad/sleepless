#!/usr/bin/env bash
# Builds build/Widgets/Sleepless.app with the desktop widget and Control Center control
# embedded. It has its own folder so the Command Line Tools build can't replace it.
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

# The team comes from DEVELOPMENT_TEAM, or else from the valid Apple Development signing
# identities that Xcode creates once you pick a team; a certificate's organizational unit
# is its Team ID. Expired certificates and ones without a private key don't count.
certificate_teams() {
  local identities hash="" pem="" line

  identities=$(security find-identity -v -p codesigning 2> /dev/null \
    | awk '/"Apple Development: / { print $2 }' || true)

  while IFS= read -r line; do
    if [[ $line == "SHA-1 hash: "* ]]; then
      hash=${line#SHA-1 hash: }
      continue
    fi

    pem+="$line"$'\n'

    if [[ $line == "-----END CERTIFICATE-----" ]]; then
      if [[ -n $hash ]] && grep -qxF "$hash" <<< "$identities"; then
        openssl x509 -noout -subject -nameopt multiline <<< "$pem" 2> /dev/null \
          | awk -F' = ' '/organizationalUnitName/ { print $2; exit }' || true
      fi

      hash=""
      pem=""
    fi
  done < <(security find-certificate -a -Z -c "Apple Development" -p 2> /dev/null || true)
}

team=${DEVELOPMENT_TEAM:-}

if [[ -z $team ]]; then
  teams=$(certificate_teams | sort -u)

  if [[ $(grep -c . <<< "$teams") -gt 1 ]]; then
    echo "Found valid Apple Development signing identities for more than one team ($(paste -sd, - <<< "$teams")). Set DEVELOPMENT_TEAM to the one to sign with." >&2
    exit 1
  fi

  team=$teams
fi

if [[ -z $team ]]; then
  echo "The widget build needs a development team. Sign in to Xcode (Settings > Apple Accounts), then run make xcode-project, open Sleepless.xcodeproj and pick your team under the Sleepless target's Signing & Capabilities, or set DEVELOPMENT_TEAM to your Team ID." >&2
  exit 1
fi

export DEVELOPER_DIR=$developer_dir
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
products=build/DerivedData/Build/Products/Release
app=build/Widgets/Sleepless.app

xcodegen generate --quiet
xcodebuild -project Sleepless.xcodeproj -scheme Sleepless -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" -quiet build

rm -rf "$app"
ditto "$products/Sleepless.app" "$app"
codesign --verify --deep --strict "$app"

# xcodebuild registers what it builds with Launch Services. Unregister the build copies
# so the widget gallery and Control Center only offer the installed app's extension.
for copy in "$products/Sleepless.app" "$app"; do
  "$lsregister" -u "$copy" 2> /dev/null || true
done

echo "Built $app with widgets"
