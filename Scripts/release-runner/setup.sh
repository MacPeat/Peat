#!/bin/bash
# One-time provisioning from an interactive Terminal on the Mac.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
# shellcheck source=Scripts/release-runner/virtualbuddy.sh
source ./virtualbuddy.sh

source_vm="Peat Release Setup"
mkdir -p "$state"
[[ ! -e "$state/builder.uuid" ]] || fail "A builder is already configured."
check_vm "$source_vm"
vb status "$source_vm" --json | jq -e '.machine | .state == "running" and .baseImage == null' >/dev/null ||
  fail "Boot the Apple-installed $source_vm VM first."
address=$(guest_address "$source_vm")
[[ "$address" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || fail "No DHCP lease for the VM yet."

# Send only the two signed programs. No host configuration or accounts.
developer=$(xcode-select -p)
xcode=${developer%/Contents/Developer}
cli=$(command -v gh)
if [[ -d "$state/Bootstrap/Xcode.app" ]]; then xcode="$state/Bootstrap/Xcode.app"; fi
if [[ -x "$state/Bootstrap/gh" ]]; then cli="$state/Bootstrap/gh"; fi
echo "Checking Xcode and its nested tools before connecting. This may take a minute."
codesign --verify --deep --strict --verbose=1 -R='anchor apple and identifier "com.apple.dt.Xcode"' "$xcode" ||
  fail "Xcode did not pass verification. Put a clean Apple-signed copy in $state/Bootstrap/Xcode.app."
codesign --verify --strict -R='anchor apple generic and certificate leaf[subject.OU] = "VEKTX9H2N7"' "$cli" ||
  fail "Use the signed gh binary from the GitHub CLI macOS release."
if [[ ! -e "$state/builder_ed25519" ]]; then
  ssh-keygen -q -t ed25519 -N '' -C peat-builder -f "$state/builder_ed25519"
fi
socket_dir=$(mktemp -d /tmp/peat-setup.XXXXXXXX)
control="$socket_dir/control"
remote="$account@$address"
disconnect() {
  ssh -F /dev/null -S "$control" -O exit "$remote" 2>/dev/null || true
  rmdir "$socket_dir"
}
trap disconnect EXIT

echo "Connect to the setup VM at $address. Use only its Peat Builder password."
echo "Check the SSH fingerprint in the VM with ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub"
# Wait locally. The guest limits the time allowed for SSH authentication.
if [[ -t 0 ]]; then
  read -rs -p "Press Return to display the guest SSH password prompt. "
  unset REPLY
  printf '\n'
fi
ssh -o StrictHostKeyChecking=ask -o HostKeyAlgorithms=ssh-ed25519 -o PubkeyAuthentication=no \
  "${ssh_flags[@]}" -M -N -f -S "$control" "$remote" ||
  fail "Guest login failed or expired. Run Scripts/release-runner/setup.sh again when ready."
session() { ssh -S "$control" "${ssh_flags[@]}" -o BatchMode=yes "$@"; }
session "$remote" 'sysctl -n hw.model | grep -q "^VirtualMac" && mkdir -p -m 700 .ssh'
# Allow diagnosis of a failed first launch without another interactive login.
# The guest-only key allows neither a PTY nor forwarding.
printf 'restrict %s\n' "$(cat "$state/builder_ed25519.pub")" |
  session "$remote" 'umask 077; cat > .ssh/peat-key
    grep -Fxq -f .ssh/peat-key .ssh/authorized_keys 2>/dev/null || cat .ssh/peat-key >> .ssh/authorized_keys
    rm .ssh/peat-key'
if ! session "$remote" 'test -d /Applications/Xcode.app'; then
  echo "Copying Xcode into the guest. This may take a few minutes."
  tar -C "$(dirname "$xcode")" -cf - "$(basename "$xcode")" |
    session "$remote" 'mkdir -p peat-setup && tar -C peat-setup -xpf -'
fi
session "$remote" 'set -e
  umask 077
  mkdir -p .local/bin
  cat > peat-gh
  codesign --verify --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"VEKTX9H2N7\"" peat-gh
  install -m 755 peat-gh .local/bin/gh
  rm peat-gh' < "$cli"
echo "Checking Xcode inside the VM. This may take a minute."
# Expand paths and parameters in the guest shell.
# shellcheck disable=SC2016
session -t "$remote" '
  set -e
  if [[ -d /Applications/Xcode.app ]]; then
    app=/Applications/Xcode.app
  else
    set -- peat-setup/*.app
    [[ $# == 1 && -d "$1" ]]
    app=$1
  fi
  codesign --verify --deep --strict --verbose=1 -R="anchor apple and identifier \"com.apple.dt.Xcode\"" "$app"
  spctl --assess --type execute --verbose=2 "$app"
  echo "If prompted, use your Peat Builder password for sudo and review the Xcode license."
  if [[ "$app" != /Applications/Xcode.app ]]; then
    sudo mv "$app" /Applications/Xcode.app
    rmdir peat-setup
  fi
  if [[ "$(xcode-select -p 2>/dev/null)" != /Applications/Xcode.app/Contents/Developer ]]; then
    sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
  fi
  xcodebuild -license check || {
    result=$?
    if (( result >= 128 )); then exit "$result"; fi
    sudo xcodebuild -license
  }
  xcodebuild -checkFirstLaunchStatus || sudo xcodebuild -runFirstLaunch
  xcodebuild -checkFirstLaunchStatus
  xcodebuild -version
'
guest 'xcodebuild -checkFirstLaunchStatus && .local/bin/gh --version'
disconnect
trap - EXIT

echo "Confirm Shut Down in the setup VM if macOS asks. The base will be created after it stops."
vb stop "$source_vm" --wait --timeout 600
vb base create "$source_vm" --name "$base" --timeout 600
vb create "$builder" --base "$base" --json | jq -er '.machine.uuid' > "$state/builder.uuid.tmp"
check_builder "$(cat "$state/builder.uuid.tmp")"
mv "$state/builder.uuid.tmp" "$state/builder.uuid"
echo "Ready for Scripts/release-runner.sh verify."
