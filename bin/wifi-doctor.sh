#!/bin/bash
# wifi-doctor.sh - diagnose a dead-but-connected Wi-Fi link layer by layer,
# then recover it WITHOUT the sledgehammer of toggling Wi-Fi off/on.
# Built for captive-portal networks (planes, hotels, conferences).
#
#   bash ~/mac-perf-toolkit/bin/wifi-doctor.sh          # diagnose only
#   sudo bash ~/mac-perf-toolkit/bin/wifi-doctor.sh --fix   # escalating repair, least invasive first
set -u
IF="${WIFI_IF:-en0}"
MODE="${1:-diagnose}"
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((58-${#1}))))"; }
ok(){ printf "  [ OK ]  %s\n" "$1"; }
bad(){ printf "  [FAIL]  %s\n" "$1"; }

hr "L1/L2 - RADIO AND ASSOCIATION"
ST=$(ifconfig "$IF" 2>/dev/null | awk '/status:/{print $2}')
SSID=$(networksetup -getairportnetwork "$IF" 2>/dev/null | sed 's/.*: //')
[ "$ST" = "active" ] && ok "link active, SSID: $SSID" || bad "link status: ${ST:-none}"
ipconfig getsummary "$IF" 2>/dev/null | grep -iE 'SSID|BSSID|Security|Channel|RSSI|LinkStatusActive' | sed 's/^/    /'

hr "L3 - ADDRESS, LEASE, ROUTE"
IP=$(ipconfig getifaddr "$IF" 2>/dev/null)
GW=$(route -n get default 2>/dev/null | awk '/gateway:/{print $2}')
[ -n "$IP" ] && ok "IP: $IP" || bad "NO IP ADDRESS - DHCP never completed"
[ -n "$GW" ] && ok "default gateway: $GW" || bad "NO DEFAULT ROUTE"
echo "    lease:"
ipconfig getpacket "$IF" 2>/dev/null | grep -iE 'lease_time|router|domain_name_server|yiaddr' | sed 's/^/      /'
echo "    default route goes via: $(route -n get default 2>/dev/null | awk '/interface:/{print $2}')"

hr "L3 - VPN TUNNEL INTERFERENCE  (your #1 suspect)"
NUT=$(ifconfig -l | tr ' ' '\n' | grep -c '^utun')
UPU=$(ifconfig | grep -A3 '^utun' | grep -c 'inet ')
echo "    utun interfaces: $NUT total, $UPU with an address"
[ "$NUT" -gt 4 ] && bad "$NUT utun interfaces - orphaned tunnels from past reconnects"
for v in PanGPS expressvpnd tailscaled; do
  pgrep -x "$v" >/dev/null 2>&1 && echo "    RUNNING: $v"
done
DEFIF=$(route -n get default 2>/dev/null | awk '/interface:/{print $2}')
case "$DEFIF" in
  utun*) bad "default route points at $DEFIF (a VPN tunnel), NOT $IF" ;;
  "$IF") ok "default route is on $IF" ;;
esac

hr "DNS - THE MOST LIKELY CULPRIT ON YOUR MACHINE"
echo "    resolvers in use:"
scutil --dns 2>/dev/null | awk '/nameserver\[/{print "      "$3}' | sort -u
echo "    search domains:"
scutil --dns 2>/dev/null | awk '/search domain\[/{print "      "$4}' | sort -u | head -5
echo
if [ -n "${GW:-}" ]; then
  ping -c2 -t3 "$GW" >/dev/null 2>&1 && ok "gateway $GW reachable" || bad "gateway $GW NOT reachable"
fi
dig +time=2 +tries=1 +short apple.com @1.1.1.1 >/dev/null 2>&1 \
  && ok "public DNS (1.1.1.1) resolves" || bad "public DNS (1.1.1.1) FAILS - portal not passed, or DNS blocked"
dig +time=2 +tries=1 +short apple.com >/dev/null 2>&1 \
  && ok "system resolver works" || bad "SYSTEM RESOLVER FAILS - corporate DNS unreachable off-VPN"

hr "CAPTIVE PORTAL"
R=$(curl -s -m 6 -o /dev/null -w '%{http_code}' http://captive.apple.com/hotspot-detect.html 2>/dev/null)
B=$(curl -s -m 6 http://captive.apple.com/hotspot-detect.html 2>/dev/null | head -c 80)
echo "    probe HTTP status: ${R:-timeout}"
case "$B" in
  *Success*) ok "portal passed - internet is actually reachable" ;;
  "")        bad "probe timed out - link up but no path out" ;;
  *)         bad "portal INTERCEPTING - you need to re-authenticate"; echo "      got: $B" ;;
esac

hr "TCP STATE (half-open pileup after a flaky link)"
netstat -an -p tcp 2>/dev/null | awk '/^tcp/{s[$NF]++} END{for(k in s) printf "    %6d  %s\n", s[k], k}' | sort -rn

if [ "$MODE" = "--fix" ]; then
  [ "$(id -u)" = "0" ] || { echo; echo "  --fix needs sudo"; exit 1; }
  hr "REPAIR - escalating, least invasive first"
  echo "  step 1: flush DNS cache"
  dscacheutil -flushcache; killall -HUP mDNSResponder 2>/dev/null; sleep 2
  dig +time=2 +tries=1 +short apple.com @1.1.1.1 >/dev/null 2>&1 && { ok "fixed at step 1"; exit 0; }

  echo "  step 2: renew DHCP lease (new IP, new DNS, re-arms portal session)"
  ipconfig set "$IF" DHCP; sleep 5
  dig +time=2 +tries=1 +short apple.com @1.1.1.1 >/dev/null 2>&1 && { ok "fixed at step 2"; exit 0; }

  echo "  step 3: re-associate to the AP without cycling the radio"
  SS=$(networksetup -getairportnetwork "$IF" | sed 's/.*: //')
  networksetup -setairportnetwork "$IF" "$SS" >/dev/null 2>&1; sleep 6
  dig +time=2 +tries=1 +short apple.com @1.1.1.1 >/dev/null 2>&1 && { ok "fixed at step 3"; exit 0; }

  echo "  step 4: radio power cycle (what you do by hand)"
  networksetup -setairportpower "$IF" off; sleep 3; networksetup -setairportpower "$IF" on; sleep 8
  dig +time=2 +tries=1 +short apple.com @1.1.1.1 >/dev/null 2>&1 && { ok "fixed at step 4"; exit 0; }
  bad "still down - the portal session likely needs re-auth in a browser"
fi
