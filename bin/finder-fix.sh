#!/bin/bash
# finder-fix.sh - find and PERMANENTLY stop Finder's recursive folder-sizing loop.
# A reboot or 'killall Finder' only clears the symptom: the cause is a saved view
# setting ("Calculate all sizes") plus per-folder .DS_Store state, both of which
# survive reboots and re-arm the loop the moment Finder relaunches.
#
#   bash ~/mac-perf-toolkit/bin/finder-fix.sh              # diagnose only, changes nothing
#   bash ~/mac-perf-toolkit/bin/finder-fix.sh --apply      # turn it off everywhere, permanently
set -u
MODE="${1:-diagnose}"
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }

hr "1. WHAT FINDER HAS OPEN RIGHT NOW"
osascript -e 'tell application "Finder" to get POSIX path of (target of every window as alias list)' 2>/dev/null \
  | tr ',' '\n' | sed 's/^ */    window: /' || echo "    (no Finder windows, or automation permission denied)"
echo "    Get Info / inspector windows: $(osascript -e 'tell application "Finder" to count (every information window)' 2>/dev/null || echo '?')"
echo
echo "    NOTE: a Get Info window on a big folder recomputes its size CONTINUOUSLY."
echo "          So does any List-view window with 'Calculate all sizes' ticked."

hr "2. THE SAVED SETTING (this is what survives reboots)"
python3 - <<'PY'
import subprocess, plistlib, io
raw = subprocess.run(["defaults","export","com.apple.finder","-"],
                     capture_output=True).stdout
try: d = plistlib.loads(raw)
except Exception as e: print("   could not read prefs:", e); raise SystemExit
hits = []
def walk(o, path=""):
    if isinstance(o, dict):
        for k, v in o.items():
            if k == "calculateAllSizes":
                hits.append((path + "/" + k, v))
            walk(v, path + "/" + k)
    elif isinstance(o, list):
        for i, v in enumerate(o): walk(v, path + "[%d]" % i)
walk(d)
if not hits:
    print("   no 'calculateAllSizes' key found in com.apple.finder")
else:
    for p, v in hits:
        flag = "  <-- ON, THIS IS THE CAUSE" if v else ""
        print("   %-58s = %s%s" % (p, v, flag))
print()
print("   ShowPathbar=%s  ShowStatusBar=%s  FXPreferredViewStyle=%s"
      % (d.get("ShowPathbar"), d.get("ShowStatusBar"), d.get("FXPreferredViewStyle")))
PY

hr "3. FINDER'S CURRENT COST"
F=$(pgrep -x Finder | head -1)
[ -n "${F:-}" ] && echo "   pid $F   cpu $(ps -p $F -o %cpu= | tr -d ' ')%   cputime $(ps -p $F -o time= | tr -d ' ')   rss $(ps -p $F -o rss= | awk '{printf "%.0f MB",$1/1024}')"

hr "4. .DS_Store FILES IN THE HOT FOLDERS (per-folder view state)"
for d in "$HOME/Library/Preferences" "$HOME/Library/Application Support/Claude" "$HOME/Library" "$HOME/Downloads"; do
  f="$d/.DS_Store"
  if [ -f "$f" ]; then
    echo "   $(stat -f '%Sm  %z bytes' -t '%Y-%m-%d %H:%M' "$f")   $f"
  fi
done

if [ "$MODE" = "--apply" ]; then
  hr "5. APPLYING PERMANENT FIX"
  python3 - <<'PY'
import subprocess, plistlib, sys
raw = subprocess.run(["defaults","export","com.apple.finder","-"], capture_output=True).stdout
d = plistlib.loads(raw)
n = [0]
def fix(o):
    if isinstance(o, dict):
        for k, v in list(o.items()):
            if k == "calculateAllSizes" and v:
                o[k] = False; n[0] += 1
            else: fix(v)
    elif isinstance(o, list):
        for v in o: fix(v)
fix(d)
if n[0]:
    subprocess.run(["defaults","import","com.apple.finder","-"],
                   input=plistlib.dumps(d))
    print("   turned OFF calculateAllSizes in %d place(s)" % n[0])
else:
    print("   nothing to change in com.apple.finder")
PY
  # per-folder state lives in .DS_Store; move (not delete) the hot ones
  mkdir -p "$HOME/Downloads/_dsstore_backup"
  for d in "$HOME/Library/Preferences" "$HOME/Library/Application Support/Claude" \
           "$HOME/Library" "$HOME/Downloads" "$HOME/Desktop" "$HOME/Documents"; do
    if [ -f "$d/.DS_Store" ]; then
      mv "$d/.DS_Store" "$HOME/Downloads/_dsstore_backup/$(echo "$d" | tr '/' '_').DS_Store" 2>/dev/null \
        && echo "   moved stale view-state: $d/.DS_Store  -> ~/mac-perf-toolkit/bin/_dsstore_backup/"
    fi
  done
  echo "   closing Finder windows and restarting Finder..."
  osascript -e 'tell application "Finder" to close every window' 2>/dev/null
  killall Finder 2>/dev/null
  # ps %cpu is meaningless for the first seconds of a process's life (tiny elapsed
  # time denominator) AND Finder genuinely rebuilds .DS_Store on first visit. Wait.
  echo "   waiting 60 s for Finder to settle before measuring (early numbers are noise)..."
  sleep 60
  F=$(pgrep -x Finder | head -1)
  [ -n "${F:-}" ] && echo "   Finder pid $F  cpu $(ps -p $F -o %cpu= | tr -d ' ')%  cputime $(ps -p $F -o time= | tr -d ' ')  rss $(ps -p $F -o rss= | awk '{printf "%.0f MB",$1/1024}')"
  echo
  echo "   This now survives reboots. If Finder climbs again, re-run the diagnose mode."
else
  hr "5. TO FIX PERMANENTLY"
  echo "   bash ~/mac-perf-toolkit/bin/finder-fix.sh --apply"
  echo
  echo "   That turns off calculateAllSizes in every saved view setting, moves the"
  echo "   stale .DS_Store view-state out of the hot folders (to ~/mac-perf-toolkit/bin/_dsstore_backup,"
  echo "   nothing is deleted), closes Finder windows, and restarts Finder."
fi
