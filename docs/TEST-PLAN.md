# Test plan

Everything the app does, and how to prove each part still works.

Cheapest first:

| Level | Command | Covers |
|---|---|---|
| CLI contract | `./scripts/check-agents.py` | the arguments we pass are still accepted |
| Session layer | `"…/Mini Pet Agents" --self-test-agents` | real turns through the app's own session classes: it answers, remembers after a restart, and copes with a chat it has lost |
| Feature logic | `"…/Mini Pet Agents" --self-test-features` | the notch, sessions, what each agent prints, the live pets, walking, sprite packs, pets from petdex, preferences, damaged packs (over 300 checks) |
| Approvals | `"…/Mini Pet Agents" --self-test-approvals` | Claude, Gemini and OpenCode, each asking first, editing freely and with full access, in empty folders of their own |
| Outside sessions | `"…/Mini Pet Agents" --self-test-sessions` | two real Claude sessions with the plugin: one command allowed, one refused |
| petdex | `"…/Mini Pet Agents" --self-test-petdex [word]` | the real list, a search, one real pet, and adding it to an empty folder. `--pictures <folder>` also draws the window |
| Edge cases | `"…/Mini Pet Agents" --self-test-edges` | killed CLI, busy state, stale working dir, cleanup (11 checks), with the first agent that is installed or `--provider <name>` |
| Manual | this document | anything that needs a window, a sprite in motion or a pointer |

All seven are automated and gate a release (`RELEASING.md` step 0).
The manual cases below are the ones no script can reach — if you only have ten
minutes, run the **smoke** set.

Legend: **[A]** automated · **[M]** manual · **[S]** in the smoke set.

---

## 1. Providers and chat

| ID | Case | Expected |
|---|---|---|
| P-01 **[A]** | Each CLI accepts our argv on every invocation path | `check-agents.py` all green |
| P-02 **[A]** | Each agent answers, remembers after a restart, and goes on with a chat it has lost | `--self-test-agents` all green |
| P-03 **[M][S]** | Click a pet, send "hi" | Reply streams into the chat; pet jumps at the end |
| P-04 **[M]** | Switch a pet's provider, send again | New provider answers; prior history still shown |
| P-05 **[M]** | Two pets, two different providers, same prompt | Both answer independently, no cross-talk |
| P-06 **[M]** | Send a follow-up ("what did I just ask?") | Context retained — this is the resume path that the Codex `--sandbox` bug broke |
| P-07 **[M]** | Press Stop mid-reply | Turn ends, pet leaves the thinking pose, chat stays usable |
| P-08 **[M]** | New Chat | History clears; next reply has no memory of the old thread |
| P-09 **[M]** | Restart Agent | Process respawns; pet returns to idle |
| P-10 **[M]** | Pick a model from the picker | Model applies; usage/cost line reflects it |
| P-11 **[M]** | Set a working directory in the middle of a chat, ask "what files are here?" | Answer reflects that directory, not the old one, and the agent still knows what was said |
| P-12 **[M]** | Ask all pets… (broadcast) | Every spawned pet answers its own copy |
| P-13 **[M]** | Attach a file, ask about it | Content reaches the agent |
| P-14 **[M]** | Provider slash commands | Palette lists what the CLI advertised at init |
| P-15 **[A]** | "Ask first", "Edit files" and "Full access" | `--self-test-approvals`: what was allowed is done, what was refused is not |
| P-16 **[A]** | An agent that asks about a file outside the folder, behind a link, or hidden | Always asks, whatever the pet may do with files |
| P-17 **[A]** | "Allow in this chat" | Covers that command, or changes in the folder. Never written to the agent's own settings |
| P-18 **[A]** | An agent reports back and exits | The app rests: no more than 1 % of a core |
| P-19 **[A]** | An agent has nothing to do for ten minutes | It leaves, unless it left something running or was allowed something for the chat. The next message brings it back |
| P-20 **[A]** | Several messages to Claude in one chat | Each is booked with what it added to the cost, not with the running total |
| P-21 **[A]** | An agent asks before it changes or adds a file | The card shows the lines that go and come. Anything that can't be seen, such as an invisible character, is spelled out |
| P-22 **[A]** | An agent asks to use a tool from an MCP server | The card has the tool's own name and every value it is given. It never claims to be a change to a file |
| P-23 **[A]** | The question is long, or the display is small | The text scrolls, and the buttons stay in sight on 1024 × 640 too. A line of a megabyte doesn't hold up the app |
| P-24 **[A]** | Read every state the way VoiceOver does (`--snapshot-notch out/ --spoken`) | Every control has a name, nothing is read twice, decoration is silent, and **Allow once** can be pressed |
| P-25 **[M]** | With VoiceOver on, let a pet finish or ask | Its name and state are spoken, unless news is turned off in Settings |
| P-26 **[A]** | Increase Contrast and Differentiate Without Colour | Pictures 40 to 44: lighter text, outlines around every card and button, and symbols instead of coloured lights |

## 2. Adding and keeping pets

| ID | Case | Expected |
|---|---|---|
| G-01 **[A]** | Search petdex and fetch a pet | `--self-test-petdex` all green |
| G-02 **[M][S]** | **+** in the notch, add an original and a pet from petdex, then **Show** | Both wave on hover and jump when added; **Show** opens the notch with that pet in front, or its chat if it is out on the desktop |
| G-03 **[M]** | Quit and relaunch | Pets on the desktop come back where they were |
| G-04 **[M]** | Delete a pet | Confirmation, then gone from disk and list |
| G-05 **[M]** | Change size (per-pet and app default) | Sprite rescales, stays crisp (nearest-neighbour); prefs round-trip covered by **[A]** |
| G-06 **[A]** | Add a pet whose name is already taken | The one that is there is never replaced |
| G-07 **[A]** | A damaged download, or a list that points elsewhere | Refused, and nothing half done is left behind |
| G-08 **[M]** | Search with the network off | Says so, and **Try again** works once it is back |
| G-09 **[A]** | A pet's folder is gone for a moment, as during an update | Its agent, project folder, place and size are kept. They go only when you delete the pet |
| G-10 **[M]** | First launch, with and without pets from petdex | The notch opens once and says who runs what: your own pets if you have any, else one of ours for each agent |
| G-11 **[M]** | Open the notch with pets of your own, but none of ours | Our five introduce themselves under the row. **Add all five** adds them and moves on to Pip; either answer is final, and the notch never opens for this |

## 3. Placement and movement

| ID | Case | Expected |
|---|---|---|
| M-01 **[M][S]** | Dock placement, watch 60s | Covers ground whenever its legs move, turns at both ends, and never stops where another pet hides it |
| M-02 **[A]** | Every frame of every state is non-blank | `--self-test-features` names the offending frame indices |
| M-03 **[M]** | Free roam | Strolls at a walking pace, stays inside the visible frame |
| M-04 **[M]** | Left / right stack | Sits against that edge, multiple pets stack without overlap |
| M-05 **[M]** | Drag a pet slowly, drop on the dock | Drop-zone overlay highlights; pet re-homes to dock |
| M-06 **[A]** | Walk speed slow / normal / fast | Visibly different traversal time, no velocity jump on change |
| M-07 **[M]** | Stationary mode | Never moves; sprite still animates on agent activity |
| M-08 **[M]** | Two pets meet on the dock | They pass through each other, no bouncing off |
| M-09 **[M]** | Second display / display picker | Pet moves to the chosen screen and stays |
| M-10 **[A]** | A Dock whose size was never changed | Counts as its default size, so pets have room to walk |

### The pets that are drawn live

| ID | Case | Expected |
|---|---|---|
| L-01 **[A]** | Every pet in every act, in the notch and on the desktop | Never cut off, never blinks out |
| L-02 **[A]** | One act after another, at any moment | No setting jumps from one picture to the next |
| L-03 **[A]** | Shader and app | The same settings in the same order |
| L-04 **[A]** | A stranger's pet that happens to be called Pip | Keeps its own pictures |
| L-05 **[M]** | Move the pointer near a pet, swipe along the row, open the notch | It looks, leans, and flies to its place without a cut |
| L-06 **[M]** | Pick one up, shake it, let go, throw it at a wall | Dangles with no shadow under it, swings after your hand, gives way where it hits |

## 4. Throw physics

| ID | Case | Expected |
|---|---|---|
| T-01 **[M][S]** | Fling a pet hard at a side wall | Glides, bounces, loses energy, settles |
| T-02 **[M]** | Fling at the top and bottom edges | Bounces off both — all four walls behave the same |
| T-03 **[M]** | After it settles | Switches to free roam and wanders from where it stopped |
| T-04 **[M]** | Release slowly (under the threshold) | No throw — ordinary drag-to-zone placement |
| T-05 **[M]** | Fling toward the dock | Zone-aware guard: docks rather than going ballistic |

## 5. Pointer and hover

| ID | Case | Expected |
|---|---|---|
| H-01 **[M][S]** | Hover a pet | Waving loop, held while the cursor is over it, no vertical hop |
| H-02 **[M][S]** | Click the sprite body | Chat opens |
| H-03 **[A]** | Letterbox columns reject clicks, sprite body accepts them, no vertical flip | `--self-test-features` hit-geometry section |
| H-04 **[M]** | Hover while chat is open | No waving; chat state wins |
| H-05 **[M]** | Click the completion bubble | Bubble dismisses, pet resumes its mood loop |

## 6. Chat window

| ID | Case | Expected |
|---|---|---|
| W-01 **[M]** | Resize the chat, close, reopen | Size persisted per pet |
| W-02 **[M]** | Minimize chip | Collapses; pet keeps working |
| W-03 **[M]** | Reopen a pet with history | Prior conversation replays |
| W-04 **[M]** | Switch theme | Applies to open and future chat windows |
| W-05 **[M]** | Very long reply | Scrolls, no layout break |

## 7. Edge cases

Most of these are automated now. Five need hardware or network events a script
can't stage: E-04 (network drop), E-07 (pet folder deleted while
running), E-09 (dock auto-hide), E-10 (display unplugged), E-11 (sleep/wake).

| ID | Case | Expected |
|---|---|---|
| E-01 **[A]** | Provider CLI not signed in | Friendly sign-in prompt naming the exact command — not a raw stderr dump. Each provider's own message is asserted against the matcher |
| E-02 **[A]** | Provider CLI not installed | Every provider has instructions naming its binary or a link |
| E-03 **[A]** | Kill the CLI mid-reply | Noticed rather than hanging; busy clears so the pet recovers |
| E-04 **[M]** | Network drop mid-turn | Error surfaces; Restart Agent recovers |
| E-05 **[A]** | Send a second message while one is in flight | Refused with an explanation; first turn unaffected |
| E-06 **[A]** | Damaged pack — bad JSON, no sheet, undecodable sheet, missing dir | Each is skipped, nothing crashes |
| E-07 **[M]** | Delete a spawned pet's folder while running | Despawns cleanly |
| E-08 **[A]** | Working directory that no longer exists | Settles with a reported error instead of hanging |
| E-09 **[M]** | Dock hidden / auto-hide | Pets fall back to the screen bottom |
| E-10 **[M]** | Display unplugged while a pet is on it | Pet relocates to a remaining screen |
| E-11 **[M]** | Laptop sleep / wake | Pets still animate; sessions still usable |
| E-12 **[A]** | Quit with a turn in flight | Session stops, busy clears, terminate is idempotent. *Orphan check itself stays manual:* `pgrep -fl codex` after quitting |
| E-13 **[A]** | **Check for Updates…** in the menu bar, while there is no update feed | Opens the list of releases on GitHub |
| E-14 **[M]** | `./scripts/install.sh` without Xcode, while the app is open, for a folder you can't write to, and with code that doesn't compile | Each time it says what to do, and a copy that was there before is left alone |

## Smoke set

The ten-minute pass before tagging a release. Run both scripts, then:
P-03, G-02, M-01, T-01, H-01, H-02. (M-02 and H-03 are automated now.)

## Not covered

No unit tests and no UI automation. The app is `LSUIElement`, so it is invisible
to macOS UI-automation tooling unless accessibility access is granted, and the
sprite behaviour it would need to assert on is visual. Everything mechanical
that *can* be automated is in the three suites; what remains is motion and
pointer behaviour, which needs eyes.
