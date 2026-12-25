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
ICON=app/MiniPetAgents/AppIcon.icon
WORK=$(mktemp -d)
trap 'rm -rf "${WORK:?}"' EXIT
for tool in studio menubar; do swiftc -O "scripts/pets/$tool.swift" -o "$WORK/$tool"; done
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

# Iris, looking up at the notch. The icon is layered: the notch, the cat and the
# ground are pictures of their own, so macOS can show it by day, at night, tinted
# or clear. AppIcon.icon/icon.json says what goes where, and opens in Icon Composer.
app_icon() {
    look=(scene=2 pet=3 e2=0 e6=-0.25 mouth=1 roll=0.09 gazeX=-0.30 gazeY=0.80 scale=0.98 moveX=0.02 moveY=-0.09 notchW=0.56 camPitch=0 camY=1.1 fov=11.4)
    for part in "notch layer=2 hue=2" "cat layer=1 hue=2" "day layer=3 hue=2" "night layer=3 hue=6"; do
        read -r name settings <<< "$part"
        # shellcheck disable=SC2086 — the settings are separate words
        studio shot "$ICON/Assets/$name.png" 1024 96 "${look[@]}" $settings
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
