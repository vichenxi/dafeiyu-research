#!/bin/bash
# Standalone, no AppKit, user data, provider requests or actual credentials.
set -euo pipefail
cd "$(dirname "$0")/../../.."
mkdir -p build
fixture="$(mktemp -d "$PWD/build/pilotweb.XXXXXX")"
mkdir -p "$fixture/web" "$fixture/assets/pet/idle"
cp research/web/{index.html,app.js,style.css} "$fixture/web"
cp assets/pet/idle/idle_001.webp "$fixture/assets/pet/idle"
for hobby in reading gaming journaling; do
    mkdir -p "$fixture/assets/pet/$hobby"
    cp "assets/pet/$hobby/068.webp" "$fixture/assets/pet/$hobby"
done
swiftc -D PILOT8 -j 1 -whole-module-optimization \
    -module-cache-path "${FISH_MODULE_CACHE:-${TMPDIR:-/tmp}/fish-research-modules}" \
    research/{Journal,Life,Persona,ChatSettings,LifeDecision,LifeInteractions,ChatFixture,FishChat,Moments,MomentArchive,Timeline,ResearchWeb}.swift \
    research/tests/pilotweb/main.swift -o "$fixture/check"
"$fixture/check"
