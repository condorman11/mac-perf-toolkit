#!/usr/bin/env python3
# sleep-drain.py - correct per-sleep-block battery drain from pmset.
# Fixes the bug in sleep-check.sh, which divides total charge lost by total
# elapsed time and so counts AWAKE drain as if the machine were asleep.
#   pmset -g log | python3 ~/mac-perf-toolkit/bin/sleep-drain.py
import sys, re
from datetime import datetime as D
ev = []
for l in sys.stdin:
    m = re.match(r"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)", l)
    if not m: continue
    t = D.strptime(m.group(1), "%Y-%m-%d %H:%M:%S")
    c = re.search(r"Charge:\s*(\d+)%", l)
    kind = ("SLEEP" if "Entering Sleep" in l else "DARK" if "DarkWake" in l
            else "WAKE" if "Wake from" in l else "OTHER")
    ev.append([t, kind, int(c.group(1)) if c else None,
               "BATT" if re.search(r"Using Batt", l, re.I) else "AC"])
def chg_after(i):
    for j in range(i, min(i + 12, len(ev))):
        if ev[j][2] is not None: return ev[j][2]
    return None
rows, i = [], 0
while i < len(ev):
    if ev[i][1] == "SLEEP" and ev[i][2] is not None:
        dark = 0
        for j in range(i + 1, len(ev)):
            if ev[j][1] == "DARK": dark += 1; continue
            if ev[j][1] == "WAKE":
                c2 = chg_after(j); h = (ev[j][0]-ev[i][0]).total_seconds()/3600.0
                if c2 is not None and h > 0.01:
                    rows.append((ev[i][0], ev[j][0], h, ev[i][3], ev[i][2], c2,
                                 (ev[i][2]-c2)/h, dark))
                i = j; break
        else: break
    i += 1
if not rows: print("  no completed sleep->wake pairs found"); sys.exit()
print("  slept          woke      minutes  src    batt      %/hr  dark")
for s,w,h,src,a,b,r,d in rows[-30:]:
    print("  %s -> %s %8.1f  %-5s %3d->%-3d %7.2f %5d"
          % (s.strftime("%m-%d %H:%M"), w.strftime("%H:%M"), h*60, src, a, b, r, d))
L = [x for x in rows if x[3] == "BATT" and x[2] >= 0.5]
print()
if not L:
    lg = max((x[2] for x in rows if x[3] == "BATT"), default=0)*60
    print("  *** NO battery sleep >= 30 min -- lid-closed drain CANNOT be graded yet. ***")
    print("      longest battery sleep in the log: %.1f min" % lg)
else:
    th = sum(x[2] for x in L); td = sum(x[4]-x[5] for x in L)
    print("  BATTERY SLEEPS >= 30 MIN: %.2f h asleep | %.2f %%/hr | %d dark wakes"
          % (th, td/th, sum(x[7] for x in L)))
    print("  -> %.0f%% lost per 8h night   (healthy 0.2-0.5 %%/hr = 2-4%% overnight)" % (td/th*8))
    print("  NOTE: short sleeps bracketed by awake time still over-report. Trust the >=2h rows.")
