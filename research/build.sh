#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-$PWD/../大肥鱼.app}"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
sources=()
for path in native/macos/Sources/*.swift; do
    [[ "$path" == */main.swift ]] || sources+=("$path")
done
swiftc -j 1 -whole-module-optimization -module-cache-path "${TMPDIR:-/tmp}/fish-research-modules" -O "${sources[@]}" research/*.swift -o "$contents/MacOS/DafeiyuResearch"
python3 - "$contents" <<'PY'
import json, plistlib, shutil, sys
from pathlib import Path
bundle = Path(sys.argv[1])
info = plistlib.loads(Path('native/macos/Info.plist').read_bytes())
info.update(CFBundleIdentifier='org.localresearch.dafeiyu', CFBundleName='大肥鱼',
            CFBundleDisplayName='大肥鱼', CFBundleExecutable='DafeiyuResearch',
            CFBundleVersion='12', CFBundleShortVersionString='0.9', LSMinimumSystemVersion='15.0')
(bundle/'Info.plist').write_bytes(plistlib.dumps(info))
shutil.copy('research/character.txt', bundle/'Resources')
shutil.copy('research/persona.json', bundle/'Resources')
shutil.copy('research/legacy/persona-2.6.json', bundle/'Resources')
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
