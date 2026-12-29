#!/bin/zsh
set -e
cd "$(dirname "$0")"
APP=build.noindex/HotspotSpike.app
rm -rf build; mkdir -p $APP/Contents/MacOS
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 connect.swift -o $APP/Contents/MacOS/spike
cp Info.plist $APP/Contents/
IDENTITY="$(security find-identity -p codesigning | grep '"DuoBar Local Signing"' | awk '{print $2; exit}')"
codesign --force --sign "${IDENTITY:--}" --entitlements ../../../DuoBar/DuoBar.entitlements $APP
codesign -dv $APP 2>&1 | grep -E "Identifier|Signature"
