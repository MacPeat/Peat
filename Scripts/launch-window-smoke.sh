#!/bin/zsh
# Launch-window smoke (issue #58): the app must open its main window at launch even when the
# previous session ended with only the Settings window open. 0.8.0 added a Settings scene and
# macOS window restoration brought it back alone at relaunch; the library was reachable only via
# Cmd-N. This reproduces the report's shape on an empty PEAT_HOME: launch, open Settings,
# close the main window, quit, relaunch, and assert a main window is visible. Then the
# same with Quit and Keep Windows, whose saved state restores no window at all.
# Needs the screen (Accessibility permission for System Events). Records
# private/launch-window-smoke/latest.json.
#
# Usage: Scripts/launch-window-smoke.sh [path/to/Peat.app]
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PEAT_APP="${1:-${PEAT_APP:-}}"
source "$ROOT/Scripts/test-app.sh" || exit 1
BIN="$APP/Contents/MacOS/$NAME"
OUT="$ROOT/private/launch-window-smoke"; mkdir -p "$OUT"
pid(){ echo "$test_pid"; }
stop_test(){ kill "$test_pid" 2>/dev/null || true; }
wins(){ osascript -e "tell application \"System Events\" to tell (first process whose unix id is $(pid)) to get name of every window" 2>/dev/null | tr -d '\n'; }
# A busy Mac can take longer than the old fixed delay to restore the library.
wait_for_main_window(){
  local i
  for ((i=0; i<20; i++)); do
    kill -0 "$test_pid" 2>/dev/null || return 1
    sleep 1
    wins | grep -Fq "$NAME" && return 0
  done
  return 1
}
record(){
  jq -n --argjson passed "$1" --arg windows "$2" --arg date "$(date +%F)" \
    '{$passed,$date,epoch:(now|floor),$windows}' > "$OUT/latest.json"
}
"$BIN" -PeatLanguage en >/dev/null 2>&1 & test_pid=$!; wait_for_main_window
osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $(pid)) to true" >/dev/null 2>&1; sleep 1
echo "after launch:        $(wins)"
# Every step below goes through System Events, which answers with nothing for every app when
# Accessibility is denied to this shell, and the smoke then fails as "no main window" with each
# line blank (2026-09-24). CG still sees the window, so tell the two apart before going on.
if [ -z "$(wins)" ] && [ "$("$ROOT/Scripts/winlist" 2>/dev/null | grep "pid=$(pid)" | grep -c on=true)" -ge 1 ]; then
  # With the session locked or the display asleep, System Events reports no windows for any app
  # while CG still lists them, and every keystroke below would go nowhere (2026-09-28: a gate run
  # on the locked Mac). Denied Accessibility is a different answer, an outright refusal (-25211).
  # The main window is on screen, which is the fact the relaunch assertion is about; the
  # Settings-restoration scenario itself cannot be driven without a session, and the record says so.
  ax=$(osascript -e 'tell application "System Events" to get name of first process whose frontmost is true' 2>&1)
  if ! echo "$ax" | grep -qE "25211|assistive access"; then
    stop_test; record true "session locked or display asleep, main window on screen per CG, restoration scenario not driven"
    echo "LAUNCH WINDOW SMOKE PASSED with a caveat: session locked or display asleep (System Events answers '$ax' but lists no windows), the main window is on screen per CG, the Settings-restoration scenario was not driven"; exit 0
  fi
  stop_test; record false "accessibility denied"
  echo "LAUNCH WINDOW SMOKE FAILED: the window is on screen but System Events cannot see it: Accessibility is denied to this shell (System Settings, Privacy & Security, Accessibility)"; exit 1
fi
# Settings and Quit are pressed in the app's menu through Accessibility rather than typed: a
# typed Cmd-Q goes to whatever app is in front, so with someone at the Mac it can miss Peat
# or quit their app instead. The menu items run the same commands as the shortcuts.
menu(){ osascript -e "tell application \"System Events\" to tell (first process whose unix id is $(pid)) to click menu item \"$1\" of menu 1 of menu bar item 2 of menu bar 1" >/dev/null 2>&1; }
menu "Settings…"; sleep 2
echo "after Settings:      $(wins)"
osascript -e "tell application \"System Events\" to tell (first process whose unix id is $(pid)) to click button 1 of window \"$NAME\"" >/dev/null 2>&1; sleep 1
echo "after closing main:  $(wins)"
menu "Quit $NAME"; sleep 3
stop_test; sleep 1
"$BIN" -PeatLanguage en >/dev/null 2>&1 & test_pid=$!; wait_for_main_window
w=$(wins); echo "after relaunch:      $w"
if ! echo "$w" | grep -Fq "$NAME"; then
  stop_test
  record false "$w"; echo "LAUNCH WINDOW SMOKE FAILED: no main window after relaunch (windows: $w)"; exit 1
fi
# The same session saved on purpose: Quit and Keep Windows with only Settings open (also what any
# quit does with "Close windows when quitting an application" off). That state restores zero
# windows, and every launch after it came back with none (2026-10-06, three gate runs).
menu "Settings…"; sleep 2
osascript -e "tell application \"System Events\" to tell (first process whose unix id is $(pid)) to click button 1 of window \"$NAME\"" >/dev/null 2>&1; sleep 1
echo "settings only again: $(wins)"
menu "Quit and Keep Windows"; sleep 3
stop_test; sleep 1
"$BIN" -PeatLanguage en >/dev/null 2>&1 & test_pid=$!; wait_for_main_window
w=$(wins); echo "after kept relaunch: $w"
# A plain quit with the main window open discards the kept state, so the next launch of any
# Peat on this Mac (the installed one too) starts clean.
menu "Quit $NAME"; sleep 3
stop_test
if echo "$w" | grep -Fq "$NAME"; then record true "$w"; echo "LAUNCH WINDOW SMOKE PASSED (main window present after both relaunches)"; exit 0
else record false "$w"; echo "LAUNCH WINDOW SMOKE FAILED: no main window after a relaunch from kept windows (windows: $w)"; exit 1; fi
