# Releasing

Pushing a `v*` tag runs [`release.yml`](.github/workflows/release.yml). It
builds one app for Apple silicon and Intel, packages a zip and a DMG with
SHA-256 checksums, and leaves a **draft** GitHub release. Nothing is public
until you publish that draft.

This is the checklist around it.

## 0. Check the providers still work

CLI argument surfaces drift between releases, and a break is invisible until a
pet reports an error mid-conversation. Gate on this:

```bash
./scripts/check-agents.py --live
APP="$(ls -dt ~/Library/Developer/Xcode/DerivedData/MiniPetAgents-*/Build/Products/Debug/'Mini Pet Agents.app' | head -1)/Contents/MacOS/Mini Pet Agents"
"$APP" --self-test-features
"$APP" --self-test-edges
"$APP" --self-test-agents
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

CI already runs `--self-test-features` on the pets that come with the app. Here
it also covers the ones you installed.

## 1. Version

Bump `MARKETING_VERSION` in `app/MiniPetAgents.xcodeproj/project.pbxproj`
(currently `0.1`) and commit. The tag has to match it: version `0.2.0` goes out
as `v0.2.0`, and the workflow stops if the two differ.

## 2. Turn on signing (once)

With no secrets set, the workflow ships an ad-hoc signed app. That is fine for
local development, but Gatekeeper blocks it on anyone else's Mac until they
allow it by hand. The draft's notes tell them how.

With an Apple Developer account, add these under **Settings → Secrets and
variables → Actions** and every later release is signed and notarized:

| Secret | What it is |
|---|---|
| `MACOS_CERTIFICATE` | Your *Developer ID Application* certificate with its private key: export both from Keychain Access as a `.p12`, then `base64 -i certificate.p12 \| pbcopy` |
| `MACOS_CERTIFICATE_PASSWORD` | The password you gave that export |
| `APPLE_ID` | The email address of your developer account |
| `APPLE_TEAM_ID` | Your 10-character team ID |
| `APPLE_APP_PASSWORD` | An app-specific password, created at appleid.apple.com |

The first two turn on signing and the last three notarization. If only part of
a set is there, the run stops and names what is missing. After fixing a wrong
secret, use **Re-run failed jobs**; the tag can stay as it is.

Do **not** commit the team ID into the project file — a clone should keep
building under "Sign to Run Locally" for everyone else.

## 3. Tag

```bash
git tag v0.2.0 && git push origin v0.2.0
```

GitHub sometimes has no Mac free. It then cancels the run after 15 minutes with
"The job was not acquired by Runner". Re-run it from the Actions tab; the tag
can stay as it is.

## 4. Check the draft, then publish it

Download the DMG from the draft in a browser, so macOS treats it like any other
download, and install it on a Mac that hasn't run the app before. If the build
was notarized, confirm that Gatekeeper agrees:

```bash
spctl -a -vvv -t install "/Applications/Mini Pet Agents.app"     # expect: accepted, source=Notarized Developer ID
```

Tidy up the generated notes and press **Publish release**.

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

For the pets on the desktop, record the screen (Cmd-Shift-5) and turn it into a
GIF with `./scripts/make-demo-gif.sh recording.mov docs/demo.gif`. Keep it under
about 5MB or GitHub is slow to load it.
