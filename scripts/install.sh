#!/bin/bash
# Builds Mini Pet Agents and puts it into Applications. To update, run
# `git pull` and then this again. For another folder: scripts/install.sh <folder>
set -euo pipefail
to="${1:-/Applications}"
[[ "$to" = /* ]] || to="$PWD/$to"
cd "$(dirname "$0")/.."
app="Mini Pet Agents.app"

if ! xcodebuild -version > /dev/null 2>&1; then
  echo "This needs Xcode, which is free in the App Store. Open it once after installing it."
  echo "If you have it already: sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi
mkdir -p "$to" 2> /dev/null || true
if [ ! -w "$to" ]; then
  echo "You can't write to $to. Your own folder works too: scripts/install.sh ~/Applications"
  exit 1
fi
to=$(cd "$to" && pwd -P)
if ps -wwaxo comm= | grep -ixF "$to/$app/Contents/MacOS/Mini Pet Agents" > /dev/null; then
  echo "Mini Pet Agents is open. Quit it from the menu bar, then run this again."
  exit 1
fi

echo "Building. This takes a few minutes the first time."
log="$(mktemp -d)/build.log"
if ! xcodebuild -project app/MiniPetAgents.xcodeproj -scheme MiniPetAgents \
     -configuration Release -derivedDataPath build build > "$log" 2>&1; then
  errors=$(grep "error:" "$log" | sort -u || true)
  head -10 <<< "${errors:-$(tail -5 "$log")}"
  echo "It could not be built. The whole log is in $log"
  exit 1
fi

rm -rf "${to:?}/$app"
ditto "build/Build/Products/Release/$app" "$to/$app"
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$to/$app/Contents/Info.plist")
echo "Version $version is in $to. It has no Dock icon: look at your notch and the menu bar."
echo "Open it with:  open \"$to/$app\""
