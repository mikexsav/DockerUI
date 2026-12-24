#!/bin/bash
# Usage: package.sh path/to/DockerUI.app output-directory (requires dmgbuild)
set -euo pipefail
project="$(cd "$(dirname "$0")/../.." && pwd)"
app="$(cd "$1" && pwd)"
mkdir -p "$2"
output="$(cd "$2" && pwd)"
assets="$(mktemp -d)"
trap 'rm -rf "$assets"' EXIT
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
image="DockerUI-$version-macOS-arm64.dmg"
codesign --verify --deep --strict "$app"
mkdir "$assets/licenses"
cp "$project/LICENSE" "$project/THIRD_PARTY_NOTICES.txt" "$assets/licenses/"
swift "$project/macOS/Packaging/Background.swift" "$assets/install.tiff"
dmgbuild -s "$project/macOS/Packaging/settings.py" -D app="$app" \
    -D licenses="$assets/licenses" -D background="$assets/install.tiff" \
    "DockerUI $version" "$output/$image"
hdiutil verify -quiet "$output/$image"
cd "$output"
shasum -a 256 "$image" > "$image.sha256"
