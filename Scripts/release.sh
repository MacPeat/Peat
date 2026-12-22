#!/bin/bash
# Local fallback. GitHub Actions invokes the shared steps directly.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

mode=${1:-verify}
if [[ $# -gt 1 || ( "$mode" != verify && "$mode" != publish ) ]]; then
  echo "Usage: $0 [verify|publish]" >&2
  exit 2
fi
if [[ "$mode" == publish && "$(git branch --show-current)" != main ]]; then
  echo "Switch to the current main branch before publishing." >&2
  exit 1
fi

# Give Xcode a private checkout. Uncommitted edits and Config/Signing.xcconfig
# in the developer's working tree cannot leak into a build.
commit=$(git rev-parse HEAD)
export PEAT_RELEASE_DIR
PEAT_RELEASE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/peat-release.XXXXXXXX")
trap 'rm -rf "$PEAT_RELEASE_DIR"' EXIT
trap 'exit 130' INT TERM
git clone --quiet --no-hardlinks --no-checkout . "$PEAT_RELEASE_DIR/source"
cd "$PEAT_RELEASE_DIR/source"
git checkout --quiet --detach "$commit"
echo "Peat $(Scripts/release-version.sh) · $mode · $commit"

if [[ "$mode" == verify ]]; then
  Scripts/release-step.sh verify
else
  for step in prepare archive check notarize appcast publish; do
    Scripts/release-step.sh "$step"
  done
fi
