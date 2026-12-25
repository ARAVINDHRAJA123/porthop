#!/bin/bash
# Builds "PortHop.app" next to this script. Does not touch any other app.
set -euo pipefail
cd "$(dirname "$0")"
APP="PortHop.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers" build/swift
# The app, and the porthop command line (the same engine, in Helpers next to the tools it drives). Each is compiled for
# Apple Silicon and for Intel at the same time, then the two halves are joined into one program that runs on both.
# (The halves are named app-* and cli-*: "PortHop" and "porthop" are the same name on a case-insensitive disk.)
CLI_SOURCES=(Sources/Models.swift Sources/Device.swift Sources/Catalog.swift Sources/Exporter.swift Sources/Already.swift Sources/Backup.swift Sources/BackupHealth.swift Sources/Android.swift
  Sources/LocationScrubber.swift Sources/Spyware.swift Sources/BackupReader.swift Sources/BackupCrypto.swift Sources/Apps.swift Sources/Music.swift
  Sources/Vault.swift Sources/TuneUp.swift Sources/Licence.swift CLI/main.swift)
compile() {
  swiftc -swift-version 5 -O -target "$1-apple-macos13.0" -parse-as-library Sources/*.swift -lsqlite3 -o "build/swift/app-$1"
  swiftc -swift-version 5 -O -target "$1-apple-macos13.0" "${CLI_SOURCES[@]}" -lsqlite3 -o "build/swift/cli-$1"
}
compile arm64 & arm=$!
compile x86_64 & intel=$!
wait $arm; wait $intel
lipo -create build/swift/app-arm64 build/swift/app-x86_64 -output "$APP/Contents/MacOS/PortHop"
lipo -create build/swift/cli-arm64 build/swift/cli-x86_64 -output "$APP/Contents/Helpers/porthop"
if cmp -s "$APP/Contents/MacOS/PortHop" "$APP/Contents/Helpers/porthop"; then echo "build.sh: the app and porthop came out as the same program"; exit 1; fi
cp Info.plist "$APP/Contents/Info.plist"
# The public half of the update-signing key (made by make_release.py): installs check every download against it.
if [ -f update-key.pub ]; then plutil -replace PortHopUpdateKey -string "$(tr -d '[:space:]' < update-key.pub)" "$APP/Contents/Info.plist"; fi
# PortHop Pro: the licence key's public half (made by make_licence.py), and the build date its year of updates is checked against.
if [ -f licence-key.pub ]; then plutil -replace PortHopLicenceKey -string "$(tr -d '[:space:]' < licence-key.pub)" "$APP/Contents/Info.plist"; fi
plutil -replace PortHopBuildDate -string "$(date -u +%Y-%m-%d)" "$APP/Contents/Info.plist"
# What Safe to Wipe knows about each app.
mkdir -p "$APP/Contents/Resources/wipecheck" && cp wipecheck/apps.json "$APP/Contents/Resources/wipecheck/"
# The tune-up's brand profiles.
mkdir -p "$APP/Contents/Resources/profiles" && cp profiles/*.json "$APP/Contents/Resources/profiles/"
if [ ! -f AppIcon.icns ]; then Icon/make_icons.sh; fi
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The iPhone tools are built from the official source for macOS 13 and later (cached after the first run).
python3 build_tools.py
mkdir -p "$APP/Contents/Helpers" && cp build/tools-mac/bin/* "$APP/Contents/Helpers/"
L="$APP/Contents/Resources/Licenses"
mkdir -p "$L" && cp -R build/tools-mac/licenses/* "$L/" && cp build/tools-mac/SOURCES.txt "$L/" && cp LICENSE "$L/PortHop-LICENSE.txt"
codesign --force --deep --sign - "$APP"
# With --install, also copy it into Applications (skipped while that copy is open).
if [ "${1:-}" = "--install" ]; then
  if pgrep -f "/Applications/$APP/Contents/MacOS" >/dev/null; then echo "PortHop is open: quit it, then run ./build.sh --install again."
  else rm -rf "/Applications/$APP" && ditto "$APP" "/Applications/$APP" && rm -rf "$APP" && echo "Installed to /Applications (build copy removed, so only one PortHop exists)"; fi
fi
echo "Built $APP"
