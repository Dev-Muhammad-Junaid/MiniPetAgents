<div align="center">

# Mini Pet Agents

**A home in the notch for the coding agents on your Mac.**

<img src="docs/notch.gif" width="640" alt="The notch opening to show a pet for each agent, then one pet's work and its chat">

Free, open source, and nothing leaves your Mac except what you ask your agents.

</div>

---

## What it does

Mini Pet Agents gives the coding agents on your Mac a place to live: the notch.
Each agent is a small animated pet. It gets busy while it works, raises a hand
when it needs you, and jumps for joy when it is done.

![A Claude session from Terminal, shown in the notch](docs/notch-session.png)

| | |
|---|---|
| **See every Claude session** | Sessions you start in a terminal, an editor or the Claude app get a pet while they work. Nothing to set up. |
| **Answer from the notch** | Allow or refuse a command, approve a plan or answer a question without finding the right window. Optional, and off until you turn it on. |
| **See what you agree to** | The question shows the change itself, line by line, or the whole command and everything sent along with it. "Allow in this chat" says what it covers. |
| **Chat with any agent** | Claude Code, Codex, Cursor, Gemini, Copilot and OpenCode, each through the command line tool you already have. |
| **Ask first by default** | Each pet can ask before acting, edit files freely, or have full access. You choose per pet. Codex, Cursor and Copilot can't ask from here, so they only look until you allow more. |
| **Chats go on** | Quit the app or restart your Mac, and every chat continues where it was. An agent with nothing to do leaves after ten minutes, which frees hundreds of megabytes. |
| **Activity** | What ran, how long it took and what it cost, across all of them. |
| **For everyone** | VoiceOver reads every state and says when a pet needs you. Increase Contrast, Reduce Motion and Differentiate Without Colour are followed. |
| **Out of the way** | Closed, it is just your notch, and clicks go straight through. |

![A pet asking before it changes a file, with the change itself](docs/notch-asking.png)

## Using it

- **Rest the pointer on the notch** for a second to see how everyone is doing.
- **Click** to open it, or press **⌃⌥P** from anywhere.
- **Swipe** with two fingers to change pets, and click the one in front to see
  what it is doing.
- **⌘1, ⌘2, ⌘3** switch between Pets, Chat and Activity. **Escape** goes back.

On a Mac without a notch, use the shortcut or the menu bar icon. Pets can also
leave the notch: in Settings, let one walk along the Dock or roam your desktop,
where you can pick it up and throw it.

## Sessions you started somewhere else

The app asks Claude Code what is running (`claude agents --json`) when it
starts, when you open the notch, and when one of its sessions has changed.

To answer questions from the notch, turn on **Settings › Agents › Answer them
from the notch**. That adds a small [plugin](app/MiniPetAgents/ClaudePlugin/plugin)
to Claude Code, and turning it off removes it again.

- Nothing is ever allowed by itself.
- The question still appears where you started the session. The first answer counts.
- If the app is closed, Claude Code behaves as if the plugin were not there.
- It all goes through a file on your Mac that only you can open.

## Install

There is no download yet, so build it yourself. You need macOS 14 or later and
Xcode. Versions 26.3 and 27.3 are tested; older ones are not.

```bash
git clone https://github.com/Dev-Muhammad-Junaid/MiniPetAgents.git
cd MiniPetAgents
./scripts/install.sh
```

This builds the app and puts it into Applications. To update, run `git pull` and
the script again. To work on the app instead, open `app/MiniPetAgents.xcodeproj`
and press Run. Neither needs a signing team.

The first time it opens, the app looks for the agents on your Mac and gives each
one a pet. If you have pets from petdex already, they get the job.

| Agent | Command | Get it |
|---|---|---|
| Claude Code | `claude` | [claude.com/claude-code](https://claude.com/claude-code) |
| Codex | `codex` | `npm i -g @openai/codex` |
| Cursor | `cursor-agent` | [cursor.com/cli](https://cursor.com/cli) |
| Gemini | `agy` | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` |
| Copilot | `copilot` | `npm i -g @github/copilot` |
| OpenCode | `opencode` | [opencode.ai](https://opencode.ai) |

Gemini and OpenCode are spoken to in the
[Agent Client Protocol](https://agentclientprotocol.com). Another agent that
knows it needs little more than a name and a colour in
[AgentSession.swift](app/MiniPetAgents/AgentSession.swift).

Gemini writes to your Mac's own temporary folder without asking, whatever the
pet may do. That is its own rule. Everywhere else it asks.

## The pets

![Pip, Moss, Ember, Iris and Bolt](docs/pets.webp)

Pip, Moss, Ember, Iris and Bolt were made for this app. Each is one shape, one
material and two eyes, and the app draws them live instead of playing pictures.
So they are sharp at any size, follow your pointer, lean into a swipe, dangle
when you pick them up, and go from one mood to the next without a cut.

How they look is in [Pets.msl](app/MiniPetAgents/Pets.msl), and how they move is
in [Puppet.swift](app/MiniPetAgents/Puppet.swift). To see a change without
starting the app, film it:

```bash
scripts/make-pets.sh film moss.png moss "rest>work@0.4>done@1.5"
```

`scripts/make-pets.sh` on its own makes their sprite sheets, for Codex and other
apps that show petdex pets, the app's icon and the picture above. All of it
needs only Xcode, and `ffmpeg` for whatever moves.

Press **+** in the notch to add them, or to search the thousands of pets on
[petdex](https://petdex.dev). Those belong to the people who made them and are
not part of this repository. The app fetches a pet's pictures and description,
checks them, and never runs anything. Packs that are already in
`~/.codex/pets/` show up by themselves.

## Privacy

There is no account and no tracking. Your chats and activity are kept on your
Mac, in `~/Library/Application Support/MiniPetAgents`. What you ask an agent goes
to that agent's own service, through its own tool, as it would in a terminal.
The app never reads your passwords or keys.

## Checking that it works

```bash
APP="path/to/Mini Pet Agents.app/Contents/MacOS/Mini Pet Agents"
"$APP" --self-test-features    # everything that needs no account
"$APP" --self-test-agents      # does each agent you have answer, and remember?
"$APP" --self-test-approvals   # do they ask, and is the answer followed?
"$APP" --self-test-sessions    # two real Claude sessions, answered by the app
"$APP" --self-test-petdex      # finds, fetches and adds one real pet
"$APP" --snapshot-notch out/   # a picture of every state; add --spoken for what VoiceOver reads
./scripts/check-agents.py      # are the options we pass still accepted?
```

Run these after updating an agent: their options change often. The full list is
in [the test plan](docs/TEST-PLAN.md).

## Where things live

| Area | Files in `app/MiniPetAgents` |
|---|---|
| The notch | `NotchCommandCentre`, `NotchModel`, `NotchViews`, `NotchChat`, `NotchGeometry` |
| Sessions from elsewhere | `SessionWatcher`, `HookServer`, `ClaudePlugin/` |
| Talking to each agent | `AgentSession`, `AgentProcess`, `ClaudeSession`, `ACPSession`, `CodexSession`, `CopilotSession`, `CursorSession`, `PetConversation` |
| Pets on the desktop | `WalkerCharacter`, `PlacementMode`, `BehaviorPlanner` |
| Pets that are drawn live | `Pets.msl`, `Puppet`, `PuppetRenderer`, `PuppetStage` |
| Pets from petdex | `PetLibrary`, `PetPack`, `SpriteView`, `AddPetWindow`, `Petdex` |
| Settings, menu, first launch | `SettingsWindow`, `MenuBar`, `Welcome` |

## Known gaps

- No signed download, and no automatic updates. See [RELEASING.md](RELEASING.md).
- Not tried on a MacBook with a Dynamic Island. The layout for one is there and
  tested, but only in pictures.
- Only Claude Code sessions are seen from outside. Codex and others are next.
- Questions from Claude's own helpers (subagents) can be answered only where the
  session runs.
- OpenCode works without helpers unless it has full access. They have no way to
  ask, and would wait for good.

## License

MIT — see [LICENSE](LICENSE).

This project's architecture and its AI CLI session layer derive from
**LilAgents** by Ryan Stephen (MIT). The five bundled pets were drawn for this
app, with [Bloub](https://github.com/meowsora/bloub) as the example of how alive
one shape with two eyes can be. Other pets belong to their petdex authors and are
fetched at runtime, never bundled. Full attributions are in [NOTICE.md](NOTICE.md).
