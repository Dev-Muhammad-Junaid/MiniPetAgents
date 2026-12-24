#!/usr/bin/env bash
# Send one file to Apple's notary service and wait for the verdict.
#
#   APPLE_ID=… APPLE_TEAM_ID=… APPLE_APP_PASSWORD=… \
#     ./scripts/notarize.sh <file.zip|file.dmg>
#
# The release workflow calls this for the app and again for the DMG. It goes by
# the status Apple reports, not by notarytool's exit code, and prints Apple's
# log for anything other than "Accepted". That log names each offending file.
set -euo pipefail

file="${1:?usage: $0 <file.zip|file.dmg>}"
credentials=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD")

result=$(xcrun notarytool submit "$file" "${credentials[@]}" \
  --wait --timeout 45m --output-format json) || true
id=$(jq -r '.id // empty' <<< "$result")
status=$(jq -r '.status // empty' <<< "$result")
echo "$(basename "$file"): ${status:-no verdict}"

if [ "$status" != Accepted ]; then
  echo "$result"
  [ -z "$id" ] || xcrun notarytool log "$id" "${credentials[@]}" || true
  exit 1
fi
