# Releasing

The repo currently ships source only — people clone and build in Xcode. This
is the checklist for putting out a downloadable build when you want one.

Steps 2 and 3 need your Apple Developer credentials, so they can only be run by
you.

## 0. Check the providers still work

CLI argument surfaces drift between releases, and a break is invisible until a
pet reports an error mid-conversation. Gate on this:

```bash
./scripts/check-agents.py --live
APP="$(ls -dt ~/Library/Developer/Xcode/DerivedData/MiniPetAgents-*/Build/Products/Debug/'Mini Pet Agents.app' | head -1)/Contents/MacOS/Mini Pet Agents"
"$APP" --self-test-features
"$APP" --self-test-edges
"$APP" --self-test-agents
"$APP" --self-test-sessions
"$APP" --self-test-petdex
```

`ls -dt` matters: several DerivedData folders can exist and only the newest is
the build you just made.

The first checks the CLIs accept our arguments. `--self-test-features` checks
the logic that has no window — sprite packs, hit geometry, preference
round-trips, error matchers. `--self-test-agents` drives a real turn
through the app's own session classes — argv, streaming, output parsing, turn
completion — which is the only way to catch a provider that accepts every flag
and then sends back something we no longer understand.

Non-zero exit from either means a provider would fail inside the app. Fix before
tagging. A provider you are merely signed out of reports `auth` and does not
fail the run.

## 1. Version

Bump `MARKETING_VERSION` in `app/MiniPetAgents.xcodeproj/project.pbxproj`
(currently `0.1`) and commit.

## 2. Build and sign

An ad-hoc signature is fine for local development but Gatekeeper will block it
on anyone else's Mac. A distributable build needs a Developer ID:

```bash
cd app
xcodebuild -scheme MiniPetAgents -configuration Release \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY="Developer ID Application: YOUR NAME (TEAMID)" \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM=YOURTEAMID
```

Do **not** commit the team ID back into the project file — a clone should keep
building under "Sign to Run Locally" for everyone else.

## 3. Notarize

Requires an app-specific password stored in your keychain (create one at
appleid.apple.com, then `xcrun notarytool store-credentials`):

```bash
APP="build/Build/Products/Release/Mini Pet Agents.app"
ditto -c -k --keepParent "$APP" MiniPetAgents.zip
xcrun notarytool submit MiniPetAgents.zip --keychain-profile "AC_PASSWORD" --wait
xcrun stapler staple "$APP"
```

Then package it. A plain zip is fine; a DMG is nicer:

```bash
hdiutil create -volname "Mini Pet Agents" -srcfolder "$APP" \
  -ov -format UDZO MiniPetAgents-0.1.dmg
```

Verify the result behaves like a download would:

```bash
spctl -a -vvv -t install "$APP"     # expect: accepted, source=Notarized Developer ID
```

## 4. Publish

```bash
git tag v0.1.0 && git push origin v0.1.0
gh release create v0.1.0 MiniPetAgents-0.1.dmg \
  --title "v0.1.0" --notes-file RELEASE_NOTES.md
```

## 5. Sparkle appcast

Auto-update is wired up but switched off, because `SUEnableAutomaticChecks` is
`false` and no feed exists yet. To turn it on:

1. Generate a signing key once: `./bin/generate_keys` from the Sparkle release
   tools. Put the **public** key in `Info.plist` as `SUPublicEDKey`; keep the
   private key in your keychain.
2. Run `./bin/generate_appcast` against a directory of released archives.
3. Commit the resulting `appcast.xml` to the repo root — `SUFeedURL` already
   points at `raw.githubusercontent.com/.../main/appcast.xml`.
4. Flip `SUEnableAutomaticChecks` to `true` in the same commit.

Until all four are done, leave it off: a feed URL that 404s makes "Check for
Updates…" fail with an error rather than a clean "you're up to date".

## 6. Demo video

The app films its own notch, off screen and with sample data, so nothing has to
be recorded by hand. Needs `ffmpeg`. Five parts, which can run side by side:

```bash
for part in 1 2 3 4 5; do
  "…/Mini Pet Agents" --film-tour /tmp/tour $part -app.notchDemoMode YES -notch.opensForNews YES &
done; wait
swiftc -O scripts/make-demo-video.swift -o /tmp/demo
/tmp/demo /tmp/tour "…/Mini Pet Agents.app" demo.mp4
```

The desktop, pointer, captions and terminal window around the notch are drawn
by the script. Say so wherever the video is shown.

The README's pictures come from the app as well:
`scripts/make-pictures.sh "…/Mini Pet Agents.app"`.

For the pets on the desktop, record the screen (Cmd-Shift-5) and turn it into a
GIF with `./scripts/make-demo-gif.sh recording.mov docs/demo.gif`. Keep it under
about 5MB or GitHub is slow to load it.
