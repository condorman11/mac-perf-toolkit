#!/bin/bash
# bt-findmy.sh - why searchpartyd/locationd still spam the log with Find My Mac OFF,
# and whether talagentd's 2.5 MB/s write rate is sustained or was a one-off burst.
#   sudo bash ~/mac-perf-toolkit/bin/bt-findmy.sh
set -u
[ "$(id -u)" = "0" ] || { echo "needs sudo"; exit 1; }
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }

hr "1. talagentd - SUSTAINED write rate (60 s, 6 samples)"
echo "  the io-hunt number was ONE 10 s sample. If tonight's app churn caused a burst,"
echo "  this will be near zero. If it is genuinely constant, it will not."
powermetrics --samplers tasks --show-process-io -n 6 -i 10000 2>/dev/null \
  | awk '/^Name/{hdr=$0} /talagentd/{print} END{}' \
  | awk '{printf "  sample: read %12s  written %12s\n", $(NF-2), $(NF-1)}'
echo "  (blank = talagentd did no I/O in 60 s, i.e. the 2.5 MB/s was a burst)"

hr "2. WHY searchpartyd IS STILL RUNNING WITH FIND MY MAC OFF"
echo "  searchpartyd does FOUR things. Find My Mac is only one of them:"
echo "    a) locating THIS Mac                    <- you turned this off"
echo "    b) tracking YOUR Find My accessories    <- AirPods/Beats all support this"
echo "    c) relaying OTHER people's lost items   <- the crowd-sourced network"
echo "    d) Find My friends / people location"
echo
echo "  daemon state:"
launchctl list 2>/dev/null | grep -i searchparty | sed 's/^/    /'
sudo -u "$RUSER" launchctl list 2>/dev/null | grep -i searchparty | sed 's/^/    user: /'
echo
echo "  beacon/observation store size (grows as it scans):"
du -sh "$UHOME/Library/com.apple.icloud.searchpartyd" 2>/dev/null | sed 's/^/    /'
du -sh "$UHOME/Library/Caches/com.apple.icloud.searchpartyd" 2>/dev/null | sed 's/^/    /'

hr "3. PAIRED BLUETOOTH DEVICES (fixed parser - my earlier count was wrong)"
system_profiler SPBluetoothDataType 2>/dev/null | python3 -c "
import sys,re
t=sys.stdin.read()
print('  Bluetooth power: %s' % ('ON' if re.search(r'State:\s*On',t) else 'off/unknown'))
m=re.search(r'Connected:(.*?)(?=Not Connected:|\Z)', t, re.S)
nm=re.search(r'Not Connected:(.*)', t, re.S)
def devs(block):
    if not block: return []
    return [l.strip().rstrip(':') for l in block.split('\n')
            if re.match(r'^\s{10,12}\S.*:\s*\$', l)]
c, n = devs(m.group(1) if m else ''), devs(nm.group(1) if nm else '')
print('  CONNECTED NOW (%d):' % len(c))
for d in c: print('     *', d)
print('  PAIRED BUT IDLE (%d):' % len(n))
for d in n: print('      ', d)
print()
print('  Every Find My-capable accessory (AirPods, Beats) is scanned for by')
print('  searchpartyd whether connected or not. Stale pairings = permanent scanning.')
"

hr "4. WHAT TO ACTUALLY TURN OFF"
cat <<'N'
    Since Find My Mac is already off, the remaining sources are (b) and (c):

    (c) crowd-sourced relay - System Settings > Privacy & Security >
        Location Services > System Services (Details...) >
        turn OFF "Find My Mac" AND "Significant Locations".
        Also check: Privacy & Security > Location Services - is it on at all?
        If you do not need location on this Mac, turning Location Services
        off entirely stops locationd's half of the spam outright.

    (b) your own accessories - unpair the ones that are not yours or are
        duplicates (System Settings > Bluetooth > hover device > Forget).
        Section 3 lists them.

    LAST RESORT: turn Bluetooth off when you are not using audio. That stops
    all BLE scanning and both processes go quiet immediately - it is the single
    most effective test of whether this is the cause.
N

hr "5. QUICK TEST - is Bluetooth the driver?"
echo "  turn Bluetooth OFF, wait 60 s, then:"
echo "     log show --last 1m --style compact | awk '{print \$4}' | sed 's/\\[.*//' \\"
echo "       | sort | uniq -c | sort -rn | head -5"
echo "  if searchpartyd/locationd drop off the list, Bluetooth scanning is the cause."
