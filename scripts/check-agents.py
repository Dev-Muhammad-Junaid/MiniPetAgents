#!/usr/bin/env python3
"""Verify every AI CLI still accepts the arguments the app passes it.

Two levels:

  ./scripts/check-agents.py           contract check — free, no model calls
  ./scripts/check-agents.py --live    also send one tiny prompt per provider

The contract check exists because a CLI can accept a flag on one subcommand
and reject it on another. Codex is the live example: `codex exec` takes
`--sandbox`, but `codex exec resume` does not, so the app worked on a pet's
first message and hard-failed on every follow-up. Checking `codex exec --help`
alone does not catch that — each invocation path has to be checked separately.

Exit code is non-zero if any check fails, so this can gate a release.
"""
import argparse
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "app" / "MiniPetAgents"

# How the app starts each tool. The flags themselves are read from the Swift
# source, so this list can't fall behind. `help` holds every subcommand path the
# flags are used with.
PROVIDERS = {
    "claude": {
        "binary": "claude",
        "source": "ClaudeSession.swift",
        "help": [[]],
        "live": {
            "args": ["-p", "--output-format", "stream-json", "--input-format",
                     "stream-json", "--verbose"],
            "stdin": json.dumps({"type": "user", "message": {"role": "user",
                     "content": [{"type": "text", "text": "reply with exactly: OK"}]}}) + "\n",
        },
    },
    "codex": {
        "binary": "codex",
        "source": "CodexSession.swift",
        "help": [["exec"], ["exec", "resume"]],
        "live": {"args": ["exec", "--json", "--skip-git-repo-check",
                          "-c", 'sandbox_mode="read-only"', "--",
                          "reply with exactly: OK"], "stdin": ""},
    },
    "copilot": {
        "binary": "copilot",
        "source": "CopilotSession.swift",
        "help": [[]],
        "live": {"args": ["-p", "reply with exactly: OK",
                          "--output-format", "json"], "stdin": ""},
    },
    "cursor": {
        "binary": "cursor-agent",
        "source": "CursorSession.swift",
        "help": [[]],
        "live": {"args": ["-p", "--output-format", "stream-json", "--mode", "ask",
                          "--", "reply with exactly: OK"], "stdin": ""},
    },
    # These two are talked to while they run, so they only have to say hello.
    "gemini": {"binary": "agy", "speaks": ["acp"]},
    "opencode": {"binary": "opencode", "speaks": ["acp"]},
}

FLAG_RE = re.compile(r'"(--?[a-zA-Z][a-zA-Z0-9-]*)["=]')


def run(cmd, stdin="", timeout=90):
    try:
        # Not here: OpenCode leaves a file in every repository it is started in.
        p = subprocess.run(cmd, input=stdin, capture_output=True, cwd=tempfile.gettempdir(),
                           text=True, timeout=timeout)
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except subprocess.TimeoutExpired:
        return 124, "<timed out>"
    except FileNotFoundError:
        return 127, "<not found>"


# Wording that means "you are not signed in", independent of what the app
# happens to look for. Kept deliberately broader than the app's own list so a
# CLI that reworded its auth error is reported as a gap in the app, not as a
# mystery failure.
GENERIC_AUTH = [
    "not logged in", "not authenticated", "login required",
    "authentication required", "unauthenticated", "unauthorized",
    "please log in", "please sign in", "run 'agent login'", "run `agent login`",
    "api key", "credentials",
]


def app_auth_markers():
    """The substrings AgentSession.swift actually matches on."""
    text = (SRC / "AgentSession.swift").read_text()
    m = re.search(r"let authFailureMarkers: \[String\] = \[(.*?)\]", text, re.S)
    return re.findall(r'"([^"]+)"', m.group(1)) if m else []


def looks_like_auth(text):
    low = text.lower()
    return any(k in low for k in GENERIC_AUTH)


def check_contract(name, spec):
    """Every flag the app passes must appear in --help for each path it is used on."""
    binary = shutil.which(spec["binary"])
    if not binary:
        return [(name, "flags", "SKIP", f"{spec['binary']} not installed")]
    if "speaks" in spec:
        hello = {"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {"protocolVersion": 1, "clientCapabilities": {}}}
        rc, text = run([binary] + spec["speaks"], stdin=json.dumps(hello) + "\n")
        ok = re.search(r'"protocolVersion":\s*1\b', text)
        return [(name, " ".join([spec["binary"]] + spec["speaks"]), "PASS" if ok else "FAIL",
                 "speaks version 1 of the protocol" if ok else f"no answer to a greeting (rc={rc}): {text.strip()[:80]}")]
    flags = sorted(set(FLAG_RE.findall((SRC / spec["source"]).read_text())))
    results = []
    for path in spec["help"]:
        command = " ".join([spec["binary"]] + path)
        rc, text = run([binary] + path + ["--help"])
        missing = [f for f in flags if not re.search(rf"(?<![\w-]){re.escape(f)}(?![\w-])", text)]
        if rc not in (0, 1) or not text.strip():
            results.append((name, command, "FAIL", f"--help failed (rc={rc})"))
        elif missing:
            results.append((name, command, "FAIL", f"no longer accepts {missing}"))
        else:
            results.append((name, command, "PASS", f"{len(flags)} flags accepted"))
    return results


def check_live(name, spec):
    binary = shutil.which(spec["binary"])
    if not binary:
        return (name, "live", "SKIP", "binary not installed")
    if not spec.get("live"):
        return (name, "live", "SKIP", "no live test defined")
    rc, out = run([binary] + spec["live"]["args"], stdin=spec["live"]["stdin"], timeout=180)
    if "Raw mode is not supported" in out:
        return (name, "live", "FAIL", "CLI tried to render an interactive TUI")
    if "unexpected argument" in out or "unknown option" in out.lower():
        return (name, "live", "FAIL", out.strip().splitlines()[0][:100])
    if looks_like_auth(out) and "OK" not in out:
        # Being signed out is the operator's problem, not a code regression —
        # but the app still has to *recognise* it, or the pet shows a raw
        # stderr dump instead of a sign-in hint.
        low = out.lower()
        if any(m in low for m in app_auth_markers()):
            return (name, "live", "AUTH", "not signed in — the app will prompt correctly")
        return (name, "live", "FAIL",
                "auth error the app does NOT recognise — add wording to "
                f"authFailureMarkers: {out.strip().splitlines()[0][:70]}")
    if "OK" in out:
        return (name, "live", "PASS", "round trip returned a reply")
    return (name, "live", "FAIL", f"rc={rc}, no reply found: {out.strip()[:100]}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--live", action="store_true",
                    help="also send one tiny prompt per provider (uses real tokens)")
    ap.add_argument("--only", help="check a single provider by name")
    args = ap.parse_args()

    names = [args.only] if args.only else list(PROVIDERS)
    rows, failed = [], False

    for name in names:
        spec = PROVIDERS[name]
        for r in check_contract(name, spec):
            rows.append(r)
        if args.live:
            rows.append(check_live(name, spec))

    width = max(len(f"{r[0]} / {r[1]}") for r in rows) + 2
    print()
    for provider, check, status, detail in rows:
        label = f"{provider} / {check}"
        mark = {"PASS": "ok  ", "FAIL": "FAIL", "SKIP": "skip", "AUTH": "auth"}[status]
        print(f"  {mark}  {label:<{width}} {detail}")
        failed = failed or status == "FAIL"
    print()

    if failed:
        print("Some providers would fail inside the app. Fix before shipping.")
        return 1
    if any(r[2] == "AUTH" for r in rows):
        print("All providers accept the arguments the app passes.")
        print("Some are signed out — sign in to exercise them end to end.")
        return 0
    print("All installed providers accept the arguments the app passes.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
