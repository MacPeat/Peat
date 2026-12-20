#!/bin/bash
# Monitor the actual default profile, including optional components.
set -euo pipefail
source "$(dirname "$0")/test-app.sh"
plutil -extract components json -o - "$WORK/manifest.json" |
  /usr/bin/jq -er 'to_entries[] | [.key, .value.url, .value.sha256] | @tsv' > "$WORK/components"
test -s "$WORK/components"
drift=0
unavailable=0
while IFS=$'\t' read -r name url expected; do
  if ! actual=$(curl -fsSL --retry 3 --max-time 900 "$url" | shasum -a 256 | awk '{print $1}'); then
    echo "$name unavailable at $url"
    unavailable=1
  elif [ "$actual" != "$expected" ]; then
    echo "$name checksum changed at $url"
    drift=1
  else
    echo "$name verified"
  fi
done < "$WORK/components"
if [ "$drift" = 1 ]; then
  if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "kind=drift" >> "$GITHUB_OUTPUT"; fi
  exit 1
fi
test "$unavailable" = 0
