# Contributing

Thanks for taking a look. This is a small AppKit app — no build system beyond
Xcode. CI builds every pull request and runs the app's headless feature checks.

## Getting set up

```bash
git clone https://github.com/Dev-Muhammad-Junaid/MiniPetAgents.git
cd MiniPetAgents
open app/MiniPetAgents.xcodeproj
```

No development team is committed, so it builds signed-to-run-locally. Don't
commit your team ID back — if Xcode adds `DEVELOPMENT_TEAM` to
`project.pbxproj`, drop that line before pushing.

You'll want at least one pet installed (**Add a Pet…** in the menu bar) and at
least one AI CLI on your `PATH` to exercise anything meaningful.

## Verifying a change

CI does this on a clean Mac for every pull request. To run the same thing
yourself, build and then start the app's own feature checks:

```bash
cd app && xcodebuild -scheme MiniPetAgents -configuration Debug build
"…/Mini Pet Agents.app/Contents/MacOS/Mini Pet Agents" --self-test-features
```

CI tests the pets that come with the app. It has no signed-in CLIs and never
sends a real turn, so the rest of this section is still up to you.

It runs on an Intel Mac with macOS 15 and Xcode 26.3, because GitHub always has
one free. A maintainer can start it on the newest Mac and Xcode under **Actions →
CI → Run workflow**. If that one is cancelled with "The job was not acquired by
Runner", GitHub had none, and it says nothing about the code.

If you touched anything under `*Session.swift`, also run the provider contract
check — it validates the arguments the app passes against each installed CLI's
actual help output:

```bash
./scripts/check-agents.py           # free
./scripts/check-agents.py --live    # one real prompt per provider
```

It reads the flags straight out of the Swift source, so adding a flag without
updating the test's expectations fails the drift guard rather than silently
going uncovered.

That script only proves the CLIs accept our arguments. To prove we still
understand their replies, run the app's own self-test — it drives a real turn
through `ClaudeSession` and friends and exits with a status:

```bash
"…/Mini Pet Agents.app/Contents/MacOS/Mini Pet Agents" --self-test-agents [--only codex]
```

This is the test that caught Codex's "Reading additional input from stdin..."
being treated as a fatal error: every flag was accepted, every argument valid,
and every turn still showed the user a failure.

Then run the app and drive the specific thing you touched. Movement and
animation work is easy to get subtly wrong in ways a build can't catch — a pet that
freezes for a beat between walk legs, or blinks out at the end of an animation
cycle, still compiles perfectly. Watch the actual pet for a minute.

## Things worth knowing

**Our own pets are drawn, not played.** `Pets.msl` says how they look and
`Puppet.swift` how they move. Both list the same settings in the same order, and
`--self-test-features` checks that they agree, that no pet is ever cut off and
that no change of act jumps. Look at a movement with `scripts/make-pets.sh film`.

**For every other pet, sprite frames are authoritative.** The app only plays
frames the pack's artist drew. No synthetic rotation, squash, or vertical bounce — direction of
travel swaps between the `run-right` and `run-left` rows rather than mirroring
a transform. If a behaviour seems to need a new visual, it probably needs a
different existing sprite row instead.

**Frame counts per row are not uniform.** They are 6/8/8/4/5/8/6/6/6, and the
trailing cells of shorter rows are blank. Iterating a full 8 columns makes pets
vanish mid-animation.

**Planner and placement are separate.** `BehaviorPlanner` decides what state a
pet should be in; the `PlacementStrategy` decides where on screen that plays
out. Keep motion decisions out of the strategies and screen geometry out of the
planner.

**Implicit CALayer animation is the enemy.** Sprite layers set
`actions = NSNull()` for animatable keys. Without that, every frame change
cross-fades over 0.25s and the pet looks like it's underwater.

**Tuning values are constants, not magic numbers buried in expressions.** Throw
physics, walk timing, and hold windows all live as named `static let`s near the
top of their type. Put new ones there too.

## Pull requests

- One concern per PR.
- Say what you did and how you checked it — "spawned two pets, threw one at the
  left edge, confirmed it bounced and resumed wandering" is exactly right.
- Match surrounding style. Comments explain constraints, not narration.
- Screen recordings help enormously for anything visual;
  `./scripts/make-demo-gif.sh` turns a `.mov` into an attachable GIF.

## Reporting bugs

Include your macOS version, which CLI provider the pet was set to, and the pet
slug. For visual bugs a short recording is worth more than any description.
