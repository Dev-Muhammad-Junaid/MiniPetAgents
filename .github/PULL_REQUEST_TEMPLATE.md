## What changed

<!-- One concern per pull request. Say why, if it isn't obvious. -->

## How you checked it

<!-- What you ran and what you saw. "Spawned two pets, threw one at the left
edge, confirmed it bounced and resumed wandering" is exactly right.
For anything visual, add a recording: ./scripts/make-demo-gif.sh makes a GIF. -->

<!-- CI builds the app and runs --self-test-features. It has no signed-in CLIs,
so these are on you. Delete the ones that don't apply. -->

- [ ] `*Session.swift`: `./scripts/check-agents.py` passes
- [ ] `project.pbxproj`: no `DEVELOPMENT_TEAM` line
