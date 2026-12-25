# Security

## Report a problem privately

Use [Report a vulnerability](https://github.com/Dev-Muhammad-Junaid/MiniPetAgents/security/advisories/new).
Only you and the maintainer can see it. Please don't put the details in a public
issue.

If that page isn't available, open a normal issue that says only that you have
a security report, and leave the details out until there is a private place for
them.

Include the app version or commit, your macOS version, and how to reproduce it.
Fixes go into `main` and the next release. Older releases don't get patches.

## Know this before you run it

The app hands your prompts to AI agents that can act on your Mac. You choose how
far each pet's agent may go, under **Settings → Pets**:

| | Claude | Codex, Copilot, Cursor |
|---|---|---|
| **Ask first** (default) | Asks you before it changes or runs anything | Can read and answer, but not change files |
| **Edit files** | Edits files freely, asks before running commands | Can edit files in its folder |
| **Full access** | Runs anything without asking | Runs anything without asking |

- **The CLI enforces this, not the app.** The app starts it with matching
  options. Claude also follows its own settings, so anything you already allowed
  in Claude Code won't be asked about here.
- **Text can steer an agent.** A file or web page it reads can hide
  instructions. On Full access, nothing stands in their way.
- **A pet works in your home folder** until you choose one for it. Choose one,
  and make it no wider than the job needs.
- **The app isn't sandboxed.** It has the same access to your files as you do.
  The CLIs get your login shell's environment, including any keys you export
  there.
- **It sees Claude sessions from your other apps.** The notch shows which ones
  are running. If you turn on **Answer them from the notch**, the app adds a
  plugin to Claude Code that also tells it what each one is doing. That goes
  through a socket on your Mac that only you can open.
- **A pet from petdex is two files made by a stranger:** a short description and
  a picture. The app fetches both itself, only from petdex's own address, checks
  them, and never runs anything. The five pets that come with the app need no
  download.
- **Chats are saved unencrypted** in
  `~/Library/Application Support/MiniPetAgents/`.

The app has no telemetry. Your prompts go to the provider whose CLI you chose.

## What to report here

- A way past the choice you made for a pet, such as an agent that changes a file
  on Ask first.
- An approval given without you, or one that covers more than the app showed you.
- A way to make the app run a command or send a prompt you didn't ask for.
- A pet that runs code, or writes outside its own folder.
- Anything wrong with a release build or the workflows that make it.

A bug in one of the CLIs belongs with its vendor, and a malicious pack belongs
with [petdex](https://petdex.dev). An agent doing something unwelcome on Full
access is the behaviour described above, not a vulnerability.
