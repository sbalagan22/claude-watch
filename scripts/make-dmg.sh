#!/bin/bash
# Builds the Mac app and packs it as dist/ClaudeWatch-<version>.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."
make build
app=build/Build/Products/Release/ClaudeWatch.app
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
ditto "$app" "$work/Claude Watch.app"
ln -s /Applications "$work/Applications"
codesign --verify --deep --strict "$work/Claude Watch.app"
mkdir -p dist
hdiutil create -quiet -ov -volname "Claude Watch" -srcfolder "$work" -fs HFS+ -format UDZO "dist/ClaudeWatch-$version.dmg"
shasum -a 256 "dist/ClaudeWatch-$version.dmg"
