#!/bin/sh
# Hands what Claude Code reports to the app and prints the app's answer, if any.
# With no app listening, nc ends at once and Claude carries on as usual.
[ -n "$MINIPETAGENTS" ] && exit 0   # The app's own sessions already talk to it.
/usr/bin/nc -U "${MINIPETAGENTS_SOCKET:-$HOME/Library/Application Support/MiniPetAgents/claude.sock}" 2>/dev/null
exit 0
