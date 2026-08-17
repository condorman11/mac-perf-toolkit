#!/bin/bash
# mac-hotspot.sh - answer "WHY is that process burning CPU", not just "which one".
# Uses sample(1) to grab real stack traces off the live hot processes.
#   bash ~/mac-perf-toolkit/bin/mac-hotspot.sh            # top 5 CPU consumers
#   sudo bash ~/mac-perf-toolkit/bin/mac-hotspot.sh       # + fs_usage, better sampling
#   bash ~/mac-perf-toolkit/bin/mac-hotspot.sh Finder WindowServer   # specific processes
set -u
STAMP=$(date +%Y%m%d-%H%M%S)
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
OUT="${UHOME}/Downloads/mac-hotspot-${STAMP}.txt"
exec > >(tee "$OUT") 2>&1
SECS="${HOTSPOT_SECS:-5}"

hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }
echo "mac-hotspot ${STAMP}   sampling ${SECS}s per process"
echo "uptime:$(uptime | sed 's/.*up //; s/,  *[0-9]* user.*//')  load:$(sysctl -n vm.loadavg)"

hr "TOP 15 BY INSTANTANEOUS CPU"
ps -Aceo pid,%cpu,%mem,rss,time,comm -r 2>/dev/null | head -16 \
  | awk 'NR==1{print "  "$0;next}{printf "  %-7s %6s%% %5s%% %8.0fMB %-10s %s\n",$1,$2,$3,$4/1024,$5,$6}'

# ---- pick targets -------------------------------------------------------
if [ "$#" -gt 0 ]; then
  TARGETS=""
  for n in "$@"; do
    p=$(pgrep -x "$n" 2>/dev/null | head -1); [ -n "$p" ] && TARGETS="$TARGETS $p"
  done
else
  TARGETS=$(ps -Aceo pid,%cpu,comm -r 2>/dev/null | awk 'NR>1 && $2>3.0 {print $1}' | head -5)
fi
[ -z "${TARGETS// /}" ] && { echo; echo "  nothing above 3% CPU - machine is quiet."; TARGETS=""; }

# ---- sample each --------------------------------------------------------
for pid in $TARGETS; do
  cmd=$(ps -p "$pid" -o comm= 2>/dev/null | sed 's|.*/||'); [ -z "$cmd" ] && continue
  cpu=$(ps -p "$pid" -o %cpu= 2>/dev/null | tr -d ' ')
  hr "WHY IS ${cmd} (pid ${pid}) AT ${cpu}% ?"
  tmp="/tmp/hotspot-${pid}-${STAMP}.txt"
  if ! sample "$pid" "$SECS" -file "$tmp" >/dev/null 2>&1; then
    echo "  sample failed (SIP-protected or exited). Try with sudo."; continue
  fi
  echo "  --- hottest stack frames (leaf, by sample count) ---"
  awk '/Sort by top of stack/{f=1;next} f && /^[[:space:]]*$/{if(n>0)exit} f{n++;print "  "$0}' "$tmp" | head -22
  echo
  echo "  --- heaviest call path ---"
  awk '/^ *Call graph:/{f=1;next} /^ *Binary Images:/{f=0} f' "$tmp" \
    | grep -E '^[[:space:]]+[0-9]+ ' | sort -k1,1nr | head -12 \
    | sed 's/^/  /' | cut -c1-150
  echo
  echo "  [full trace: $tmp]"
done

# ---- the coreaudiod question -------------------------------------------
hr "WHO IS HOLDING AUDIO OPEN (coreaudiod is a common false positive)"
CAD=$(pgrep -x coreaudiod | head -1)
if [ -n "${CAD:-}" ]; then
  echo "  coreaudiod pid $CAD, cpu $(ps -p "$CAD" -o %cpu= | tr -d ' ')%, cputime $(ps -p "$CAD" -o time= | tr -d ' ')"
  echo
  echo "  --- processes with an open CoreAudio connection ---"
  lsof -n 2>/dev/null | grep -iE 'AudioServerPlugIn|CoreAudio|AppleHDA|audio' \
    | awk '{print $1}' | sort | uniq -c | sort -rn | head -15 | sed 's/^/  /'
  echo
  echo "  --- coreaudiod client activity, last 15 min ---"
  log show --last 15m --predicate 'process == "coreaudiod"' --style compact 2>/dev/null \
    | grep -iE 'client|running|start|stop|device' | tail -20 | cut -c1-160 | sed 's/^/  /' \
    || echo "  (log show unavailable)"
else
  echo "  coreaudiod not running"
fi

hr "SLEEP-BLOCKING ASSERTIONS RIGHT NOW"
pmset -g assertions 2>/dev/null | sed -n '/Listed by owning process/,$p' | head -25

hr "APPS WITH ACTIVE MEDIA / MIC / CAMERA"
for p in "QuickTime Player" Music Spotify Podcasts FaceTime \
         zoom.us "Microsoft Teams" Webex "Google Meet" \
         Safari "Google Chrome" firefox Slack Discord OBS; do
  q=$(pgrep -x "$p" 2>/dev/null | head -1)
  [ -n "$q" ] && printf "  running: %-22s pid %-7s cpu %s%%\n" "$p" "$q" "$(ps -p "$q" -o %cpu= | tr -d ' ')"
done

if [ "$(id -u)" = "0" ] && [ -n "${TARGETS// /}" ]; then
  T1=$(echo $TARGETS | awk '{print $1}')
  hr "FILE ACTIVITY OF THE #1 CPU PROCESS (5 s)"
  timeout 6 fs_usage -w -f filesys "$T1" 2>/dev/null | head -40 | cut -c1-170 \
    || echo "  (fs_usage unavailable)"
fi

hr "DONE"
echo "report: $OUT"
[ "$(id -u)" = "0" ] || echo "tip: sudo gets you file-activity tracing and lets sample read protected procs"
