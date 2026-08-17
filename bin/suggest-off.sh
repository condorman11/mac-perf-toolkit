#!/bin/bash
# suggest-off.sh - turn off Siri Suggestions (the "Proactive" subsystem) that keeps
# suggestd busy. NOT the same thing as Apple Intelligence - that is a separate toggle
# and turning it off does not stop suggestd.
#
#   bash ~/mac-perf-toolkit/bin/suggest-off.sh            # show current state, change nothing
#   bash ~/mac-perf-toolkit/bin/suggest-off.sh --apply    # disable, then restart the daemons
set -u
MODE="${1:-show}"
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((60-${#1}))))"; }

hr "1. WHAT suggestd IS COSTING YOU RIGHT NOW"
P=$(pgrep -x suggestd | head -1)
if [ -n "${P:-}" ]; then
  UP=$(ps -p 1 -o etimes= | tr -d ' ')
  CT=$(ps -p "$P" -o time= | awk -F: '{n=NF;s=$n; if(n>1)s+=$(n-1)*60; if(n>2)s+=$(n-2)*3600; print int(s)}')
  printf "  pid %s   cpu now %s%%   cumulative %s   = %.1f%% of one core since boot\n" \
    "$P" "$(ps -p $P -o %cpu= | tr -d ' ')" "$(ps -p $P -o time= | tr -d ' ')" \
    "$(echo "$CT $UP" | awk '{printf "%.1f", ($2>0)?100*$1/$2:0}')"
else
  echo "  suggestd not running"
fi
echo "  related daemons:"
for d in suggestd duetexpertd coreduetd knowledge-agent parsecd; do
  q=$(pgrep -x "$d" | head -1)
  [ -n "$q" ] && printf "    %-16s pid %-7s cputime %s\n" "$d" "$q" "$(ps -p $q -o time= | tr -d ' ')"
done

hr "2. SPOTLIGHT SEARCH CATEGORIES (Siri Suggestions lives here)"
python3 - <<'PY'
import subprocess, plistlib
raw = subprocess.run(["defaults","export","com.apple.Spotlight","-"],capture_output=True).stdout
try: d = plistlib.loads(raw)
except Exception as e: print("   could not read:", e); raise SystemExit
items = d.get("orderedItems", [])
if not items:
    print("   no orderedItems key (categories may be at defaults)")
for it in items:
    n = it.get("name",""); e = it.get("enabled")
    mark = "  <-- SIRI SUGGESTIONS" if "SUGGESTION" in n.upper() else ""
    print("   %-34s enabled=%s%s" % (n, e, mark))
PY

hr "3. OTHER PROACTIVE SWITCHES"
for k in "com.apple.lookup.shared LookupSuggestionsDisabled" \
         "com.apple.suggestions SuggestionsAppLibraryEnabled" \
         "com.apple.assistant.support 'Siri Data Sharing Opt-In Status'"; do
  dom=${k%% *}; key=${k#* }
  v=$(defaults read "$dom" "$key" 2>/dev/null || echo "(unset)")
  printf "   %-38s %-34s = %s\n" "$dom" "$key" "$v"
done

if [ "$MODE" = "--apply" ]; then
  hr "4. DISABLING"
  python3 - <<'PY'
import subprocess, plistlib
raw = subprocess.run(["defaults","export","com.apple.Spotlight","-"],capture_output=True).stdout
d = plistlib.loads(raw)
n = 0
for it in d.get("orderedItems", []):
    if "SUGGESTION" in it.get("name","").upper() and it.get("enabled"):
        it["enabled"] = False; n += 1
        print("   disabled Spotlight category:", it["name"])
if n:
    subprocess.run(["defaults","import","com.apple.Spotlight","-"], input=plistlib.dumps(d))
else:
    print("   no enabled suggestion category found in Spotlight")
PY
  defaults write com.apple.lookup.shared LookupSuggestionsDisabled -bool true \
    && echo "   LookupSuggestionsDisabled = true"
  echo "   restarting daemons..."
  killall suggestd 2>/dev/null && echo "     suggestd restarted"
  killall Spotlight 2>/dev/null
  killall SystemUIServer 2>/dev/null
  echo
  echo "   NOTE: the GUI toggles below still matter and are NOT settable from here."
  echo "   UNDO: defaults write com.apple.lookup.shared LookupSuggestionsDisabled -bool false"
  echo "         and re-enable the Spotlight category in System Settings."
fi

hr "5. THE GUI TOGGLES THAT ACTUALLY MATTER"
cat <<'N'
   These are not reliably settable from the command line on macOS 26.
   Do them by hand - they are the ones that stop suggestd doing work:

   a) System Settings > Spotlight
        - scroll the "Search Results" category list
        - uncheck "Siri Suggestions"
        - at the bottom, uncheck "Help Apple Improve Search"

   b) System Settings > Apple Intelligence & Siri > Siri Suggestions & Privacy
        - go through the app list and turn OFF "Learn from this App"
          for Mail, Messages, Safari, Calendar, Contacts
        - this is the "found in apps" data mining - dates, contacts and
          events detected inside your mail. It is the heaviest part.

   c) System Settings > Privacy & Security > Location Services
        > System Services (Details...)
        - turn off "Significant Locations" and "Suggestions & Search"

   WHAT YOU LOSE: Spotlight stops offering web/Siri suggestions, no proactive
   app suggestions in the Dock or Notification Centre, no auto-detected events
   or contacts from Mail. Normal file/app search is unaffected.
N

hr "6. VERIFY IT WORKED"
echo "   wait ~30 min of normal use, then:"
echo "     ps -Aceo pid,time,comm | grep -E 'suggestd|duetexpertd|coreduetd'"
echo "   cumulative TIME should barely move. It was 204 minutes in 18.5 h uptime"
echo "   (= 18% of one core, your #1 slow burner)."
