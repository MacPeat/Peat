#!/bin/zsh
# Upgrade replay fixture: the exact files this build writes for a fresh home (engine manifest,
# bottle settings, library index), frozen under Tests/Fixtures/homes/<version>/ so every later
# build proves it still reads them (Tests/PeatTests/UpgradeReplayTests.swift). The 0.8.0
# regression (#21) was an on-disk shape nobody had frozen. Run at each release and commit the
# folder. Needs the network for the engine unless the real home's download cache is seeded.
# Usage: Scripts/snapshot-home.sh <version>
set -euo pipefail
cd "$(dirname "$0")/.."
V="${1:?version, e.g. 0.9.0}"
[[ "$V" =~ '^[0-9]+(\.[0-9]+){1,2}$' ]] || { echo "Expected a numeric version" >&2; exit 2; }
source Scripts/test-app.sh
H="$PEAT_HOME"
OUT="Tests/Fixtures/homes/$V"
[ ! -e "$OUT" ] || { echo "Fixture $V already exists" >&2; exit 1; }
"$CLI" engine install >/dev/null
"$CLI" bottle create Games >/dev/null
mkdir -p "$OUT/engine" "$OUT/bottle"
cp "$H/engines/$ENGINE_ID/manifest.json" "$OUT/engine/manifest.json"
cp "$H/bottles/Games/bottle.json" "$OUT/bottle/bottle.json"
[ -f "$H/library.json" ] && cp "$H/library.json" "$OUT/library.json"
(cd "$H" && find . -maxdepth 3 -not -path './downloads*' -not -path '*/drive_c/*' -not -path '*/engine/*' -not -path '*/frameworks/*' -not -path '*/renderers/*' | sort) > "$OUT/listing.txt"
printf '{"version": "%s", "engine": "%s", "date": "%s"}\n' "$V" "$ENGINE_ID" "$(date +%Y-%m-%d)" > "$OUT/snapshot.json"
echo "snapshot $V: $(ls "$OUT" | tr '\n' ' ')"
