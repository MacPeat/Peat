#!/bin/bash
# Run only inside the disposable VirtualBuddy guest. Never install a service.
set -euo pipefail
set +x
umask 077
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin:/usr/local/bin:/opt/homebrew/bin"

[[ "$(sysctl -n hw.model)" == VirtualMac* && "$(id -u)" != 0 ]] || {
  echo "Use a non-root account in a macOS VM." >&2
  exit 1
}
cd "$HOME/peat-job"

case "$1" in
  prepare)
    version=$2
    digest=$3
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$digest" =~ ^[0-9a-f]{64}$ ]]
    [[ "$(uname -m)" == arm64 && "$(sw_vers -productVersion)" == 27.* ]]
    xcodebuild -version | grep '^Xcode 27\.'
    xcodebuild -checkFirstLaunchStatus
    xcrun --find notarytool
    xcrun --find stapler
    gh --version
    mkdir actions-runner
    curl -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
      --retry 2 --max-time 240 -o runner.tar.gz \
      "https://github.com/actions/runner/releases/download/v$version/actions-runner-osx-arm64-$version.tar.gz"
    printf '%s  runner.tar.gz\n' "$digest" | shasum -a 256 -c -
    tar -xzf runner.tar.gz -C actions-runner
    ;;
  run)
    run=$2 attempt=$3 sha=$4 job=$5
    [[ "$run" =~ ^[0-9]+$ && "$attempt" =~ ^[0-9]+$ && "$sha" =~ ^[0-9a-f]{40}$ ]]
    [[ "$job" == verify || "$job" == publish ]]

    # A runner label routes a job. Independently reject any other job before
    # checkout. Bake the host's expected values into the hook outside _work.
    export ACTIONS_RUNNER_HOOK_JOB_STARTED="$PWD/check-job.sh"
    {
      echo '#!/bin/bash'
      printf 'expected=%q\n' "$run:$attempt:$sha:$job"
      cat <<'CHECK'
set -eu
[[ "$GITHUB_REPOSITORY" == MacPeat/Peat && "$GITHUB_REF" == refs/heads/main &&
   "$GITHUB_EVENT_NAME" == workflow_dispatch &&
   "$GITHUB_WORKFLOW_REF" == MacPeat/Peat/.github/workflows/release.yml@refs/heads/main &&
   "$GITHUB_RUN_ID:$GITHUB_RUN_ATTEMPT:$GITHUB_SHA:$GITHUB_JOB" == "$expected" ]] || {
  echo "::error::This VM accepts only the requested Peat main release job."
  exit 1
}
CHECK
    } > "$ACTIONS_RUNNER_HOOK_JOB_STARTED"
    chmod 700 "$ACTIONS_RUNNER_HOOK_JOB_STARTED"
    cd actions-runner
    IFS= read -r config
    [[ -n "$config" ]]
    exec ./run.sh --jitconfig "$config" </dev/null
    ;;
  *) exit 2 ;;
esac
