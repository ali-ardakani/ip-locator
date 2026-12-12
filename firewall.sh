#!/bin/bash
# IP Locator firewall helper: blocks outgoing traffic on the Mac's real network
# interfaces with pf, leaving VPN tunnels, the local network, DNS/DHCP and the
# addresses you allow (your VPN servers) open.
#
# The app installs a copy, owned by root, at /Library/PrivilegedHelperTools/iplocator-firewall
# and lets your user run it with sudo without a password (/etc/sudoers.d/iplocator).
#
#   iplocator-firewall block [address...]   block; addresses are IPs or CIDRs to keep open
#   iplocator-firewall unblock
#   iplocator-firewall status               prints "on" or "off"
#   firewall.sh install <user>              (as root) install the helper and the sudoers rule
#   iplocator-firewall uninstall            (as root) unblock and remove both
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

DEST=/Library/PrivilegedHelperTools/iplocator-firewall
SUDOERS=/etc/sudoers.d/iplocator
ANCHOR=com.apple/iplocator
TOKEN=/var/run/iplocator.pftoken
# Local network, link-local, multicast and broadcast: the router, printers and AirDrop keep working.
LOCAL="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 224.0.0.0/4 255.255.255.255 fe80::/10 ff00::/8 fc00::/7"

# Real interfaces: everything except loopback and tunnels (VPN traffic leaves through tunnels).
physical_ifaces() {
  local i
  for i in $(ifconfig -l); do
    case $i in lo*|utun*|ppp*|ipsec*|tun*|tap*|gif*|stf*) ;; *) printf '%s ' "$i" ;; esac
  done
}

ensure_anchor_point() {
  # pf only evaluates our anchor if the main ruleset has the com.apple/* anchor (from /etc/pf.conf).
  pfctl -sr 2>/dev/null | grep -q 'anchor "com.apple/\*"' || pfctl -q -f /etc/pf.conf 2>/dev/null
}

unblock() {
  pfctl -q -a "$ANCHOR" -F all 2>/dev/null
  if [[ -f $TOKEN ]]; then
    pfctl -q -X "$(cat "$TOKEN")" 2>/dev/null
    rm -f "$TOKEN"
  fi
  return 0
}

cmd=${1:-}
[[ $# -gt 0 ]] && shift

case $cmd in
block)
  allow=""
  for a in "$@"; do
    if [[ $a =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}(/[0-9]{1,2})?$ || $a =~ ^[0-9a-fA-F:]*:[0-9a-fA-F:]*(/[0-9]{1,3})?$ ]]; then
      allow+="$a "
    else
      echo "skipping, not an IP address: $a" >&2  # never let a bad entry stop the block
    fi
  done
  ifs=$(physical_ifaces)
  [[ -n $ifs ]] || exit 0
  ensure_anchor_point
  rules=$(cat <<EOF
table <ipl_allow> const { $LOCAL $allow}
pass out quick on { $ifs} proto tcp from any to <ipl_allow> flags any keep state
pass out quick on { $ifs} from any to <ipl_allow> keep state
pass out quick on { $ifs} proto tcp from any to any port 53 flags any keep state
pass out quick on { $ifs} proto udp from any to any port 53 keep state
pass out quick on { $ifs} proto udp from any port 68 to any port 67 keep state
# "return" makes blocked connections fail at once instead of hanging until they time out.
block return out quick on { $ifs} all
EOF
)
  echo "$rules" | pfctl -q -a "$ANCHOR" -f - || exit 1
  if [[ ! -f $TOKEN ]]; then
    tok=$(pfctl -E 2>&1 | awk '/Token/ {print $3}')
    [[ -n $tok ]] && echo "$tok" > "$TOKEN"
  fi
  # Connections opened before the block must not carry on through old pf state.
  pfctl -q -F states 2>/dev/null
  exit 0
  ;;
unblock)
  unblock
  ;;
status)
  if pfctl -a "$ANCHOR" -sr 2>/dev/null | grep -q '^block'; then echo on; else echo off; fi
  ;;
install)
  user=${1:-}
  [[ $(id -u) -eq 0 ]] || { echo "run as root" >&2; exit 1; }
  [[ $user =~ ^[A-Za-z0-9._-]+$ ]] || { echo "bad user name" >&2; exit 2; }
  mkdir -p "$(dirname "$DEST")"
  install -o root -g wheel -m 755 "$0" "$DEST"
  tmp=$(mktemp)
  echo "$user ALL=(root) NOPASSWD: $DEST" > "$tmp"
  visudo -cf "$tmp" >/dev/null || { rm -f "$tmp"; exit 1; }
  install -o root -g wheel -m 440 "$tmp" "$SUDOERS"
  rm -f "$tmp"
  ;;
uninstall)
  [[ $(id -u) -eq 0 ]] || { echo "run as root" >&2; exit 1; }
  unblock
  rm -f "$SUDOERS" "$DEST"
  ;;
*)
  echo "usage: $(basename "$0") block [address...] | unblock | status | install <user> | uninstall" >&2
  exit 2
  ;;
esac
