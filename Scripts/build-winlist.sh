#!/bin/zsh
# Builds Scripts/winlist, the CGWindowList helper the smoke scripts use to find a game window
# (id, owner pid, title, frame, on-screen). Wine windows are invisible to AppleScript, so the
# screen tests key off the window server instead.
set -euo pipefail
cd "$(dirname "$0")"
xcrun swiftc -swift-version 6 -strict-concurrency=complete -target arm64-apple-macos27.0 -O -o winlist winlist.swift
[ -x winlist ] && echo "built Scripts/winlist"
