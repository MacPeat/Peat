#!/bin/bash
# Exercise the download path from a brand-new temporary home.
set -euo pipefail
source "$(dirname "$0")/test-app.sh"
"$CLI" engine install
"$CLI" engine list | grep -F "$ENGINE_ID"
test -x "$PEAT_HOME/engines/$ENGINE_ID/engine/bin/wine"
echo "First run passed."
