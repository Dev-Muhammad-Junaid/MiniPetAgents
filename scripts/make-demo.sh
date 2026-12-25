#!/bin/bash
# Makes the demo film from the app itself, with sample data. The app draws its own
# windows off screen, so nothing appears on yours. Takes a minute or two.
#
#     scripts/make-demo.sh "…/Mini Pet Agents.app" demo.mp4
#
# Needs `brew install ffmpeg`.
set -euo pipefail
APP="$(cd "${1:?Give the path of a built Mini Pet Agents.app}" && pwd)"
OUT="$(cd "$(dirname "${2:?Give the film to make, such as demo.mp4}")" && pwd)/$(basename "$2")"
cd "$(dirname "$0")/.."
WORK=$(mktemp -d)
trap 'rm -rf "${WORK:?}"' EXIT

mkdir "$WORK/film"
for part in 1 2 3 4 5; do
    "$APP/Contents/MacOS/Mini Pet Agents" --film-tour "$WORK/film" $part -petsFolder "$PWD/app/MiniPetAgents/StarterPets" \
        -app.notchDemoMode YES -notch.opensForNews YES >/dev/null 2>&1 &
done
cp scripts/make-demo-video.swift "$WORK/main.swift"
swiftc -O "$WORK/main.swift" app/MiniPetAgents/Puppet.swift app/MiniPetAgents/PuppetRenderer.swift -o "$WORK/demo"
wait
"$WORK/demo" "$WORK/film" "$APP" "$OUT"
