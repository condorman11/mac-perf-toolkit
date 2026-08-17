#!/bin/bash
# io-fix.sh - apply the safe, reversible fixes for the io-hunt findings.
#   sudo bash ~/mac-perf-toolkit/bin/io-fix.sh            # show what it would do
#   sudo bash ~/mac-perf-toolkit/bin/io-fix.sh --apply
set -u
MODE="${1:-dryrun}"
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
BAK="${UHOME}/Downloads/_io_fix_backup"
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }
run(){ if [ "$MODE" = "--apply" ]; then eval "$1"; else echo "    WOULD RUN: $1"; fi; }

hr "1. talagentd - the 2.5 MB/s writer"
SZ=$(du -sh "$UHOME/Library/Saved Application State" 2>/dev/null | cut -f1)
N=$(ls -1 "$UHOME/Library/Saved Application State" 2>/dev/null | wc -l | tr -d ' ')
echo "    saved state: $SZ across $N app entries"
echo "    current setting NSQuitAlwaysKeepsWindows = $(sudo -u "$RUSER" defaults read -g NSQuitAlwaysKeepsWindows 2>/dev/null || echo '(unset = windows ARE kept)')"
echo "    -> setting it false = 'Close windows when quitting an application' ON"
run "sudo -u '$RUSER' defaults write -g NSQuitAlwaysKeepsWindows -bool false"
if [ "$MODE" = "--apply" ]; then
  mkdir -p "$BAK"
  if [ -d "$UHOME/Library/Saved Application State" ]; then
    mv "$UHOME/Library/Saved Application State" "$BAK/Saved_Application_State" 2>/dev/null \
      && echo "    moved stale saved-state to $BAK/ (apps recreate what they need)"
    sudo -u "$RUSER" mkdir -p "$UHOME/Library/Saved Application State"
  fi
fi
echo "    UNDO: defaults write -g NSQuitAlwaysKeepsWindows -bool true"

hr "2. Time Machine local snapshots"
tmutil listlocalsnapshots / 2>/dev/null | grep 'com.apple.TimeMachine' | sed 's/^/    /'
echo "    -> keep the 4 newest, delete the rest"
run "tmutil thinlocalsnapshots / 999999999999 4"

hr "3. Unified log - 433 lines/sec, /var/db/diagnostics = $(du -sh /var/db/diagnostics 2>/dev/null | cut -f1)"
echo "    NOT auto-fixing this - you must identify the spammer first:"
echo "        sudo bash ~/mac-perf-toolkit/bin/log-spam.sh"
echo "    Once named, the fix is specific to that process (quit it, or fix its config)."
echo "    Do NOT disable unified logging globally - you lose all future diagnostics."

hr "4. FinderSync extensions (5 respawns in 8 s)"
sudo -u "$RUSER" pluginkit -m -p com.apple.FinderSync -A 2>/dev/null | sed 's/^/    /'
echo "    -> disable unused ones in:"
echo "       System Settings > General > Login Items & Extensions > Extensions > Finder"
echo "    (GUI only - pluginkit -e disable does not persist reliably on macOS 26)"

hr "5. Spotlight"
echo "    mds_stores RSS: $(ps -Aceo rss,comm | awk '/mds_stores/{printf "%.0f MB", $1/1024}')"
echo "    still settling after tonight's .DS_Store and file-provider changes."
echo "    Leave it. It finishes on its own."

if [ "$MODE" != "--apply" ]; then
  hr "TO APPLY"
  echo "    sudo bash ~/mac-perf-toolkit/bin/io-fix.sh --apply"
fi
