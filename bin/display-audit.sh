#!/bin/bash
# display-audit.sh - find phantom/virtual displays that WindowServer is compositing
# for hardware that is not attached.  Read-only.
#   bash ~/mac-perf-toolkit/bin/display-audit.sh
set -u
STAMP=$(date +%Y%m%d-%H%M%S)
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
OUT="${UHOME}/Downloads/display-audit-${STAMP}.txt"
exec > >(tee "$OUT") 2>&1
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }
echo "display-audit ${STAMP}"

hr "1. WHAT macOS THINKS IS CONNECTED"
system_profiler SPDisplaysDataType 2>/dev/null

hr "2. DISPLAY OBJECTS IN THE IO REGISTRY"
echo "  IODisplayConnect nodes : $(ioreg -lw0 -r -c IODisplayConnect 2>/dev/null | grep -c '+-o')"
echo "  AppleDisplay nodes     : $(ioreg -lw0 -r -c AppleDisplay 2>/dev/null | grep -c '+-o')"
echo "  Framebuffers           : $(ioreg -lw0 2>/dev/null | grep -ciE 'IOMobileFramebuffer|IOFramebuffer')"
echo
echo "  --- named display devices ---"
ioreg -lw0 2>/dev/null | grep -iE '"DisplayProductName"|"DisplayVendorID"|"IODisplayPrefsKey"' \
  | sed 's/^ *//' | sort -u | head -20

hr "3. WINDOWSERVER'S OWN DISPLAY THREADS (the smoking gun)"
WS=$(pgrep -x WindowServer | head -1)
if [ -n "${WS:-}" ]; then
  echo "  WindowServer pid $WS  cpu $(ps -p "$WS" -o %cpu= | tr -d ' ')%  cputime $(ps -p "$WS" -o time= | tr -d ' ')"
  echo "  --- per-display CoreAnimation threads ---"
  sample "$WS" 1 -file /tmp/ws-$STAMP.txt >/dev/null 2>&1 \
    && grep -oE 'com\.apple\.coreanimation\.(display|frameinfo|cursor)\.[a-z0-9-]+' /tmp/ws-$STAMP.txt \
       | sort -u | sed 's/^/    /'
  N=$(grep -oE 'com\.apple\.coreanimation\.display\.[a-z0-9-]+' /tmp/ws-$STAMP.txt 2>/dev/null | sort -u | wc -l | tr -d ' ')
  echo
  echo "  => WindowServer is driving $N display pipeline(s)."
  echo "     Compare with the physical count in section 1."
fi

hr "4. VIRTUAL-DISPLAY SOURCES INSTALLED ON THIS MAC"
echo "  --- system extensions ---"
systemextensionsctl list 2>/dev/null | grep -viE '^\s*$' | head -25 | sed 's/^/  /'
echo
echo "  --- third-party kexts mentioning display/graphics/video ---"
kmutil showloaded --list-only 2>/dev/null | grep -viE 'com\.apple\.' | grep -iE 'display|graph|video|screen' | sed 's/^/  /' \
  || echo "  none"
echo
echo "  --- known virtual-display apps: installed? running? ---"
for a in AnyDesk "Duet" "Luna Display" "Parallels Desktop" "VMware Fusion" "TeamViewer" \
         "RealVNC" "VNC Viewer" "ThinLinc Client" "Wondershare" "BetterDisplay" \
         "SwitchResX" "DisplayLink Manager" "OBS" "Sidecar"; do
  inst=""; [ -d "/Applications/$a.app" ] && inst="INSTALLED"
  [ -d "$UHOME/Applications/$a.app" ] && inst="INSTALLED(user)"
  run=$(pgrep -if "$a" 2>/dev/null | head -1)
  [ -n "$inst" ] || [ -n "$run" ] && printf "    %-22s %-14s %s\n" "$a" "${inst:-—}" "${run:+RUNNING pid $run}"
done
echo
echo "  --- DisplayLink / virtual framebuffer drivers on disk ---"
ls -1 /Library/Extensions /Library/SystemExtensions 2>/dev/null | grep -iE 'display|dl|virt|screen' | sed 's/^/    /' || echo "    none"

hr "5. AIRPLAY RECEIVER (creates a display context when enabled)"
AP=$(defaults -currentHost read com.apple.controlcenter AirplayRecieverEnabled 2>/dev/null)
echo "  AirPlay Receiver enabled : ${AP:-<unset/default-on>}"
echo "  ControlCenter listeners  :"
lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk '$1 ~ /ControlCe/ {print "    "$1" "$9}' | sort -u
echo "  (the Aug-15 audit found ControlCenter listening on :5000 and :7000 = AirPlay Receiver ON)"

hr "6. VIRTUAL MACHINES / SCREEN SHARING RUNNING NOW"
ps -Aceo pid,%cpu,rss,comm 2>/dev/null \
  | grep -iE 'Virtualization|VirtualMachine|qemu|UTM|Parallels|VBox|vmware|screensharingd|ARDAgent|anydesk|vnc|teamviewer' \
  | awk '{printf "    pid %-7s cpu %5s%%  %7.0fMB  %s\n",$1,$2,$3/1024,$4}' || echo "    none"
echo
echo "  screen sharing / remote desktop daemons:"
launchctl list 2>/dev/null | grep -iE 'screensharing|vnc|ard|anydesk|teamviewer' | sed 's/^/    /' || echo "    none"

hr "7. DISPLAY-RELATED PREFERENCES WITH STALE ENTRIES"
echo "  saved display configurations (one block per remembered monitor arrangement):"
python3 - <<'PY'
import plistlib, os, sys
p = "/Library/Preferences/com.apple.windowserver.displays.plist"
try:
    d = plistlib.load(open(p,'rb'))
    cfgs = d.get("DisplayAnyUserSets", {})
    cfgs = cfgs.get("Configs", cfgs) if isinstance(cfgs, dict) else cfgs
    print("    remembered arrangements: %d" % (len(cfgs) if hasattr(cfgs,'__len__') else 0))
    def walk(o, depth=0):
        if depth > 3: return
        if isinstance(o, list):
            for x in o: walk(x, depth+1)
        elif isinstance(o, dict):
            if "DisplayProductName" in o or "DisplayVendorNumber" in o:
                print("      - %s (vendor %s, product %s)" % (
                    o.get("DisplayProductName","?"), o.get("DisplayVendorNumber","?"),
                    o.get("DisplayProductID","?")))
            for v in o.values(): walk(v, depth+1)
    walk(cfgs)
except Exception as e:
    print("    could not read %s (%s)" % (p, e))
PY

hr "DONE"
echo "report: $OUT"
