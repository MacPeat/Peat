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
codesign --verify --strict -R='anchor apple' "$xcode"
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
ssh -o StrictHostKeyChecking=ask -o HostKeyAlgorithms=ssh-ed25519 -o PubkeyAuthentication=no \
  "${ssh_flags[@]}" -M -N -f -S "$control" "$remote"
session() { ssh -S "$control" "${ssh_flags[@]}" -o BatchMode=yes "$@"; }
session "$remote" 'sysctl -n hw.model | grep -q "^VirtualMac" && mkdir -p -m 700 .ssh'
echo "Copying Xcode into the guest. This may take a few minutes."
if ! session "$remote" 'test -d /Applications/Xcode.app'; then
  tar -C "$(dirname "$xcode")" -cf - "$(basename "$xcode")" |
    session "$remote" 'mkdir -p peat-setup && tar -C peat-setup -xf -'
fi
session "$remote" 'cat > peat-gh && chmod 755 peat-gh' < "$cli"
echo "Review the Xcode license in the guest if prompted. Use the same guest password for sudo."
session -t "$remote" '
  set -e
  if [[ ! -d /Applications/Xcode.app ]]; then
    codesign --verify --strict -R="anchor apple" peat-setup/*.app
    sudo mv peat-setup/*.app /Applications/Xcode.app
    rmdir peat-setup
  fi
  sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
  if ! xcodebuild -license check >/dev/null 2>&1; then sudo xcodebuild -license; fi
  sudo xcodebuild -runFirstLaunch
  xcodebuild -checkFirstLaunchStatus
  xcodebuild -version
  sudo mkdir -p /usr/local/bin
  sudo install -m 755 peat-gh /usr/local/bin/gh
  /usr/local/bin/gh --version
  rm peat-gh
'
# Restrict the dedicated key to the guest with no PTY or forwarding.
printf 'restrict %s\n' "$(cat "$state/builder_ed25519.pub")" |
  session "$remote" 'umask 077; cat > .ssh/peat-key
    grep -Fxq -f .ssh/peat-key .ssh/authorized_keys 2>/dev/null || cat .ssh/peat-key >> .ssh/authorized_keys
    rm .ssh/peat-key'
guest 'xcodebuild -checkFirstLaunchStatus && /usr/local/bin/gh --version'
disconnect
trap - EXIT

echo "Shutting down the setup VM and sealing the base."
vb stop "$source_vm" --wait --timeout 120
vb base create "$source_vm" --name "$base" --timeout 600
vb create "$builder" --base "$base" --json | jq -er '.machine.uuid' > "$state/builder.uuid.tmp"
check_builder "$(cat "$state/builder.uuid.tmp")"
mv "$state/builder.uuid.tmp" "$state/builder.uuid"
echo "Ready for Scripts/release-runner.sh verify."
