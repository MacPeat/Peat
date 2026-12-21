#!/bin/bash
# Source from an integration check after xcodebuild. A fresh directory keeps
# the CLI link and test data out of both Peat homes, even if PEAT_HOME was set.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${PEAT_APP:-$ROOT/DerivedData/Build/Products/Debug/Peat Dev.app}"
APP="$(cd "$APP" && pwd)" || { echo "Build the Peat scheme or set PEAT_APP to a built app." >&2; exit 1; }
INFO="$APP/Contents/Info.plist"
NAME=$(plutil -extract CFBundleExecutable raw -o - "$INFO")
SCHEME=$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw -o - "$INFO")
case "$NAME/$SCHEME" in
  'Peat Dev/peat-dev'|'Peat/peat') ;;
  *) echo "Unexpected app and URL scheme: $NAME/$SCHEME" >&2; exit 1 ;;
esac
WORK=$(mktemp -d "${TMPDIR:-/tmp}/peat-test.XXXXXXXX")
trap 'rm -rf "$WORK"' EXIT
export PEAT_HOME="$WORK/home"
export XDG_CACHE_HOME="$WORK/cache"
unset PEAT_TOOLS PEAT_WINELOADER
mkdir -p "$PEAT_HOME" "$XDG_CACHE_HOME"
CLI="$WORK/$SCHEME"
ln -s "$APP/Contents/MacOS/$NAME" "$CLI"
"$CLI" engine manifest > "$WORK/manifest.json"
ENGINE_ID=$(plutil -extract id raw -o - "$WORK/manifest.json")
