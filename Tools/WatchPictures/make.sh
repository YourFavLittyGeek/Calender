#!/bin/bash
# Pictures of the watch pages before and after a design change. The design tokens are shared since 30b1a90, for iPhone and Watch.
# Usage: make.sh <commit before> <output folder>   (on a Mac with Xcode)
set -euo pipefail
before=$1; out=$2; work=$(mktemp -d); mkdir -p "$out"
root=$(git rev-parse --show-toplevel); cd "$root"
sdk=$(xcrun --sdk watchsimulator --show-sdk-path)
runtime=$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
found = [r for r in json.load(sys.stdin)["runtimes"] if r["identifier"].split(".")[-1].startswith("watchOS")]
print(max(found, key=lambda r: [int(n) for n in r["version"].split(".")])["identifier"])')
echo "runtime $runtime"
for look in before after; do
  src="$work/$look"; app="$src/Picture.app"; mkdir -p "$app"
  for file in App/CalenderWatch/WatchStore.swift App/CalenderWatch/WatchViews.swift App/Shared/WatchShared.swift App/Shared/DesignTokensShared.swift App/Shared/GlowShared.swift App/CalenderWatch/GlowWatch.swift; do
    if [ $look = before ]; then git cat-file -e "$before:$file" || continue; git show "$before:$file" > "$src/$(basename "$file")"; elif [ -f "$file" ]; then cp "$file" "$src/"; fi
  done
  cp Tools/WatchPictures/PictureApp.swift "$src/"
  xcrun --sdk watchsimulator swiftc -swift-version 6 -parse-as-library -sdk "$sdk" \
    -target "$(uname -m)-apple-watchos11.0-simulator" -o "$app/Picture" "$src"/*.swift
  cat > "$app/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.watch.picture.$look</string>
<key>CFBundleExecutable</key><string>Picture</string>
<key>CFBundleName</key><string>Picture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>11.0</string>
<key>UIDeviceFamily</key><array><integer>4</integer></array>
<key>WKApplication</key><true/>
<key>WKWatchOnly</key><true/>
</dict></plist>
P
  codesign --force --sign - "$app"
done
for device in Apple-Watch-Series-10-46mm Apple-Watch-SE-40mm-2nd-generation; do
  id=$(xcrun simctl create "$device" "com.apple.CoreSimulator.SimDeviceType.$device" "$runtime")
  xcrun simctl bootstatus "$id" -b
  for look in before after; do
    xcrun simctl install "$id" "$work/$look/Picture.app"
    for page in next desk shelf; do for large in 0 1; do
      SIMCTL_CHILD_PAGE=$page SIMCTL_CHILD_LARGE=$large \
        xcrun simctl launch --terminate-running-process "$id" "local.watch.picture.$look"
      sleep 6
      xcrun simctl io "$id" screenshot "$out/$device-$page-$large-$look.png"
    done; done
  done
  xcrun simctl shutdown "$id"
done
