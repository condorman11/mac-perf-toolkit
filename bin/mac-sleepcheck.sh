#!/bin/bash
# mac-sleepcheck.sh — sleep / lid-closed / battery-drain audit + live resource snapshot
# Session 3 tooling (2026-08-16).  Read-only.  No sudo required (sudo adds powermetrics).
#
#   bash ~/mac-perf-toolkit/bin/mac-sleepcheck.sh
#   sudo bash ~/mac-perf-toolkit/bin/mac-sleepcheck.sh     # adds instantaneous power draw
#
# Writes: ~/mac-perf-toolkit/bin/mac-sleepcheck-<stamp>.txt
#         ~/mac-perf-toolkit/bin/mac-sleepcheck-<stamp>-sleepwake.csv

set -u
STAMP=$(date +%Y%m%d-%H%M%S)
# resolve the INVOKING user's home even under sudo, so output never lands in /var/root
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
OUT="${UHOME}/Downloads/mac-sleepcheck-${STAMP}.txt"
CSV="${UHOME}/Downloads/mac-sleepcheck-${STAMP}-sleepwake.csv"
RAWLOG="/tmp/mac-sleepcheck-pmlog-${STAMP}.txt"

exec > >(tee "$OUT") 2>&1

hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((60-${#1}))))"; }

echo "mac-sleepcheck  ${STAMP}"
echo "host: $(scutil --get LocalHostName 2>/dev/null)  user: $(whoami)"
echo "macOS: $(sw_vers -productVersion) ($(sw_vers -buildVersion))  model: $(sysctl -n hw.model)"
echo "now:  $(date '+%Y-%m-%d %H:%M:%S %z')"
echo "boot: $(date -r $(sysctl -n kern.boottime | sed -n 's/.*{ *sec = \([0-9]*\).*/\1/p') '+%Y-%m-%d %H:%M:%S')"
echo "up:   $(uptime | sed 's/.*up //; s/,  *[0-9]* user.*//')"

# ---------------------------------------------------------------- 1. settings
hr "1. POWER SETTINGS (what the machine is configured to do)"
echo "--- live (current power source) ---"
pmset -g
echo
echo "--- per-source custom settings ---"
pmset -g custom

hr "1b. THE SETTINGS THAT MATTER FOR LID-CLOSED BATTERY DRAIN"
pmset -g custom | awk '
  /^Battery Power:/ {src="BATTERY"; next}
  /^AC Power:/      {src="AC"; next}
  src!="" && NF>=2 {
    k=$1; v=$2
    if (k ~ /^(sleep|standby|standbydelaylow|standbydelayhigh|highstandbythreshold|hibernatemode|tcpkeepalive|powernap|womp|networkoversleep|proximitywake|lidwake|disksleep|displaysleep|ttyskeepawake|acwake)$/)
      printf "  %-8s %-22s %s\n", src, k, v
  }'
cat <<'NOTE'

  Reference values for best lid-closed battery life:
    tcpkeepalive  0   (1 = radios stay alive to hold TCP sockets open = drain)
    powernap      0   (1 = periodic dark wakes to sync mail/photos/backup)
    standby       1   (allow deep hibernate-to-disk state)
    hibernatemode 3   (3 = safe sleep; 25 = full hibernate, slowest wake / least drain)
    womp          0   (wake for network access)
    proximitywake 0   (wake when a nearby Apple device wants Handoff)
    standbydelaylow / standbydelayhigh = seconds before dropping to standby
NOTE

# ---------------------------------------------------------------- 2. assertions
hr "2. SLEEP-BLOCKING ASSERTIONS RIGHT NOW"
echo "(anything holding PreventUserIdleSystemSleep / PreventSystemSleep will stop or"
echo " shorten sleep; NoIdleSleep from an app is the usual culprit)"
echo
pmset -g assertions

# ---------------------------------------------------------------- 3. raw log
pmset -g log > "$RAWLOG" 2>/dev/null
echo
echo "[pmset log captured: $(wc -l < "$RAWLOG" | tr -d ' ') lines -> $RAWLOG]"

# ---------------------------------------------------------------- 4. analysis
hr "3. SLEEP / WAKE HISTORY + BATTERY DRAIN PER SLEEP"
python3 - "$RAWLOG" "$CSV" <<'PY'
import re, sys, csv
from datetime import datetime
from collections import Counter, defaultdict

raw, csvout = sys.argv[1], sys.argv[2]
LINE = re.compile(r'^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) ([+-]\d{4})\s+(\S+)\s+(.*)$')
CHG  = re.compile(r'Using (AC|Batt)\w*\s*\(Charge:\s*(\d+)%\)', re.I)

events = []
for ln in open(raw, errors='replace'):
    m = LINE.match(ln.rstrip('\n'))
    if not m: continue
    ts = datetime.strptime(m.group(1), '%Y-%m-%d %H:%M:%S')
    typ, msg = m.group(3), m.group(4)
    if msg.startswith('Requests'):   # 'Wake Requests'/'Sleep Requests' scheduler noise
        continue
    c = CHG.search(msg)
    events.append({'ts': ts, 'type': typ, 'msg': msg,
                   'src': ('AC' if c.group(1).upper()=='AC' else 'BATT') if c else None,
                   'chg': int(c.group(2)) if c else None})

if not events:
    print("  !! pmset log produced no parseable events.")
    sys.exit(0)

print(f"  log window: {events[0]['ts']}  ->  {events[-1]['ts']}")
print(f"  parsed events: {len(events)}")

# ---- event type census
cens = Counter(e['type'] for e in events)
print("\n  event types:")
for k, v in cens.most_common(12):
    print(f"    {k:<18} {v}")

# ---- sleep/wake pairing
SLEEPT = {'Sleep'}
WAKET  = {'Wake', 'DarkWake'}
rows, open_sleep, darkcount = [], None, 0
for e in events:
    if e['type'] in SLEEPT and 'Entering Sleep' in e['msg']:
        if open_sleep is None:
            open_sleep, darkcount = e, 0
    elif e['type'] in WAKET:
        if open_sleep is None:
            continue
        if e['type'] == 'DarkWake':
            darkcount += 1
            continue                      # dark wake does not end the sleep block
        dur = (e['ts'] - open_sleep['ts']).total_seconds() / 3600.0
        a, b = open_sleep['chg'], e['chg']
        drop = (a - b) if (a is not None and b is not None) else None
        rate = (drop / dur) if (drop is not None and dur > 0.05) else None
        reason = re.sub(r'\s+', ' ', e['msg'])[:80]
        cause  = re.sub(r'\s+', ' ', open_sleep['msg'])[:60]
        rows.append({'sleep': open_sleep['ts'], 'wake': e['ts'], 'hours': dur,
                     'src': open_sleep['src'] or '?', 'chg_in': a, 'chg_out': b,
                     'drop': drop, 'pct_hr': rate, 'darkwakes': darkcount,
                     'sleep_cause': cause, 'wake_reason': reason})
        open_sleep, darkcount = None, 0

if open_sleep is not None:
    print(f"\n  (currently-open sleep block started {open_sleep['ts']} — machine is awake now, "
          f"log may have been trimmed)")

with open(csvout, 'w', newline='') as fh:
    w = csv.DictWriter(fh, fieldnames=list(rows[0].keys()) if rows else
                       ['sleep','wake','hours','src','chg_in','chg_out','drop','pct_hr','darkwakes','sleep_cause','wake_reason'])
    w.writeheader()
    for r in rows: w.writerow(r)

if not rows:
    print("\n  !! no completed sleep->wake pairs in the log window.")
else:
    print(f"\n  {len(rows)} completed sleep -> wake cycles\n")
    hdr = f"  {'slept at':<17}{'woke at':<17}{'hrs':>6}{'src':>6}{'batt':>10}{'%/hr':>8}{'dark':>6}  wake reason"
    print(hdr); print("  " + "-"*(len(hdr)+18))
    for r in rows[-40:]:
        batt = f"{r['chg_in']}->{r['chg_out']}%" if r['drop'] is not None else "   -   "
        rate = f"{r['pct_hr']:.2f}" if r['pct_hr'] is not None else "  -  "
        print(f"  {r['sleep'].strftime('%m-%d %H:%M:%S'):<17}"
              f"{r['wake'].strftime('%m-%d %H:%M:%S'):<17}"
              f"{r['hours']:>6.2f}{r['src']:>6}{batt:>10}{rate:>8}{r['darkwakes']:>6}  "
              f"{r['wake_reason'][:58]}")

    # ---- the headline number: overnight-ish battery sleeps
    longs = [r for r in rows if r['src'] == 'BATT' and r['hours'] >= 1.0 and r['pct_hr'] is not None]
    print("\n  --- BATTERY SLEEPS OF 1 HOUR OR MORE (the ones that matter) ---")
    if not longs:
        print("    none in the log window — machine has not done a long sleep on battery,")
        print("    or it was plugged in every time the lid was closed.")
    else:
        tot_h = sum(r['hours'] for r in longs)
        tot_d = sum(r['drop'] for r in longs)
        for r in longs:
            grade = ("EXCELLENT" if r['pct_hr'] < 0.5 else
                     "OK"        if r['pct_hr'] < 1.0 else
                     "HIGH"      if r['pct_hr'] < 2.0 else "BAD")
            print(f"    {r['sleep'].strftime('%m-%d %H:%M')} -> {r['wake'].strftime('%m-%d %H:%M')}"
                  f"  {r['hours']:5.2f} h   {r['chg_in']}% -> {r['chg_out']}%"
                  f"   {r['pct_hr']:5.2f} %/hr  {r['darkwakes']:>3} dark wakes   {grade}")
        print(f"\n    WEIGHTED AVERAGE: {tot_d/tot_h:.2f} %/hr over {tot_h:.1f} h asleep on battery")
        print(f"    -> about {tot_d/tot_h*8:.0f}% lost over an 8-hour night;"
              f" full charge would last ~{100/(tot_d/tot_h):.0f} h asleep")
        print("       benchmark: a healthy MacBook in standby loses ~0.2-0.5 %/hr (1-4% overnight).")

# ---- wake reason tally
print("\n  --- WHAT IS WAKING IT (all wakes incl. dark) ---")
wr = Counter()
for e in events:
    if e['type'] in ('Wake', 'DarkWake'):
        m = re.search(r'due to ([^\s:]+)', e['msg'])
        wr[(e['type'], m.group(1) if m else 'unknown')] += 1
for (t, r), n in wr.most_common(20):
    print(f"    {n:>5}  {t:<9} {r}")

# ---- dark wake burden
dw = [e for e in events if e['type'] == 'DarkWake']
if dw:
    span = (events[-1]['ts'] - events[0]['ts']).total_seconds()/3600.0
    print(f"\n    {len(dw)} dark wakes over {span:.1f} h = {len(dw)/max(span,0.01):.1f} per hour")
    print("    (dark wakes are the #1 cause of lid-closed battery drain; each one spins up")
    print("     the SoC, radios and sometimes the SSD for a few seconds to minutes)")

# ---- scheduled wake requests: who is asking to be woken
print("\n  --- PROCESSES SCHEDULING WAKEUPS ---")
req = Counter()
for e in events:
    for p in re.findall(r'proc=([A-Za-z0-9_.\-]+)', e['msg']):
        req[p] += 1
if req:
    for p, n in req.most_common(15):
        print(f"    {n:>5}  {p}")
else:
    print("    none recorded")

# ---- assertions seen in the log (who prevented sleep)
print("\n  --- SLEEP-PREVENTING ASSERTIONS SEEN IN THE LOG ---")
asrt = Counter()
for e in events:
    if 'PreventUserIdleSystemSleep' in e['msg'] or 'PreventSystemSleep' in e['msg'] or 'NoIdleSleep' in e['msg']:
        for p in re.findall(r'PID \d+\(([^)]+)\)', e['msg']):
            asrt[p] += 1
if asrt:
    for p, n in asrt.most_common(15):
        print(f"    {n:>5}  {p}")
else:
    print("    none captured in this log window (check section 2 for live assertions)")

# ---- failures
print("\n  --- SLEEP/WAKE FAILURES ---")
fails = [e for e in events if re.search(r'fail|Failure|hung|timeout|Timeout', e['msg'])]
if fails:
    for e in fails[-15:]:
        clean = re.sub(r'[ \t]+', ' ', e['msg'])[:100]
        print("    %s  %-12s %s" % (e['ts'], e['type'], clean))
    print(f"    ({len(fails)} total)")
else:
    print("    none")
PY

# ---------------------------------------------------------------- 5. battery hw
hr "4. BATTERY HEALTH + CHARGER"
system_profiler SPPowerDataType 2>/dev/null | sed -n '1,70p'
echo
echo "--- instantaneous draw (negative amperage = discharging) ---"
ioreg -rn AppleSmartBattery 2>/dev/null | grep -E '"(InstantAmperage|Amperage|Voltage|CurrentCapacity|AppleRawCurrentCapacity|DesignCapacity|CycleCount|Temperature|IsCharging|ExternalConnected|TimeRemaining)"' | sed 's/^ *//'
IA=$(ioreg -rn AppleSmartBattery 2>/dev/null | awk -F' = ' '/^ *"InstantAmperage" = [0-9]+$/{print $2; exit}' | tr -d ' ')
VO=$(ioreg -rn AppleSmartBattery 2>/dev/null | awk -F' = ' '/^ *"Voltage" = [0-9]+$/{print $2; exit}' | tr -d ' ')
if [ -n "${IA:-}" ] && [ -n "${VO:-}" ]; then
  IA="$IA" VO="$VO" python3 -c '
import os
ia = int(os.environ["IA"]); vo = int(os.environ["VO"])
if ia > 2**63: ia -= 2**64
w = abs(ia) * vo / 1e6
where = "draw from battery" if ia < 0 else "into battery / on AC"
print("  => approx %.1f W %s" % (w, where))'
fi

hr "5. THERMAL / POWER THROTTLING"
pmset -g therm 2>/dev/null || echo "  (unavailable)"

# ---------------------------------------------------------------- 6. resources
hr "6. LIVE RESOURCE SNAPSHOT — WHAT IS EATING THE MACHINE NOW"
echo "load:      $(sysctl -n vm.loadavg)"
echo "processes: $(ps ax | wc -l | tr -d ' ')"
echo "threads:   $(ps -M -ax 2>/dev/null | wc -l | tr -d ' ')"
echo
echo "--- memory ---"
sysctl vm.swapusage
vm_stat | head -12
echo
PS=$(sysctl -n hw.pagesize)
vm_stat | awk -v ps="$PS" '
  /Pages free/{f=$3} /Pages active/{a=$3} /Pages inactive/{i=$3}
  /Pages wired down/{w=$4} /Pages occupied by compressor/{c=$5}
  END{gsub(/\./,"",f);gsub(/\./,"",a);gsub(/\./,"",i);gsub(/\./,"",w);gsub(/\./,"",c);
      printf "  free %.2f GB | active %.2f GB | inactive %.2f GB | wired %.2f GB | compressor %.2f GB\n",
      f*ps/1073741824, a*ps/1073741824, i*ps/1073741824, w*ps/1073741824, c*ps/1073741824}'
echo
echo "--- top 25 by CPU (ps: instantaneous, trustworthy) ---"
ps -Aceo pid,%cpu,%mem,rss,etime,comm -r 2>/dev/null | head -26 | awk 'NR==1{print "  "$0; next}{printf "  %-8s %6s %5s %9.0fMB %-12s %s\n",$1,$2,$3,$4/1024,$5,$6}'
echo
echo "--- top 20 by RESIDENT MEMORY ---"
ps -Aceo pid,%cpu,%mem,rss,comm -m 2>/dev/null | head -21 | awk 'NR==1{print "  "$0; next}{printf "  %-8s %6s %5s %9.0fMB  %s\n",$1,$2,$3,$4/1024,$5}'
echo
echo "--- top 20 by CUMULATIVE CPU TIME SINCE BOOT (finds slow burners) ---"
ps -Aceo pid,time,%cpu,comm 2>/dev/null | sort -k2 -r | head -20 | awk '{printf "  %-8s %-12s %6s  %s\n",$1,$2,$3,$4}'
echo
echo "--- mach ports / threads (top 20 by ports — leak detector) ---"
top -l 1 -n 20 -o mem -stats pid,command,mem,ports,threads 2>/dev/null | sed -n '/^PID/,$p' | head -22
echo
echo "--- open file descriptors, top 15 processes ---"
lsof -nP 2>/dev/null | awk '$2 ~ /^[0-9]+$/ {c[$1]++} END {for (p in c) printf "%8d  %s\n", c[p], p}' | sort -rn | head -15
echo
echo "--- established network connections, top 15 processes ---"
lsof -nP -i -sTCP:ESTABLISHED 2>/dev/null | awk '$2 ~ /^[0-9]+$/ {c[$1]++} END {for (p in c) printf "%8d  %s\n", c[p], p}' | sort -rn | head -15
echo
echo "--- TCP connection state census ---"
netstat -an -p tcp 2>/dev/null | awk '/^tcp/{s[$NF]++} END {for (k in s) printf "%8d  %s\n", s[k], k}' | sort -rn
echo
echo "--- crash reports in the last 48h ---"
find "$UHOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports -type f -mtime -2 2>/dev/null \
  | sed 's|.*/||; s|-[0-9]\{4\}-.*||' | sort | uniq -c | sort -rn | head -20

# ---------------------------------------------------------------- 7. powermetrics
if [ "$(id -u)" = "0" ]; then
  hr "7. POWERMETRICS (5 s sample — real wattage + top energy consumers)"
  powermetrics --samplers cpu_power,gpu_power,tasks --show-process-energy \
    -n 1 -i 5000 2>/dev/null | sed -n '1,80p'
else
  hr "7. POWERMETRICS — SKIPPED"
  echo "  re-run with sudo for real wattage and per-process energy impact:"
  echo "    sudo bash ~/mac-perf-toolkit/bin/mac-sleepcheck.sh"
fi

hr "DONE"
echo "report: $OUT"
echo "csv:    $CSV"
