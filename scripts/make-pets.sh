#!/bin/bash
# Makes every picture of the pets that comes with the app, and its icon. The app
# itself draws them live; the pictures are for other apps, the Dock and the README.
#
#     scripts/make-pets.sh              everything, a few seconds
#     scripts/make-pets.sh iris         one pet's sprite sheet
#     scripts/make-pets.sh icon         the app icon
#     scripts/make-pets.sh family       the group picture in the README
#     scripts/make-pets.sh film out.png moss "rest>work@0.4>done@1.5"     look at a movement
#     scripts/make-pets.sh movie pets.mp4     a film of all of them, close up
#
# To change how a pet looks, edit app/MiniPetAgents/Pets.msl. To change how it
# moves, edit app/MiniPetAgents/Puppet.swift. Needs only Xcode, and `brew install
# ffmpeg` for the group picture and the film.
set -euo pipefail
cd "$(dirname "$0")/.."
PETS=app/MiniPetAgents/StarterPets
ICON=app/MiniPetAgents/AppIcon.icon/Assets
WORK=$(mktemp -d)
trap 'rm -rf "${WORK:?}"' EXIT
swiftc -O -parse-as-library scripts/pets/studio.swift scripts/pets/movie.swift app/MiniPetAgents/Puppet.swift app/MiniPetAgents/PuppetRenderer.swift -o "$WORK/studio"
studio() { "$WORK/studio" "$@"; }

case "${1:-everything}" in
    everything) studio sheet "$PETS"; studio icon "$ICON"; studio family docs/pets.webp ;;
    icon) studio icon "$ICON" ;;
    family) studio family docs/pets.webp ;;
    film|pose|movie) studio "$@" ;;
    pip|moss|ember|iris|bolt) studio sheet "$PETS" "$1" ;;
    *) echo "There is no pet called $1." >&2; exit 1 ;;
esac
