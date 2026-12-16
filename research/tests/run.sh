#!/bin/bash
# No installed database, credentials or live API access.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build
dest="$(mktemp -d "$PWD/build/research-tests.XXXXXX")"
cache="${FISH_MODULE_CACHE:-${TMPDIR:-/tmp}/fish-research-modules}"
core=(research/{Journal,Life,Persona,ChatSettings,LifeDecision,LifeInteractions}.swift)
check(){
    local name="$1"
    shift
    echo "Checking $name"
    swiftc -j 1 -whole-module-optimization -module-cache-path "$cache" "$@" -o "$dest/$name"
    "$dest/$name"
}
check knowledge research/FishKnowledge.swift research/tests/knowledge/main.swift
check pastimes "${core[@]}" research/Pastimes.swift research/tests/hobbies/main.swift
check health research/RuntimeHealth.swift research/tests/health/main.swift
check moments research/Moments.swift research/tests/moments/main.swift
check pilot research/{Journal,Life}.swift research/tests/pilot/main.swift
check pilot8 -D PILOT8 research/{Journal,Life}.swift research/tests/pilot8/main.swift
check journal "${core[@]}" research/tests/main.swift
check lifetick "${core[@]}" research/tests/lifetick/main.swift
check api "${core[@]}" research/{ChatFixture,FishChat}.swift research/tests/api/main.swift
check archive "${core[@]}" research/{Moments,MomentArchive}.swift research/tests/archive/main.swift
check playround "${core[@]}" research/PlayRound.swift research/tests/playround/main.swift
check valence "${core[@]}" research/tests/valence/main.swift
check behavior research/PetBehavior.swift research/tests/behavior/main.swift
check quiet research/{QuietHours,PlayInvitation}.swift research/tests/quiet/main.swift
check invitation research/PlayInvitation.swift research/tests/invitation/main.swift
check routines research/Routines.swift research/tests/routines/main.swift
