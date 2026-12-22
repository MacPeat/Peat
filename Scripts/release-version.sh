#!/bin/bash
# Read the shared Xcode version. VirtualBuddy pipes the selected main commit's file through "-".
set -euo pipefail

config="${1:-$(dirname "$0")/../Config/Base.xcconfig}"
awk '
  /^[[:space:]]*MARKETING_VERSION[[:space:]]*=/ {
    count++
    sub(/^[^=]*=[[:space:]]*/, "")
    sub(/[[:space:]]*\/\/.*/, "")
    sub(/[[:space:]]+$/, "")
    version = $0
  }
  END {
    if (count != 1 || version !~ /^[0-9]+\.[0-9]+\.[0-9]+$/) {
      print "Set MARKETING_VERSION once in Config/Base.xcconfig using major.minor.patch." > "/dev/stderr"
      exit 1
    }
    print version
  }
' "$config"
