#!/usr/bin/env bash
# Build the local app, or package a universal copy for the website with --dmg.
set -euo pipefail

cd "$(dirname "$0")/.."

app=build/Sleepless.app
flags=(-c release)

if [[ ${1:-} == --dmg ]]; then
  mkdir -p build
  staging=$(mktemp -d build/download.XXXXXX)
  trap 'rm -rf "$staging"' EXIT

  app="$staging/volume/Sleepless.app"
  flags+=(--arch arm64 --arch x86_64 --scratch-path .build/universal --disable-local-rpath)
fi

swift build "${flags[@]}" --product Sleepless
bin_dir=$(swift build "${flags[@]}" --show-bin-path)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

cp "$bin_dir/Sleepless" "$app/Contents/MacOS/Sleepless"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

plutil -lint -s "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"

if [[ ${1:-} == --dmg ]]; then
  for arch in arm64 x86_64; do
    lipo -verify_arch "$arch" "$app/Contents/MacOS/Sleepless"
  done

  ln -s /Applications "$staging/volume/Applications"

  hdiutil create -volname Sleepless -fs HFS+ -format UDZO -srcfolder "$staging/volume" "$staging/sleepless.dmg"
  hdiutil verify "$staging/sleepless.dmg"

  mkdir -p website/public/downloads
  mv "$staging/sleepless.dmg" website/public/downloads/sleepless.dmg
else
  echo "Built $app"
fi
