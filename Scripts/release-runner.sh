#!/bin/bash
# Dispatch one trusted main build and service it with a disposable macOS VM.
set -euo pipefail
set +x
umask 077
unset GH_DEBUG
cd "$(dirname "$0")/release-runner"
# shellcheck source=Scripts/release-runner/virtualbuddy.sh
source ./virtualbuddy.sh

repo=MacPeat/Peat
workflow=.github/workflows/release.yml
job='' run='' runner_id='' booted=no
api() {
  local path=$1
  shift
  gh api --hostname github.com -H 'X-GitHub-Api-Version: 2026-03-10' "repos/$repo/$path" "$@"
}
main_sha() { api commits/main --jq '.sha'; }

case "$*" in
  verify|publish) job=$1 ;;
  "serve "*)
    [[ $# == 2 && "$2" =~ ^[0-9]+$ ]] || fail "Supply a workflow run ID."
    run=$2 ;;
  *) fail "Usage: $0 verify | publish | serve RUN_ID" ;;
esac

[[ -s "$state/builder.uuid" && -s "$state/builder_ed25519" && -s "$state/known_hosts" ]] ||
  fail "Set up VirtualBuddy first. See docs/release-runner.md."
vm=$(cat "$state/builder.uuid")
[[ "$vm" =~ ^[[:xdigit:]-]{36}$ ]] || fail "Invalid builder UUID."
ensure_virtualbuddy
check_builder "$vm"
sha=$(main_sha)
[[ "$sha" =~ ^[a-f0-9]{40}$ ]] || fail "Cannot identify main."
actor=$(gh api --hostname github.com user --jq '.login')

# Limit registration to the requesting maintainer's release dispatch.
check_run() {
  local data title deadline=$((SECONDS + 30))
  # GitHub may populate the title before the run is queued. Require all
  # dispatch details to match in the same response before registering.
  until data=$(api "actions/runs/$run") && jq -e --arg actor "$actor" --arg sha "$sha" --arg workflow "$workflow" '
    .path == $workflow and .event == "workflow_dispatch" and .head_branch == "main" and
    .head_sha == $sha and .actor.login == $actor and .triggering_actor.login == $actor and
    .repository.full_name == "MacPeat/Peat" and .head_repository.full_name == "MacPeat/Peat" and
    (.display_title == "Peat verify · virtualbuddy" or .display_title == "Peat publish · virtualbuddy") and
    (.status == "queued" or .status == "in_progress" or .status == "requested")
  ' <<<"$data" >/dev/null; do
    (( SECONDS < deadline )) || fail "Expected your pending Peat release workflow on current main."
    sleep 2
  done
  title=$(jq -r '.display_title' <<<"$data")
  if [[ -z "$job" ]]; then
    case "$title" in
      "Peat verify · virtualbuddy") job=verify ;;
      "Peat publish · virtualbuddy") job=publish ;;
      *) fail "Expected a VirtualBuddy verification or release run." ;;
    esac
  fi
  [[ "$title" == "Peat $job · virtualbuddy" ]] || fail "Unexpected workflow parameters."
  attempt=$(jq -er '.run_attempt' <<<"$data")
  label="peat-release-$run-$attempt"
}

if [[ -n "$run" ]]; then check_run; fi
# Read the same commit the guest will check out, even when the host has local edits.
version=$(api "contents/Config/Base.xcconfig?ref=$sha" -H 'Accept: application/vnd.github.raw+json' |
  ../release-version.sh -)
echo "Peat $version · $job · main at $sha"
if [[ "$job" == publish ]]; then
  tags=$(api "git/matching-refs/tags/v$version" --jq '.[].ref')
  ! grep -Fxq "refs/tags/v$version" <<<"$tags" ||
    fail "Tag v$version already exists. Bump MARKETING_VERSION in Config/Base.xcconfig on main."
fi

# Use GitHub's current release and verify the download inside the guest.
download=$(api actions/runners/downloads --jq '.[] | select(.os=="osx" and .architecture=="arm64")')
runner_version=$(jq -er '.filename | capture("^actions-runner-osx-arm64-(?<v>[0-9]+\\.[0-9]+\\.[0-9]+)\\.tar\\.gz$").v' <<<"$download")
digest=$(jq -er '.sha256_checksum | select(test("^[a-f0-9]{64}$"))' <<<"$download")
[[ "$runner_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$digest" =~ ^[0-9a-f]{64}$ ]] ||
  fail "Invalid runner download metadata."

cleanup() {
  local result=$1
  trap - EXIT
  trap '' INT TERM
  set +e
  if [[ -n "$runner_id" ]]; then
    # JIT runners normally disappear automatically. Remove only our own unused registration.
    if [[ "$(api "actions/runners/$runner_id" --jq .name 2>/dev/null)" == "$label" ]]; then
      api "actions/runners/$runner_id" --method DELETE >/dev/null || result=1
    fi
  fi
  if [[ "$booted" == yes ]]; then
    # The login window may wait indefinitely for a power confirmation.
    # Only the disposable disk owned by this invocation can be discarded.
    if ! vb stop "$vm" --wait --timeout 15 --quiet 2>/dev/null && (check_builder "$vm" running); then
      vb stop "$vm" --force --wait --timeout 30 --quiet || result=1
    fi
    if (check_builder "$vm") && vb reset "$vm" --quiet; then
      echo "Reset the disposable VM."
    else
      echo "Check $builder in VirtualBuddy. Its disposable disk may still contain build data." >&2
      result=1
    fi
  fi
  rmdir "$state/in-use"
  exit "$result"
}
mkdir "$state/in-use" 2>/dev/null || fail "The local builder is already in use."
trap 'cleanup "$?"' EXIT
trap 'exit 130' INT TERM
check_builder "$vm"
vb reset "$vm" --quiet
vb start "$vm" --quiet
booted=yes
check_vm "$vm"
wait_for_guest "$vm"
guest "umask 077 && mkdir peat-job && cat > peat-job/guest.sh && /bin/bash peat-job/guest.sh prepare $runner_version $digest" < guest.sh

[[ "$(main_sha)" == "$sha" ]] || fail "main changed during startup. Review the new commit first."
if [[ -z "$run" ]]; then
  run=$(api actions/workflows/release.yml/dispatches -f ref=main \
    -f "inputs[mode]=$job" -f 'inputs[runner]=virtualbuddy' --jq '.workflow_run_id')
  [[ "$run" =~ ^[0-9]+$ ]] || fail "GitHub did not return a workflow run ID."
fi
echo "https://github.com/$repo/actions/runs/$run"
check_run
deadline=$((SECONDS + 180))
until api "actions/runs/$run/attempts/$attempt/jobs" | jq -e --arg job "$job" --arg label "$label" '
  any(.jobs[]; .name == $job and .status == "queued" and .labels == [$label])
' >/dev/null; do
  (( SECONDS < deadline )) || fail "No matching queued job. Check GitHub Actions."
  sleep 3
done
[[ "$(main_sha)" == "$sha" ]] || fail "main changed before runner registration."

# The GitHub CLI credentials stay on this Mac. Send the one-job configuration
# only over the pinned SSH connection, never as a host command-line argument.
jit=$(api actions/runners/generate-jitconfig -f "name=$label" -F runner_group_id=1 \
  -f "labels[]=$label" -f work_folder=_work)
runner_id=$(jq -er '.runner.id' <<<"$jit")
config=$(jq -er --arg label "$label" '
  select(.runner.name == $label and [.runner.labels[].name] == [$label]) |
  .encoded_jit_config | select(length > 0)
' <<<"$jit")
guest "/bin/bash peat-job/guest.sh run $run $attempt $sha $job" <<<"$config" &
connection=$!
unset jit config
deadline=$((SECONDS + 240))
while kill -0 "$connection" 2>/dev/null; do
  (( SECONDS < deadline )) || fail "Timed out waiting for the assigned runner."
  status=$(api "actions/runs/$run/attempts/$attempt/jobs" | jq -r --arg job "$job" '
    .jobs[] | select(.name == $job) | [.status, .runner_id] | join(":")')
  case "$status" in
    "in_progress:$runner_id"|"completed:$runner_id") break ;;
    queued:*|waiting:*) sleep 4 ;;
    *) fail "Job canceled or assigned to another runner." ;;
  esac
done
wait "$connection"
for _ in {1..12}; do
  outcome=$(api "actions/runs/$run/attempts/$attempt/jobs" | jq -r --arg job "$job" --arg id "$runner_id" '
    .jobs[] | select(.name == $job and (.runner_id | tostring) == $id) | .conclusion // empty')
  if [[ -n "$outcome" ]]; then
    echo "Peat $version · $job finished with $outcome."
    break
  fi
  sleep 5
done
[[ -n "$outcome" ]] || fail "Runner exited without a confirmed result. Check GitHub Actions."
[[ "$outcome" == success ]]
