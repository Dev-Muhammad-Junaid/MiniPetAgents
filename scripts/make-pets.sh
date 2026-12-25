#!/bin/bash
# Makes the pets that come with the app, and its icon.
#
#     scripts/make-pets.sh              everything, about four minutes
#     scripts/make-pets.sh iris         one pet
#     scripts/make-pets.sh icon         the icon and the menu bar mark
#     scripts/make-pets.sh family       the group picture in the README
#
# To change how a pet looks, edit scripts/pets/pets.metal. To change how it
# moves, edit scripts/pets/studio.swift. Needs Xcode and `brew install webp`.
set -euo pipefail
cd "$(dirname "$0")/.."
PETS=app/MiniPetAgents/StarterPets
ART=app/MiniPetAgents/Assets.xcassets
WORK=$(mktemp -d)
trap 'rm -rf "${WORK:?}"' EXIT
for tool in studio icon menubar; do swiftc -O "scripts/pets/$tool.swift" -o "$WORK/$tool"; done
studio() { "$WORK/studio" scripts/pets/pets.metal "$@"; }

pet() {
    studio strips "$WORK/pets" 48 "$1"
    studio sheet "$WORK/pets" 48 "$1"
    for strip in "$WORK/pets/$1/smooth"/*.png; do
        cwebp -quiet -q 90 -alpha_q 100 -m 6 "$strip" -o "${strip%.png}.webp" &
    done
    wait
    mkdir -p "$PETS/$1/smooth"
    cp "$WORK/pets/$1/spritesheet.png" "$PETS/$1/"
    cp "$WORK/pets/$1/smooth"/*.webp "$WORK/pets/$1/smooth/pet.json" "$PETS/$1/smooth/"
}

# Iris, looking up at the notch. The smallest sizes come closer, or the face would
# be a handful of pixels.
close_up() { studio shot "$WORK/$1.png" 1024 96 scene=2 pet=3 hue=2 e2=0 e6=-0.25 mouth=1 roll=0.09 gazeX=-0.30 gazeY=0.80 camPitch=0 camY=1.1 fov=11.4 "${@:2}"; }
app_icon() {
    close_up large scale=1.03 moveX=0.02 moveY=-0.11
    close_up small scale=1.26 moveX=0.03 moveY=-0.62
    close_up tiny scale=1.62 moveX=-0.03 moveY=-1.02 roll=0 gazeX=0
    for size in 16 32 128 256 512; do
        for scale in 1 2; do
            pixels=$((size * scale)); suffix=""; from=large
            [ "$scale" = 2 ] && suffix="@2x"
            [ "$pixels" -le 32 ] && from=small
            [ "$pixels" -le 16 ] && from=tiny
            "$WORK/icon" "$WORK/$from.png" "$ART/AppIcon.appiconset/icon_${size}x${size}${suffix}.png" "$pixels"
        done
    done
    "$WORK/menubar" "$ART/MenuBarIcon.imageset"
}

case "${1:-everything}" in
    everything) for name in pip moss ember iris bolt; do pet "$name"; done; app_icon; studio family docs/pets.png ;;
    icon) app_icon ;;
    family) studio family docs/pets.png ;;
    pip|moss|ember|iris|bolt) pet "$1" ;;
    *) echo "There is no pet called $1." >&2; exit 1 ;;
esac
