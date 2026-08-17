#!/bin/bash
# wd-remove.sh - inventory and remove Western Digital Discovery / Desktop / Drive Utilities.
# Nothing is deleted: everything is MOVED to ~/mac-perf-toolkit/bin/_wd_removed/ with a restore script.
#
#   sudo bash ~/mac-perf-toolkit/bin/wd-remove.sh            # inventory only, changes nothing
#   sudo bash ~/mac-perf-toolkit/bin/wd-remove.sh --remove   # unload, quit, quarantine
set -u
MODE="${1:-inventory}"
STAMP=$(date +%Y%m%d-%H%M%S)
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
BAK="${UHOME}/Downloads/_wd_removed"
OUT="${UHOME}/Downloads/wd-remove-${STAMP}.txt"
exec > >(tee "$OUT") 2>&1
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }

# Exact known WD binaries. NOT a loose "wd" match - that would hit unrelated processes.
WDPROCS="WDDesktop WDDiscovery 'WD Discovery' WDDriveUtilityHelper 'WD Drive Utilities'
         'WD Device Agent' WDSecurity WDBackup wdsync WDQuickView WDDiscoveryHelper
         'WD Discovery Helper' WDDriveUtility"

echo "wd-remove ${STAMP}   mode: ${MODE}   user: ${RUSER}"

hr "1. RUNNING WD PROCESSES (exact-path matched, no loose substrings)"
FOUND_PIDS=""
ps -Ao pid,%cpu,rss,comm= 2>/dev/null | while read -r pid cpu rss cmd; do
  case "$cmd" in
    */WDDesktop*|*/WD\ Discovery*|*/WDDiscovery*|*/WD\ Drive\ Utilities*|\
    */WDDriveUtility*|*/WDSecurity*|*/WDBackup*|*/wdsync*|*/WD\ Device\ Agent*|*/WDQuickView*)
      printf "    pid %-7s %5s%% %7.0fMB  %s\n" "$pid" "$cpu" "$((rss/1024))" "$cmd" ;;
  esac
done
FOUND_PIDS=$(ps -Ao pid,comm= 2>/dev/null | awk '/\/(WDDesktop|WDDiscovery|WDDriveUtility|WDSecurity|WDBackup|wdsync|WDQuickView)|\/WD (Discovery|Drive Utilities|Device Agent)/{print $1}')
[ -z "$FOUND_PIDS" ] && echo "    (none running)"

hr "2. LAUNCHD JOBS"
launchctl list 2>/dev/null | grep -iE 'wdc|westerndigital|wddesktop|wddiscovery|wdsync' | sed 's/^/    /' || echo "    none (user domain)"
echo "    --- system domain ---"
launchctl print system 2>/dev/null | grep -iE 'com\.wdc|westerndigital' | head -20 | sed 's/^/    /' || echo "    none"

hr "3. LAUNCH AGENT / DAEMON PLISTS ON DISK"
for d in /Library/LaunchAgents /Library/LaunchDaemons "$UHOME/Library/LaunchAgents"; do
  ls -1 "$d" 2>/dev/null | grep -iE 'wdc|westerndigital|wddesktop|wddiscovery|wdsync' \
    | sed "s|^|    $d/|"
done
echo "    (nothing listed above = none found)"

hr "4. APP BUNDLES AND SUPPORT FOLDERS"
for p in "/Library/Application Support/WDDesktop.app" \
         "/Applications/WD Discovery.app" \
         "/Applications/WD Drive Utilities.app" \
         "/Applications/WD Security.app" \
         "/Library/Application Support/Western Digital" \
         "$UHOME/Library/Application Support/WD Discovery" \
         "$UHOME/Library/Application Support/Western Digital" \
         "$UHOME/.wdc" \
         "$UHOME/Library/Preferences/com.wdc.WDDiscovery.plist" \
         "$UHOME/Library/Logs/WD Discovery"; do
  [ -e "$p" ] && printf "    %10s  %s\n" "$(du -sh "$p" 2>/dev/null | cut -f1)" "$p"
done
echo "    --- any other com.wdc.* prefs ---"
ls -1 "$UHOME/Library/Preferences/" 2>/dev/null | grep -i '^com\.wdc' | sed "s|^|    $UHOME/Library/Preferences/|"

hr "5. SYSTEM EXTENSIONS / KEXTS"
systemextensionsctl list 2>/dev/null | grep -iE 'wdc|westerndigital' | sed 's/^/    /' || echo "    none"
kmutil showloaded --list-only 2>/dev/null | grep -iE 'wdc|westerndigital' | sed 's/^/    /' || echo "    none loaded"

hr "6. LOGIN ITEMS"
sudo -u "$RUSER" osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null \
  | tr ',' '\n' | grep -i 'wd' | sed 's/^/    /' || echo "    (none, or automation permission denied)"

if [ "$MODE" != "--remove" ]; then
  hr "TO REMOVE"
  echo "    sudo bash ~/mac-perf-toolkit/bin/wd-remove.sh --remove"
  echo
  echo "    Nothing is deleted - everything moves to $BAK"
  echo "    with a restore.sh that puts it all back."
  echo
  echo "    SAFE: your WD drives keep working as normal USB storage."
  echo "    NOT SAFE if you use WD Security hardware password-locking on a drive -"
  echo "    you need WD Security.app to unlock those. Check before removing."
  exit 0
fi

hr "7. REMOVING"
[ "$(id -u)" != "0" ] && { echo "    !! needs sudo"; exit 1; }
mkdir -p "$BAK"
: > "$BAK/restore.sh"; echo '#!/bin/bash' >> "$BAK/restore.sh"
echo "set -u" >> "$BAK/restore.sh"

echo "    --- unloading launchd jobs (by label from the plist filenames) ---"
UID_R=$(id -u "$RUSER")
for f in /Library/LaunchAgents/com.wdc.*.plist /Library/LaunchDaemons/com.wdc.*.plist \
         "$UHOME/Library/LaunchAgents"/com.wdc.*.plist; do
  [ -e "$f" ] || continue
  lbl=$(basename "$f" .plist)
  launchctl bootout "gui/$UID_R/$lbl" 2>/dev/null && echo "      booted out gui/$UID_R/$lbl"
  launchctl bootout "system/$lbl"     2>/dev/null && echo "      booted out system/$lbl"
  launchctl disable "gui/$UID_R/$lbl" 2>/dev/null
done

echo "    --- quitting processes ---"
# NOT pgrep -f: that matches the whole command line and kills unrelated shells that
# merely mention the path. Match the resolved executable path instead.
FOUND_PIDS=$(ps -Ao pid=,comm= 2>/dev/null | awk '
  $0 ~ /\/Applications\/WD Discovery\/|\/WDDesktop\.app\// && $2 !~ /\/(bash|zsh|sh|sudo)$/ {print $1}')
for pid in $FOUND_PIDS; do
  nm=$(ps -p "$pid" -o comm= 2>/dev/null | sed 's|.*/||')
  kill "$pid" 2>/dev/null && echo "      quit $nm (pid $pid)"
done
sleep 2
for pid in $FOUND_PIDS; do kill -9 "$pid" 2>/dev/null; done

echo "    --- quarantining files ---"
move(){
  [ -e "$1" ] || return 0
  d="$BAK/$(echo "$1" | tr '/ ' '__')"
  mv "$1" "$d" 2>/dev/null && {
    echo "      moved $1"
    printf 'mv %q %q\n' "$d" "$1" >> "$BAK/restore.sh"
  }
}
for d in /Library/LaunchAgents /Library/LaunchDaemons "$UHOME/Library/LaunchAgents"; do
  for f in "$d"/*; do
    case "$(basename "$f" 2>/dev/null)" in
      com.wdc.*|*WDDesktop*|*WDDiscovery*|*wdsync*) move "$f" ;;
    esac
  done
done
move "/Library/Application Support/WDDesktop.app"
move "/Applications/WD Discovery"                 # containing FOLDER - the real layout
move "/Applications/WD Discovery.app"             # in case of the flat layout too
move "/Applications/WD Drive Utilities.app"
move "/Library/Application Support/Western Digital"
move "$UHOME/Library/Application Support/WD Discovery"
move "$UHOME/Library/Application Support/Western Digital"
move "$UHOME/Library/Logs/WD Discovery"
move "$UHOME/.wdc"                                # 1.5 GB of app data/cache
for f in "$UHOME/Library/Preferences/"com.wdc.*; do move "$f"; done

chmod +x "$BAK/restore.sh"
chown -R "$RUSER" "$BAK" 2>/dev/null

hr "DONE"
echo "    quarantined to: $BAK"
echo "    undo with:      sudo bash $BAK/restore.sh   (then reboot)"
echo "    NOTE: WD Security.app was left alone - it is needed to unlock"
echo "          hardware-encrypted WD drives. Remove manually if unused."
echo "    report: $OUT"
