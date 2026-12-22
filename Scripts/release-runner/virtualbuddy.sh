#!/bin/bash
# Sourced by the host tools. Keep this identity separate from normal SSH use.
state="$HOME/Library/Application Support/Peat Release Runner"
vbctl_bin="${VBCTL:-$HOME/Applications/VirtualBuddy 2.3 Beta.app/Contents/MacOS/vbctl}"
base="Peat Release Base"
builder="Peat Release Runner"
account="peatbuilder"

fail() { echo "Peat runner: $*" >&2; exit 1; }

# Let the configured vbctl open its own app in the background once. Later
# commands, including cleanup, must not relaunch it if the user quits.
ensure_virtualbuddy() {
  [[ -x "$vbctl_bin" ]] || fail "Cannot run $vbctl_bin. Set VBCTL to the path of VirtualBuddy’s vbctl."
  "$vbctl_bin" status >/dev/null ||
    fail "Could not reach VirtualBuddy. If another version is open, quit it and try again."
}

vb() { "$vbctl_bin" "$@" --no-launch; }

check_vm() {
  vb status "$1" --json | jq -e '
    .machine.system == "mac" and .tunnelCount == 0 and .pendingTunnelCount == 0
  ' >/dev/null || fail "Expected a macOS guest with no service tunnels."
  vb share list "$1" --json | jq -e 'length == 0' >/dev/null ||
    fail "Remove all shared folders from the guest."
  vb network status "$1" --json | jq -e '
    (.devices | length) == 1 and .devices[0].kind == "nat"
  ' >/dev/null || fail "The VM needs one NAT network adapter."
}

# macOS DHCP records omit leading zeroes in MAC octets. Ignore unrelated
# leases, and always authenticate the host key independently of its address.
guest_address() {
  local mac candidate
  mac=$(vb network status "$1" --json | jq -er '.devices[0].macAddress')
  [[ "$mac" =~ ^([[:xdigit:]]{1,2}:){5}[[:xdigit:]]{1,2}$ ]] || return 1
  [[ -f /var/db/dhcpd_leases ]] || return 0
  candidate=$(awk -v target="$mac" -v now="$(date +%s)" '
    function canonical(s, octets, i, result) {
      if (split(tolower(s),octets,":")!=6) return ""
      for (i=1; i<=6; i++)
        result=result (length(octets[i])==1 ? "0" : "") octets[i]
      return result
    }
    /^\{/ { ip=""; device=""; expiry=0 }
    /ip_address=/ { ip=$0; sub(/^.*=/,"",ip) }
    /hw_address=1,/ { device=$0; sub(/^.*,/,"",device) }
    /lease=0x/ { expiry=$0; sub(/^.*=/,"",expiry) }
    /^\}/ && expiry+0>now && ip!="" {
      if (canonical(device)==canonical(target)) matches[ip]=1
      else other[ip]=1
    }
    END { for (ip in matches) if (length(matches)==1 && !(ip in other)) print ip }
  ' /var/db/dhcpd_leases)
  [[ "$candidate" =~ ^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)[0-9.]+$ ]] || return 0
  if /sbin/route -n get "$candidate" 2>/dev/null | grep -Eq 'interface: bridge[0-9]+$'; then
    printf '%s\n' "$candidate"
  fi
}

check_builder() {
  local expected=${2:-stopped}
  vb status "$1" --json | jq -e --arg uuid "$1" --arg name "$builder" --arg base "$base" --arg expected "$expected" '
    .machine | .uuid == $uuid and .name == $name and .baseImage == $base and .state == $expected
  ' >/dev/null || fail "Expected the dedicated disposable VM in state $expected. No disk was reset."
  check_vm "$1"
}

ssh_flags=(-F /dev/null -i "$state/builder_ed25519" -o IdentitiesOnly=yes
  -o IdentityAgent=none -o ForwardAgent=no -o ClearAllForwardings=yes
  -o HostKeyAlias=peat-builder -o "UserKnownHostsFile=\"$state/known_hosts\""
  -o GlobalKnownHostsFile=/dev/null -o StrictHostKeyChecking=yes
  -o ConnectTimeout=5 -o ServerAliveInterval=30 -o ServerAliveCountMax=3)

guest() { ssh "${ssh_flags[@]}" -o BatchMode=yes "$account@$address" "$@"; }

wait_for_guest() {
  local deadline=$((SECONDS + 180))
  while (( SECONDS < deadline )); do
    address=$(guest_address "$1")
    if [[ "$address" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] && guest true 2>/dev/null; then
      return
    fi
    sleep 3
  done
  fail "Could not reach the guest with the pinned SSH identity. Check Remote Login and the VM's DHCP lease."
}
