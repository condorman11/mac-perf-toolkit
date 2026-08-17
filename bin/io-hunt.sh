#!/bin/bash
# io-hunt.sh - find WHICH process is doing constant disk writes, and to WHAT path.
#   sudo bash ~/mac-perf-toolkit/bin/io-hunt.sh
set -u
[ "$(id -u)" = "0" ] || { echo "needs sudo"; exit 1; }
STAMP=$(date +%Y%m%d-%H%M%S)
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
OUT="${UHOME}/Downloads/io-hunt-${STAMP}.txt"
exec > >(tee "$OUT") 2>&1
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }
echo "io-hunt ${STAMP}"

hr "1. PER-PROCESS DISK I/O (10 s) - who is writing"
powermetrics --samplers tasks --show-process-io -n 1 -i 10000 2>/dev/null \
  | awk '/Name/{h=1} h' | head -30 | sed 's/^/  /'

hr "2. ACTUAL FILES BEING WRITTEN (8 s of real disk I/O)"
timeout 9 fs_usage -w -f diskio 2>/dev/null \
  | awk '$0 ~ /W/ {print}' | awk '{p=$NF; print p}' \
  | sed "s|$UHOME|~|" | sort | uniq -c | sort -rn | head -25 | sed 's/^/  /'

hr "3. WRITE VOLUME BY PROCESS (8 s, from filesystem calls)"
timeout 9 fs_usage -w -f filesys 2>/dev/null \
  | grep -iE ' write| pwrite| WrData' \
  | awk '{print $NF}' | sort | uniq -c | sort -rn | head -20 | sed 's/^/  /'

hr "4. USUAL SUSPECTS ON THIS MACHINE"
for p in logd sysmond iStatMenusDaemon mds_stores corespotlightd fileproviderd \
         node Granola "Virtualization.VirtualMachine" Codex Claude revisiond biomed; do
  q=$(pgrep -x "$p" 2>/dev/null | head -1)
  [ -n "$q" ] && printf "    %-32s pid %-7s cpu %5s%%  rss %6.0fMB\n" "$p" "$q" \
      "$(ps -p $q -o %cpu= | tr -d ' ')" "$(ps -p $q -o rss= | awk '{print $1/1024}')"
done

hr "5. UNIFIED LOG WRITE RATE (logd is a classic constant writer)"
echo "  /var/db/diagnostics size: $(du -sh /var/db/diagnostics 2>/dev/null | cut -f1)"
echo "  log volume last 5 min   : $(log show --last 5m --style compact 2>/dev/null | wc -l | tr -d ' ') lines"
echo "  (>100k lines in 5 min means something is log-spamming; find it with:"
echo "     log show --last 5m --style compact | awk '{print \$4}' | sort | uniq -c | sort -rn | head)"

hr "6. LOCAL TIME MACHINE SNAPSHOTS (silent background writer)"
tmutil listlocalsnapshots / 2>/dev/null | head -10 | sed 's/^/    /' || echo "    none"
echo "    thin them with: sudo tmutil thinlocalsnapshots / 999999999999 4"

hr "DONE"
echo "report: $OUT"
