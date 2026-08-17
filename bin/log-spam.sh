#!/bin/bash
# log-spam.sh - find what is flooding the unified log.
# A healthy machine logs a few lines per second. Over ~300 lines/sec means a process is
# spamming, logd writes to disk constantly, and /var/db/diagnostics grows without bound.
#   sudo bash ~/mac-perf-toolkit/bin/log-spam.sh
set -u
STAMP=$(date +%Y%m%d-%H%M%S)
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
OUT="${UHOME}/Downloads/log-spam-${STAMP}.txt"
exec > >(tee "$OUT") 2>&1
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }
echo "log-spam ${STAMP}"

hr "1. TOP LOG WRITERS (last 3 min, by process)"
log show --last 3m --style compact 2>/dev/null > /tmp/ls-$STAMP.txt
TOT=$(wc -l < /tmp/ls-$STAMP.txt | tr -d ' ')
echo "  total lines in 3 min: $TOT   (= $((TOT/180)) lines/sec)"
echo
awk '{print $4}' /tmp/ls-$STAMP.txt | sed 's/\[.*//' | sort | uniq -c | sort -rn | head -20 \
  | awk -v t="$TOT" '{printf "  %8d  %5.1f%%  %s\n", $1, 100*$1/t, $2}'

hr "2. THE ACTUAL REPEATED MESSAGES (top offender's content)"
TOP=$(awk '{print $4}' /tmp/ls-$STAMP.txt | sed 's/\[.*//' | sort | uniq -c | sort -rn | head -1 | awk '{print $2}')
echo "  top writer: $TOP"
echo
grep -F "$TOP" /tmp/ls-$STAMP.txt | cut -c60-190 \
  | sed 's/0x[0-9a-f]*/0xADDR/g; s/[0-9]\{4,\}/NNNN/g' \
  | sort | uniq -c | sort -rn | head -12 | sed 's/^/  /'

hr "3. NEXT FOUR OFFENDERS - sample message from each"
for p in $(awk '{print $4}' /tmp/ls-$STAMP.txt | sed 's/\[.*//' | sort | uniq -c | sort -rn | sed -n '2,5p' | awk '{print $2}'); do
  echo "  --- $p"
  grep -F "$p" /tmp/ls-$STAMP.txt | head -2 | cut -c1-170 | sed 's/^/     /'
done

hr "4. DISK COST"
echo "  /var/db/diagnostics : $(du -sh /var/db/diagnostics 2>/dev/null | cut -f1)"
echo "  /var/db/uuidtext    : $(du -sh /var/db/uuidtext 2>/dev/null | cut -f1)"
echo "  (macOS caps and rotates these, but a spammer keeps the SSD writing 24/7)"

hr "5. TIME MACHINE LOCAL SNAPSHOTS"
N=$(tmutil listlocalsnapshots / 2>/dev/null | grep -c 'com.apple.TimeMachine')
echo "  $N local snapshots on /"
echo "  oldest: $(tmutil listlocalsnapshots / 2>/dev/null | grep 'com.apple.TimeMachine' | head -1)"
echo "  thin to the 4 newest with:"
echo "     sudo tmutil thinlocalsnapshots / 999999999999 4"

hr "6. talagentd - YOUR #1 DISK WRITER (2.5 MB/s written, 3.2 MB/s read)"
echo "  talagentd = Transparent App Lifecycle agent. It continuously saves window/app"
echo "  state to ~/Library/Saved Application State/ so apps reopen where you left them."
echo "  It also crashed once today (talagentd_2026-08-15-174448)."
echo
echo "  saved-state size: $(du -sh "$UHOME/Library/Saved Application State" 2>/dev/null | cut -f1)"
echo "  entries:"
du -sh "$UHOME/Library/Saved Application State"/* 2>/dev/null | sort -rh | head -10 | sed 's/^/    /'
echo
echo "  REDUCE IT: System Settings > Desktop & Dock >"
echo "             turn ON 'Close windows when quitting an application'"
echo "  That stops macOS saving/restoring per-app window state, which is what"
echo "  talagentd spends its time writing."

hr "7. FinderSync EXTENSION CHURN"
echo "  io-hunt saw FinderSyncExt at 5 different PIDs inside 8 seconds - respawning."
echo "  These are cloud-storage Finder extensions. Registered ones:"
sudo -u "$RUSER" pluginkit -m -p com.apple.FinderSync -A 2>/dev/null | sed 's/^/    /' | head -15
echo "  disable unused ones: System Settings > General > Login Items & Extensions"
echo "                       > Extensions > Finder extensions"

hr "DONE"
echo "report: $OUT"
