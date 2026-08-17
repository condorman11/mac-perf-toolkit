#!/bin/bash
# sleeptest.sh - measure lid-closed drain accurately over a SHORT window.
# Reads raw mAh (AppleRawCurrentCapacity, ~6249 mAh full) instead of whole-percent,
# so a 30-minute test resolves drain that the % gauge cannot show at all.
#
#   bash ~/mac-perf-toolkit/bin/sleeptest.sh start    <- run, THEN close the lid
#   bash ~/mac-perf-toolkit/bin/sleeptest.sh stop     <- run right after you open it
set -u
M="/tmp/sleeptest-marker"
raw(){ ioreg -rn AppleSmartBattery 2>/dev/null | awk -F' = ' '/^ *"AppleRawCurrentCapacity" = [0-9]+$/{print $2;exit}'; }
pct(){ ioreg -rn AppleSmartBattery 2>/dev/null | awk -F' = ' '/^ *"CurrentCapacity" = [0-9]+$/{print $2;exit}'; }
ext(){ ioreg -rn AppleSmartBattery 2>/dev/null | grep -c '"ExternalConnected" = Yes'; }

case "${1:-}" in
start)
  if [ "$(ext)" != "0" ]; then
    echo "!! CHARGER IS CONNECTED. Unplug first - on AC this Mac has sleep=0 and never sleeps."
    exit 1
  fi
  printf '%s %s %s\n' "$(date +%s)" "$(raw)" "$(pct)" > "$M"
  echo "baseline: $(raw) mAh ($(pct)%) at $(date '+%H:%M:%S')"
  echo "pmset marker:"; pmset -g log | grep -E 'Entering Sleep|Wake from' | tail -1
  echo
  echo ">>> NOW CLOSE THE LID. Leave it at least 30 minutes. Then: bash ~/mac-perf-toolkit/bin/sleeptest.sh stop"
  ;;
stop)
  [ -f "$M" ] || { echo "no baseline - run 'start' first"; exit 1; }
  read t0 m0 p0 < "$M"; t1=$(date +%s); m1=$(raw); p1=$(pct)
  t0="$t0" m0="$m0" p0="$p0" t1="$t1" m1="$m1" p1="$p1" python3 -c '
import os
t0,m0,p0,t1,m1,p1 = (int(os.environ[k]) for k in ("t0","m0","p0","t1","m1","p1"))
h  = (t1-t0)/3600.0
dm = m0-m1
FULL = 6249.0
print("  asleep-window : %.1f minutes (%.2f h)" % (h*60, h))
print("  raw capacity  : %d -> %d mAh   (lost %d mAh)" % (m0, m1, dm))
print("  percent gauge : %d%% -> %d%%" % (p0, p1))
if h < 0.02:
    print("  window too short to compute a rate"); raise SystemExit

# The bq40z651 gas gauge RE-ESTIMATES capacity, and sleep triggers it: the pack
# cools, the gauge revises upward. Observed 5365 -> 5432 mAh across a 93-minute
# lid-closed sleep. A negative drain is physically impossible on battery, so the
# mAh method is INVALID across sleep. Fall back to the percent gauge, which only
# ever moves down, and report an upper bound instead of a fake precise number.
if dm <= 0:
    print("  !! GAUGE RECALIBRATED (%+d mAh). Capacity cannot rise on battery -" % (-dm))
    print("     the charge counter re-estimates itself during/after sleep.")
    print("     The mAh method is INVALID across a sleep window.")
    print()
    lost = p0 - p1
    if lost <= 0:
        print("  FALLING BACK TO THE PERCENT GAUGE:")
        print("    %d%% -> %d%% over %.1f min - the gauge did not move at all." % (p0, p1, h*60))
        print("    Drain is therefore UNDER %.2f %%/hr (one gauge step over the window)." % (1.0/h))
        print("    On a healthy machine expect 0.2-0.5 %%/hr, so this is consistent with GOOD.")
    else:
        print("  FALLING BACK TO THE PERCENT GAUGE:")
        print("    %d%% -> %d%% over %.1f min = about %.2f %%/hr (+/- %.2f, 1%% resolution)"
              % (p0, p1, h*60, lost/h, 1.0/h))
    print()
    print("  For lid-closed tests prefer:  bash ~/mac-perf-toolkit/bin/sleep-recent.sh")
    print("  It uses the percent gauge from pmset plus the dark-wake count, which")
    print("  is the right instrument for sleep. Reserve the mAh method (watts.sh)")
    print("  for AWAKE measurement over 10+ minutes, where no recalibration occurs.")
    raise SystemExit

rate_mah = dm/h
rate_pct = rate_mah/FULL*100
print()
print("  DRAIN RATE    : %.1f mAh/hr = %.2f %%/hr" % (rate_mah, rate_pct))
print("  -> %.1f%% over an 8-hour night; full charge lasts ~%.0f h asleep"
      % (rate_pct*8, (100/rate_pct if rate_pct>0.01 else 999)))
print()
g = ("EXCELLENT - nothing to fix" if rate_pct < 0.5 else
     "OK"                          if rate_pct < 1.0 else
     "HIGH - something is waking it" if rate_pct < 2.0 else
     "BAD - it is not really sleeping")
print("  VERDICT: %s      (healthy = 0.2-0.5 %%/hr)" % g)
'
  echo
  echo "  --- what happened during the window ---"
  pmset -g log | grep -E 'Entering Sleep|Wake from|DarkWake' | tail -8 | cut -c1-150 | sed 's/^/  /'
  echo
  DW=$(pmset -g log | grep -c 'DarkWake')
  echo "  (total DarkWakes in log: $DW - compare to the 56 recorded before this test)"
  rm -f "$M"
  ;;
*)
  echo "usage: bash ~/mac-perf-toolkit/bin/sleeptest.sh start | stop" ;;
esac
