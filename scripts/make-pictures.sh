#!/bin/bash
# Makes the README's pictures of the notch from the app itself, with sample data.
# The app draws its own windows off screen, so nothing appears on yours.
#
#     scripts/make-pictures.sh "…/Mini Pet Agents.app"
#
# Needs `brew install imagemagick gifski`.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:?Give the path of a built Mini Pet Agents.app}/Contents/MacOS/Mini Pet Agents"
WORK=$(mktemp -d)
trap 'rm -rf "${WORK:?}"' EXIT
sample=(-petsFolder "$PWD/app/MiniPetAgents/StarterPets" -app.notchDemoMode YES)

"$APP" --snapshot-notch "$WORK/stills" "${sample[@]}" | tail -1
magick "$WORK/stills/22-elsewhere.png" -resize 1400x docs/notch-session.png
magick "$WORK/stills/25-asking-change.png" -resize 1400x docs/notch-asking.png

"$APP" --film-notch "$WORK/film" "${sample[@]}" | tail -1
python3 -I - "$WORK" <<'PY'
# The acts worth showing, at 25 frames a second, with a pause at the end of each.
import os, re, subprocess, sys
work = sys.argv[1]; film, out = work + "/film", work + "/gif"; os.makedirs(out)
names, n = os.listdir(film), 0
for act in "123457":
    shots = sorted((int(re.search(r"(\d+)ms", x).group(1)), x) for x in names if x.startswith(act + "-"))
    picks = [min(shots, key=lambda s: abs(s[0] - t))[1] for t in range(shots[0][0], shots[-1][0] + 1, 40)]
    for x in picks + [shots[-1][1]] * (9 if act == "1" else 16):
        os.link(f"{film}/{x}", f"{out}/{n:04d}.png"); n += 1
# The window has room for the longest question, which isn't in these.
boxes = subprocess.run(["magick", "identify", "-format", "%@\\n"] + [f"{out}/{i:04d}.png" for i in range(n)], check=True, capture_output=True, text=True).stdout.split()
low = max(int(b.split("x")[1].split("+")[0]) + int(b.split("+")[2]) for b in boxes) + 24
subprocess.run(["magick", "mogrify", "-crop", f"x{low}+0+0", "+repage"] + [f"{out}/{i:04d}.png" for i in range(n)], check=True)
subprocess.run(["gifski", "--fps", "25", "--width", "808", "--quality", "82", "-q", "-o", "docs/notch.gif"]
               + [f"{out}/{i:04d}.png" for i in range(n)], check=True)
PY
ls -la docs/notch.gif docs/notch-session.png docs/notch-asking.png | awk '{print $5, $9}'
