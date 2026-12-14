#!/bin/bash
# IP Locator firewall helper: blocks outgoing traffic on the Mac's real network
# interfaces with pf, leaving VPN tunnels, the local network, DNS/DHCP and the
# addresses you allow (your VPN servers) open.
#
# The app installs a copy, owned by root, at /Library/PrivilegedHelperTools/iplocator-firewall
# and lets your user run it with sudo without a password (/etc/sudoers.d/iplocator).
#
#   iplocator-firewall block [--drop] [address...]   block; addresses are IPs or CIDRs to keep open;
#                                           --drop: new TCP connections wait instead of failing at once
#   iplocator-firewall unblock
#   iplocator-firewall status               prints "on" or "off"
#   iplocator-firewall allow address...     open addresses in the running block at once
#   iplocator-firewall connections PID...   the processes' internet connections (lsof -F n), to learn VPN servers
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

ip_ok() {  # an IPv4 or IPv6 address or CIDR, nothing else
  [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}(/[0-9]{1,2})?$ || $1 =~ ^[0-9a-fA-F:]*:[0-9a-fA-F:]*(/[0-9]{1,3})?$ ]]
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
  # --drop (while a VPN app runs): a VPN connecting to a server not yet known keeps trying (SYN sent) instead of
  # being refused at once, so the app sees where it goes and opens it; the next try gets through.
  drop=""
  if [[ ${1:-} == --drop ]]; then drop=1; shift; fi
  allow=""
  for a in "$@"; do
    if ip_ok "$a"; then
      allow+="$a "
    else
      echo "skipping, not an IP address: $a" >&2  # never let a bad entry stop the block
    fi
  done
  ifs=$(physical_ifaces)
  [[ -n $ifs ]] || exit 0
  ensure_anchor_point
  droptcp=""
  [[ -n $drop ]] && droptcp="block drop out quick on { $ifs} proto tcp all"
  rules=$(cat <<EOF
table <ipl_allow> { $LOCAL $allow}
pass out quick on { $ifs} proto tcp from any to <ipl_allow> flags any keep state
pass out quick on { $ifs} from any to <ipl_allow> keep state
pass out quick on { $ifs} proto tcp from any to any port 53 flags any keep state
pass out quick on { $ifs} proto udp from any to any port 53 keep state
pass out quick on { $ifs} proto udp from any port 68 to any port 67 keep state
$droptcp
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
allow)
  # Opens addresses in the running block at once (a VPN server just learned): no rule reload, no state flush.
  add=()
  for a in "$@"; do
    if ip_ok "$a"; then add+=("$a"); else echo "skipping, not an IP address: $a" >&2; fi
  done
  [[ ${#add[@]} -gt 0 ]] || exit 0
  pfctl -a "$ANCHOR" -sr 2>/dev/null | grep -q '^block' || exit 0  # not blocking: nothing to open
  pfctl -q -a "$ANCHOR" -t ipl_allow -T add "${add[@]}"
  ;;
connections)
  # Only process ids; lsof as root also sees VPN programs that run as root (system extensions, TUN-mode cores).
  pids=""
  for p in "$@"; do
    [[ $p =~ ^[0-9]{1,7}$ ]] || { echo "not a process id: $p" >&2; exit 2; }
    pids+="${pids:+,}$p"
  done
  [[ -n $pids ]] && lsof -nP -i -a -p "$pids" -F n 2>/dev/null
  exit 0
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
  echo "usage: $(basename "$0") block [--drop] [address...] | unblock | allow address... | status | connections PID... | install <user> | uninstall" >&2
  exit 2
  ;;
esac
