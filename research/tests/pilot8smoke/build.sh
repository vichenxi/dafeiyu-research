#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
app="$1"
probe="$2"
mkdir -p "$probe/Contents/MacOS"
sources=()
for file in native/macos/Sources/*.swift research/*.swift; do
    case "$file" in */main.swift|*Probe.swift|*Diagnostics.swift) continue ;; esac
    sources+=("$file")
done
swiftc -D PILOT8 -j 2 -module-cache-path "${FISH_MODULE_CACHE:-${TMPDIR:-/tmp}/fish-research-modules}" -whole-module-optimization "${sources[@]}" research/tests/pilot8smoke/main.swift -o "$probe/Contents/MacOS/DafeiyuResearch"
cp "$app/Contents/Info.plist" "$probe/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier org.localresearch.dafeiyu.pilot8.probe" "$probe/Contents/Info.plist"
ditto "$app/Contents/Resources" "$probe/Contents/Resources"
codesign --force --sign - "$probe"
codesign --verify --strict "$probe"
