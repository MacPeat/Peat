#!/bin/bash
# Read the marketing version shared by the app and WineLoader in Xcode.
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
