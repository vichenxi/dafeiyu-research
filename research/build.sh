#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-$PWD/../大肥鱼.app}"
contents="$app/Contents"
variant="${2:-standard}"
case "$variant" in
    standard) flags=(-D STANDARD) ;;
    pilot7) flags=(-D PILOT7) ;;
    pilot8) flags=(-D PILOT8) ;;
    *) echo "Usage: bash research/build.sh [path.app] [standard|pilot7|pilot8]" >&2; exit 2 ;;
esac
mkdir -p "$contents/MacOS" "$contents/Resources"
sources=()
for path in native/macos/Sources/*.swift; do
    [[ "$path" == */main.swift ]] || sources+=("$path")
done
for path in research/*.swift; do
    if [[ "$variant" == pilot8 ]]; then
        case "$path" in *Probe.swift|*Diagnostics.swift|*Fixture.swift) continue ;; esac
    fi
    sources+=("$path")
done
compile() {
    local output="$1"; shift
    swiftc "${flags[@]}" -j 1 -whole-module-optimization -module-cache-path "${FISH_MODULE_CACHE:-${TMPDIR:-/tmp}/fish-research-modules}" -O "${sources[@]}" "$@" -o "$output"
}
if [[ "$variant" == pilot8 ]]; then
    # Never mix resources with a previously packaged study variant.
    if [[ -e "$contents/Info.plist" ]]; then
        echo 'Use a fresh output path for pilot8' >&2; exit 1
    fi
    temporary="$(mktemp -d)"
    trap 'rm -f "$temporary/arm64" "$temporary/x86_64"; rmdir "$temporary"' EXIT
    for cpu in arm64 x86_64; do
        compile "$temporary/$cpu" -target "$cpu-apple-macosx15.0"
    done
    lipo -create "$temporary/arm64" "$temporary/x86_64" -output "$contents/MacOS/DafeiyuResearch"
else
    compile "$contents/MacOS/DafeiyuResearch"
fi
python3 - "$contents" "$variant" <<'PY'
import json, plistlib, shutil, sys
from pathlib import Path
bundle = Path(sys.argv[1])
info = plistlib.loads(Path('native/macos/Info.plist').read_bytes())
info.update(CFBundleIdentifier='org.localresearch.dafeiyu', CFBundleName='大肥鱼',
            CFBundleDisplayName='大肥鱼', CFBundleExecutable='DafeiyuResearch',
            CFBundleVersion='17', CFBundleShortVersionString='0.14', LSMinimumSystemVersion='15.0')
if sys.argv[2] == 'pilot7':
    info.update(CFBundleIdentifier='org.localresearch.dafeiyu.pilot7', CFBundleName='大肥鱼七天预试',
                CFBundleDisplayName='大肥鱼七天预试')
pilot8 = sys.argv[2] == 'pilot8'
if pilot8:
    info.update(CFBundleIdentifier='org.localresearch.dafeiyu.pilot8', CFBundleName='大肥鱼八天预试',
                CFBundleDisplayName='大肥鱼八天预试', CFBundleShortVersionString='0.15', CFBundleVersion='18',
                LSMultipleInstancesProhibited=True)
(bundle/'Info.plist').write_bytes(plistlib.dumps(info))
shutil.copy('research/character.txt', bundle/'Resources')
shutil.copy('research/persona.json', bundle/'Resources')
for card in Path('research/legacy').glob('persona-*.json'):
    shutil.copy(card, bundle/'Resources')
if pilot8:
    persona = bundle/'Resources/persona.json'
    card = json.loads(persona.read_bytes())
    card['version'] += '-pilot8'
    for key, line in {'anger':'哼，我先歇一会儿。', 'ignoredPlay':'好，我自己逛一逛。', 'unansweredPlay':'我去旁边待一会儿。'}.items():
        card['responses'][key]['line'] = line
    persona.write_text(json.dumps(card,ensure_ascii=False,indent=2))
shutil.copytree('research/web', bundle/'Resources/web', dirs_exist_ok=True)
dest = bundle/'Resources/assets'
dest.mkdir(exist_ok=True)
manifest = json.loads(Path('assets/pet-manifest.json').read_bytes())
original = manifest['clips']
used = 'idle head_pat tail poke dragging dragging_release nap eat_token click_happy look_around startled idle_stretch hum dependency angry sleepy yawn welcome blanket_sleep meal_rice'.split()
clips = {name: original[name] for name in used}
# Zero-based source frame indices. Turn once, repeat only a matched side-on
# gait, then turn back at the destination. Both gaits use the same gentle turn.
turn = [original['crab_walk']['frames'][i] for i in (13, 17, 21, 25, 29, 33, 37)]
gaits = {}
for name, source, start, count, frame_ms, stride in [
    ('stroll_walk', 'crab_walk', 149, 15, 50, 88),
    ('stroll_run', 'run_in_place', 53, 13, 42, 124),
]:
    cycle = original[source]['frames'][start:start + count]
    assert len(cycle) == count
    clips[name] = {'frames': turn + cycle + turn[::-1], 'frameMs': frame_ms, 'loop': True}
    gaits[name] = {'leadFrames': len(turn), 'cycleFrames': count, 'stride': stride}
# Enrich the original articulated cycles without changing the logical state.
# Every side-view variant uses the native turn, the same 15 footfall samples,
# and an individual cadence. Variants are never sent to the model as actions.
supplement = json.loads(Path('assets/flight.json').read_bytes())
for name in ['circle_flight', 'dizzy']:
    clips[name] = supplement[name]
# A short pose alternates with the existing breathing, blink and head-turn loop.
poses = {
    'exuberant': ('click_happy',44), 'dependent': ('dependency',50),
    'relaxed': ('hum',52), 'docile': ('head_pat',56),
    'hostile': ('angry',48), 'anxious': ('look_around',43),
    'disdainful': ('angry',64), 'bored': ('idle_stretch',62),
    'sleepy': ('sleepy',65)
}
for style,(gesture,ms) in poses.items():
    rest = original[gesture]['frames']
    if style == 'disdainful':
        # Fold arms, glance to the side, then turn back without a steam burst.
        rest = rest[:5] + rest[:5][::-1] + original['idle']['frames'][82:151]
    if style == 'docile':
        rest = rest[:112] + rest[110::-1]
    if style == 'sleepy':
        rest = rest + rest[::-1]
    clips['idle_' + style] = dict(frames=rest + original['idle']['frames'], frameMs=ms, loop=True)
    variant = supplement['walk_' + style]
    assert len(variant['frames']) == gaits['stroll_walk']['cycleFrames']
    clips['stroll_walk_' + style] = dict(variant, frames=turn + variant['frames'] + turn[::-1])
pastimes = json.loads(Path('assets/hobbies.json').read_bytes())
for name in ('reading', 'gaming', 'journaling'):
    assert len(pastimes[name]['frames']) >= 20
    clips[name] = dict(pastimes[name], loop=False)
manifest['clips'] = clips
manifest['moveClips'] = gaits
for frame in {frame for clip in clips.values() for frame in clip['frames']}:
    target = dest/'pet'/frame
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(Path('assets/pet')/frame, target)
(dest/'pet-manifest.json').write_text(json.dumps(manifest))
for license in ['LICENSE','ASSET_LICENSE.md','assets/dsh-pet-LICENSE.txt']:
    shutil.copy(license, bundle/'Resources')
PY
codesign --force --sign - "$app"
codesign --verify --strict "$app"
