#!/bin/bash
# vpn-cleanup.sh - inventory and disable ExpressVPN's background daemon.
#   sudo bash ~/mac-perf-toolkit/bin/vpn-cleanup.sh            # inventory, changes nothing
#   sudo bash ~/mac-perf-toolkit/bin/vpn-cleanup.sh --disable  # stop it + stop it at boot (REVERSIBLE)
#   sudo bash ~/mac-perf-toolkit/bin/vpn-cleanup.sh --remove   # quarantine files too
set -u
MODE="${1:-inventory}"
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
BAK="${UHOME}/Downloads/_expressvpn_removed"
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }

hr "1. RUNNING PROCESSES"
ps -Ao pid,%cpu,rss,comm= | grep -iE 'expressvpn' | grep -v grep \
  | awk '{printf "    pid %-7s %5s%% %7.0fMB  %s\n",$1,$2,$3/1024,$4}' || echo "    none"

hr "2. LAUNCHD JOBS (this is what respawns it after you quit the app)"
launchctl list 2>/dev/null | grep -i expressvpn | sed 's/^/    user:   /'
launchctl print system 2>/dev/null | grep -oE 'com\.expressvpn[A-Za-z0-9._-]*' | sort -u | sed 's/^/    system: /'
[ -z "$(launchctl list 2>/dev/null | grep -i expressvpn)" ] && echo "    (none in user domain)"

hr "3. PLISTS AND HELPERS ON DISK"
for d in /Library/LaunchDaemons /Library/LaunchAgents "$UHOME/Library/LaunchAgents" /Library/PrivilegedHelperTools; do
  ls -1 "$d" 2>/dev/null | grep -i expressvpn | sed "s|^|    $d/|"
done

hr "4. NETWORK SYSTEM EXTENSION (matters - see note below)"
systemextensionsctl list 2>/dev/null | grep -i expressvpn | sed 's/^/    /' || echo "    none"

hr "5. APP + DATA"
for p in "/Applications/ExpressVPN.app" "$UHOME/Library/Application Support/ExpressVPN" \
         "$UHOME/Library/Preferences/com.expressvpn.ExpressVPN.plist" \
         "$UHOME/Library/Containers/com.expressvpn.ExpressVPN"; do
  [ -e "$p" ] && printf "    %8s  %s\n" "$(du -sh "$p" 2>/dev/null|cut -f1)" "$p"
done

case "$MODE" in
--disable|--remove)
  hr "6. DISABLING"
  UIDR=$(id -u "$RUSER")
  for lbl in $(launchctl print system 2>/dev/null | grep -oE 'com\.expressvpn[A-Za-z0-9._-]*' | sort -u) \
             $(launchctl list 2>/dev/null | grep -i expressvpn | awk '{print $3}'); do
    launchctl bootout "system/$lbl"   2>/dev/null && echo "    booted out system/$lbl"
    launchctl bootout "gui/$UIDR/$lbl" 2>/dev/null && echo "    booted out gui/$UIDR/$lbl"
    launchctl disable "system/$lbl"   2>/dev/null && echo "    disabled  system/$lbl  (survives reboot)"
    launchctl disable "gui/$UIDR/$lbl" 2>/dev/null
  done
  pkill -f -i expressvpn 2>/dev/null && echo "    killed remaining processes"
  echo
  echo "    REVERSIBLE: sudo launchctl enable system/<label>   then reboot"
  ;;
esac

if [ "$MODE" = "--remove" ]; then
  hr "7. QUARANTINING FILES"
  mkdir -p "$BAK"; : > "$BAK/restore.sh"; echo '#!/bin/bash' > "$BAK/restore.sh"
  mv1(){ [ -e "$1" ] || return 0; d="$BAK/$(echo "$1"|tr '/ ' '__')"
         mv "$1" "$d" 2>/dev/null && { echo "    moved $1"; printf 'mv %q %q\n' "$d" "$1" >> "$BAK/restore.sh"; }; }
  for d in /Library/LaunchDaemons /Library/LaunchAgents "$UHOME/Library/LaunchAgents" /Library/PrivilegedHelperTools; do
    for f in "$d"/*expressvpn* "$d"/*ExpressVPN*; do mv1 "$f"; done
  done
  mv1 "$UHOME/Library/Application Support/ExpressVPN"
  mv1 "$UHOME/Library/Preferences/com.expressvpn.ExpressVPN.plist"
  chmod +x "$BAK/restore.sh"; chown -R "$RUSER" "$BAK" 2>/dev/null
  echo "    quarantined to $BAK"
fi

hr "NOTE"
cat <<'N'
    If section 4 shows a NETWORK SYSTEM EXTENSION, do NOT just delete the app.
    Extensions must be deactivated by their owning app or macOS keeps them
    registered. Correct order:
        1. Open ExpressVPN, sign out, quit
        2. Drag /Applications/ExpressVPN.app to the Trash - macOS prompts to
           remove the extension; approve it
        3. Then run this with --remove to sweep leftovers
    If you might use ExpressVPN again, use --disable instead. It stops the
    daemon and stops it at boot, and is undone with `launchctl enable`.
N
