#!/bin/zsh
set -e
cd "$(dirname "$0")"
APP=build.noindex/Spike.app
rm -rf build; mkdir -p $APP/Contents/MacOS
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 main.swift -o $APP/Contents/MacOS/spike 2>&1 | grep -v warning || true
cp Info.plist $APP/Contents/
IDS="$(security find-identity -p codesigning)"
pick() { print -r -- "$IDS" | grep -E "\"$1\"" | awk '{print $2; exit}'; }
IDENTITY="$(pick "DuoBar Local Signing" || true)"
codesign --force --sign "${IDENTITY:--}" --entitlements /Users/user/Projects/apps/status-ring/DuoBar/DuoBar.entitlements $APP
codesign -dv $APP 2>&1 | grep -E "Identifier|Signature"
