#!/bin/bash
# watts.sh v3 - battery draw, measured over a window long enough to be true.
#
# Why v1 and v2 both failed:
#   v1: InstantAmperage is a gas-gauge register that refreshes every ~10-30 s.
#       Sampling every 2 s re-read the same latched value. Five identical numbers.
#   v2: AppleRawCurrentCapacity ALSO updates in steps, not continuously. Over 90 s
#       one run caught 1 mAh and the next caught 26 mAh - 0.46 W vs 11.93 W, same
#       machine, same brightness, back to back. The window was far too short.
#
# v3 does both over a long window and reports them together. They should agree.
# If they don't, the window is still too short - increase it.
#
#   bash ~/mac-perf-toolkit/bin/watts.sh          # 600 s (10 min) - the minimum for a real number
#   bash ~/mac-perf-toolkit/bin/watts.sh 1800     # 30 min, tighter
#
# Run it while you are NOT running other diagnostics. powermetrics and fs_usage
# cost real watts and will inflate the reading.
set -u
SECS="${1:-600}"
python3 - "$SECS" <<'PY'
import subprocess, re, time, sys, statistics
SECS = int(sys.argv[1])

def snap():
    o = subprocess.run(['ioreg','-rn','AppleSmartBattery'],capture_output=True,text=True).stdout
    def f(k, signed=False):
        m = re.search(r'"'+k+r'" = (-?[0-9]+)\s*$', o, re.M)
        if not m: return None
        v = int(m.group(1))
        if signed and v > 2**63: v -= 2**64
        return v
    return {'mah': f('AppleRawCurrentCapacity'), 'mv': f('Voltage'),
            'ia': f('InstantAmperage', True), 'pct': f('CurrentCapacity'),
            'ac': '"ExternalConnected" = Yes' in o, 't': time.time()}

a = snap()
if a['ac']: print("  !! ON AC - measures charging, not drain. Unplug."); sys.exit(1)
if a['mah'] is None: print("  !! cannot read battery"); sys.exit(1)

mins = SECS/60
print("  start : %d mAh (%d%%)   window: %.0f min" % (a['mah'], a['pct'], mins))
print("  sampling... (leave the machine alone; do not run other diagnostics)")

samples, t0, nextprint = [], time.time(), 60
while time.time() - t0 < SECS:
    time.sleep(10)
    s = snap()
    if s['ia'] is not None:
        samples.append(abs(s['ia']) * s['mv'] / 1e6)
    el = time.time() - t0
    if el >= nextprint:
        cur = snap()
        print("    %3.0f min: %d mAh used so far" % (el/60, a['mah'] - cur['mah']))
        nextprint += 60

b = snap()
hrs   = (b['t'] - a['t'])/3600.0
dmah  = a['mah'] - b['mah']
volts = (a['mv'] + b['mv'])/2000.0
res   = (1/hrs)*volts/1000

print()
print("  end   : %d mAh (%d%%)" % (b['mah'], b['pct']))
print()
if dmah > 0:
    w_cap = (dmah/hrs)*volts/1000
    print("  METHOD A - charge counter : %6.2f W   (%d mAh over %.1f min, +/- %.2f W)"
          % (w_cap, dmah, mins, res))
else:
    w_cap = None
    print("  METHOD A - charge counter : no change; window still too short")

if samples:
    w_ia = statistics.mean(samples)
    print("  METHOD B - amperage mean  : %6.2f W   (%d samples, median %.2f, range %.1f-%.1f)"
          % (w_ia, len(samples), statistics.median(samples), min(samples), max(samples)))
else:
    w_ia = None

print()
if w_cap and w_ia:
    d = abs(w_cap - w_ia)
    if d < max(res, 0.5):
        print("  ==> AGREEMENT: ~%.1f W is your real draw." % ((w_cap+w_ia)/2))
    else:
        print("  ==> METHODS DISAGREE by %.1f W. Run again with a longer window:" % d)
        print("      bash ~/mac-perf-toolkit/bin/watts.sh %d" % (SECS*3))
PY
ioreg -c AppleARMBacklight -r -d1 2>/dev/null | grep -o 'IODisplayParameters.*' | head -1 | python3 -c "
import sys,re
t=sys.stdin.read()
def g(n,k):
    m=re.search(r'\"'+n+r'\"=\{[^}]*\"'+k+r'\"=([0-9]+)',t); return int(m.group(1)) if m else None
b,bm,n=g('brightness','value'),g('brightness','max'),g('BrightnessMilliNits','value')
if b and bm: print('  brightness: %.0f%%  (%.0f nits)' % (100*b/bm, n/1000 if n else 0))
" 2>/dev/null
