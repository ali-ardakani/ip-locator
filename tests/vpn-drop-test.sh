#!/bin/bash
# Tests the VPN's auto-reconnect: cuts the connected VPN the way a server does (IP Locator did not ask for it),
# then waits for IP Locator to reconnect by itself. Meanwhile it asks a website 5 times a second and counts any
# request that got out over Wi-Fi/Ethernet instead of the tunnel: with IP Guard on, that is a leak.
#
#   tests/vpn-drop-test.sh             cut, wait up to 3 minutes, report
#   tests/vpn-drop-test.sh --wait 600  wait longer (e.g. to watch several retries)
#
# Needs: the VPN connected from IP Locator, and "Reconnect by itself" on in Settings → VPN.
set -uo pipefail

WAIT=180
[[ "${1:-}" == "--wait" && -n "${2:-}" ]] && WAIT=$2

HELPER=""
for h in /Library/PrivilegedHelperTools/iplocator-vpn-root; do
  [[ -x "$h" ]] && HELPER=$h && break
done
VPNLOG=""
for l in "$HOME/Library/Logs/IP Locator - vpn.log"; do
  [[ -f "$l" ]] && VPNLOG=$l && break
done
FIREWALL=/Library/PrivilegedHelperTools/iplocator-firewall

[[ -n "$HELPER" ]] || { echo "No VPN helper installed: connect the VPN from IP Locator once first."; exit 1; }
vpn_up() { pgrep -u root -x openconnect >/dev/null && ifconfig | grep -A3 '^utun' | grep -q 'inet '; }
vpn_up || { echo "The VPN is not connected. Connect it from IP Locator, then run this again."; exit 1; }
firewall() { [[ -x "$FIREWALL" ]] && sudo -n "$FIREWALL" status 2>/dev/null || echo "not installed"; }

# The Mac's own addresses on Wi-Fi/Ethernet: a request answered from one of these did not use the tunnel.
DIRECT=$(ifconfig | awk '/^[a-z0-9]+:/{i=$1} /inet /{ if (i ~ /^en[0-9]+:$/) print $2 }' | tr '\n' ' ')
TMP=$(mktemp -d)
trap 'kill $LOOP 2>/dev/null; rm -rf "$TMP"' EXIT
START_LINE=$(( $(wc -l < "$VPNLOG" 2>/dev/null || echo 0) + 1 ))

echo "VPN: connected · IP Guard firewall: $(firewall) · Wi-Fi/Ethernet address: ${DIRECT:-none}"
echo "Watching traffic, then cutting the VPN…"

( while :; do
    r=$(curl -s -m 2 -o /dev/null -w '%{http_code} %{local_ip}' https://example.com 2>/dev/null)
    echo "$(date +%s) ${r:-000 -}" >> "$TMP/requests"; sleep 0.2
  done ) &
LOOP=$!
sleep 2

T0=$(date +%s)
sudo -n "$HELPER" disconnect >/dev/null 2>&1 || { echo "Could not cut the VPN (the helper refused)."; exit 1; }
DOWN=""; BACK=""; FW_OPENED=""
while (( $(date +%s) - T0 < WAIT )); do
  sleep 1
  now=$(( $(date +%s) - T0 ))
  if [[ -z "$DOWN" ]] && ! vpn_up; then DOWN=$now; echo "  ${now}s  VPN down"; fi
  [[ -n "$DOWN" && "$(firewall)" == "off" ]] && FW_OPENED=yes
  if [[ -n "$DOWN" ]] && vpn_up; then BACK=$now; echo "  ${now}s  VPN back up"; break; fi
done
sleep 3
kill $LOOP 2>/dev/null; wait $LOOP 2>/dev/null

total=$(wc -l < "$TMP/requests" | tr -d ' ')
tunnel=$(awk '$2=="200"' "$TMP/requests" | grep -c -v -E " ($(echo $DIRECT | tr ' ' '|'))$")
leaked=0
for ip in $DIRECT; do leaked=$(( leaked + $(awk -v ip="$ip" '$2=="200" && $3==ip' "$TMP/requests" | wc -l) )); done
failed=$(awk '$2!="200"' "$TMP/requests" | wc -l | tr -d ' ')

echo
echo "Result"
if [[ -n "$BACK" ]]; then echo "  Reconnected by itself after ${BACK}s."
elif [[ -n "$DOWN" ]]; then echo "  NOT reconnected within ${WAIT}s."
else echo "  The VPN did not go down."; fi
if [[ -n "$VPNLOG" ]]; then
  tries=$(tail -n +"$START_LINE" "$VPNLOG" | grep -c 'auto-reconnect: .*try ')
  echo "  Reconnect tries: $tries"
  tail -n +"$START_LINE" "$VPNLOG" | grep -E 'auto-reconnect|vpn-sso:|Configured as' \
    | grep -v -i -E 'cookie|token=|password=' | sed 's/^/    /' | cut -c1-140
fi
echo "  Requests: $total · through the tunnel: $tunnel · failed while down: $failed · leaked over Wi-Fi: $leaked"
echo "  IP Guard firewall: now $(firewall)$([[ -n "$FW_OPENED" ]] && echo ", opened during the test")"
(( leaked == 0 )) || echo "  LEAK: $leaked request(s) got out without the VPN."
[[ -n "$BACK" && $leaked -eq 0 ]]
