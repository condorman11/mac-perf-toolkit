#!/bin/bash
# power-breakdown.sh - split total battery draw into SoC vs display vs radios vs rest.
# "Energy Impact" is a unitless Apple heuristic. This uses real milliwatts.
#   sudo bash ~/mac-perf-toolkit/bin/power-breakdown.sh
set -u
[ "$(id -u)" = "0" ] || { echo "needs sudo (powermetrics)"; exit 1; }
STAMP=$(date +%Y%m%d-%H%M%S)
RUSER="${SUDO_USER:-$(whoami)}"
UHOME=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
[ -d "${UHOME:-}" ] || UHOME="$HOME"
OUT="${UHOME}/Downloads/power-breakdown-${STAMP}.txt"
exec > >(tee "$OUT") 2>&1
hr(){ printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((62-${#1}))))"; }
echo "power-breakdown ${STAMP}"

hr "1. TOTAL DRAW FROM THE BATTERY (6 samples over ~18 s)"
TOT=$(for i in 1 2 3 4 5 6; do
  ioreg -rn AppleSmartBattery 2>/dev/null | awk -F' = ' '
    /^ *"InstantAmperage" = -?[0-9]+$/{a=$2} /^ *"Voltage" = [0-9]+$/{v=$2}
    END{ if(a>9e18) a-=18446744073709551616; if(a<0)a=-a; printf "%.3f\n", a*v/1e6 }'
  sleep 3
done | awk '{s+=$1; n++; printf "  sample %d: %6.2f W\n", n, $1} END{printf "MEAN %.2f\n", s/n}')
echo "$TOT" | grep -v MEAN
TOTAL=$(echo "$TOT" | awk '/MEAN/{print $2}')
echo "  ------------------------------------"
printf "  TOTAL SYSTEM DRAW: %s W\n" "$TOTAL"

hr "2. SoC POWER (CPU + GPU + Neural Engine) - measured, not estimated"
PM=$(powermetrics --samplers cpu_power,gpu_power -n 3 -i 2000 2>/dev/null)
CPU=$(echo "$PM" | awk -F': *' '/^CPU Power/{gsub(/ mW/,"",$2); s+=$2; n++} END{if(n)printf "%.3f", s/n/1000}')
GPU=$(echo "$PM" | awk -F': *' '/^GPU Power/{gsub(/ mW/,"",$2); s+=$2; n++} END{if(n)printf "%.3f", s/n/1000}')
ANE=$(echo "$PM" | awk -F': *' '/^ANE Power/{gsub(/ mW/,"",$2); s+=$2; n++} END{if(n)printf "%.3f", s/n/1000}')
CMB=$(echo "$PM" | awk -F': *' '/^Combined Power/{gsub(/ mW/,"",$2); s+=$2; n++} END{if(n)printf "%.3f", s/n/1000}')
printf "  CPU        : %6.2f W\n" "${CPU:-0}"
printf "  GPU        : %6.2f W\n" "${GPU:-0}"
printf "  Neural Eng : %6.2f W\n" "${ANE:-0}"
printf "  COMBINED   : %6.2f W   <- everything the *software* is costing you\n" "${CMB:-0}"

hr "3. THE RESIDUAL - what is NOT the SoC"
python3 -c "
t=float('${TOTAL:-0}'); c=float('${CMB:-0}')
r=t-c
print('  total %.2f W  -  SoC %.2f W  =  %.2f W  (%.0f%% of your draw)' % (t,c,r,100*r/t if t else 0))
print()
print('  That residual is DISPLAY + Wi-Fi/Bluetooth + SSD + PMU overhead.')
print('  On a 16-inch Liquid Retina XDR the display alone is typically 2-6 W')
print('  depending on brightness - often the single largest consumer once')
print('  the software problems are fixed.')
"

hr "4. DISPLAY BRIGHTNESS (the biggest lever in the residual)"
B=$(ioreg -c AppleARMBacklight -r -d1 2>/dev/null | grep -oE '"brightness"=[0-9]+' | head -1 | cut -d= -f2)
M=$(ioreg -c AppleARMBacklight -r -d1 2>/dev/null | grep -oE '"max"=[0-9]+' | head -1 | cut -d= -f2)
if [ -n "${B:-}" ] && [ -n "${M:-}" ] && [ "${M:-0}" -gt 0 ]; then
  printf "  backlight: %s / %s = %.0f%%\n" "$B" "$M" "$(echo "$B $M" | awk '{print 100*$1/$2}')"
else
  ioreg -c AppleARMBacklight -r -d1 2>/dev/null | grep -iE 'brightness|IODisplayParameters' | head -5 | sed 's/^/  /'
  echo "  (if blank, read it off the brightness keys - each notch is roughly 0.3-0.5 W)"
fi
echo "  auto-brightness: $(defaults -currentHost read com.apple.CoreBrightness 2>/dev/null | head -3 | tr -d '\n' || echo 'n/a')"

hr "5. RADIOS"
echo "  Wi-Fi : $(ifconfig en0 2>/dev/null | awk '/status/{print $2}')  $(system_profiler SPAirPortDataType 2>/dev/null | awk '/Current Network/{getline; print "  SSID:"$0}' | head -1)"
echo "  Bluetooth connected devices:"
system_profiler SPBluetoothDataType 2>/dev/null | awk '/Connected:/{f=1;next} /Not Connected:/{f=0} f && /^ {10}[A-Za-z]/{print "    "$0}' | head -10
echo "  (each connected BT device costs ~0.1-0.3 W; a paired-but-idle mouse is cheap,"
echo "   an active AirPods/headset link is not)"

hr "6. TOP SOFTWARE CONSUMERS RIGHT NOW (energy impact, unitless but ranked)"
powermetrics --samplers tasks --show-process-energy -n 1 -i 3000 2>/dev/null \
  | awk '/Energy Impact/{f=1} f' | head -18 | sed 's/^/  /'

hr "7. DISK + NETWORK ACTIVITY (wakes the SSD and radios)"
powermetrics --samplers disk,network -n 1 -i 3000 2>/dev/null \
  | grep -iE 'read|write|in packets|out packets|bytes' | head -12 | sed 's/^/  /'

hr "VERDICT"
python3 -c "
t=float('${TOTAL:-0}'); c=float('${CMB:-0}'); r=t-c
print('  total %.2f W = SoC %.2f W + everything-else %.2f W' % (t,c,r))
print()
if c > 3:
    print('  SoC is still high. Software is the target - check section 6.')
elif r > 5:
    print('  SoC is low; the DISPLAY dominates. Lower brightness a few notches')
    print('  and re-run - that is now your biggest single lever.')
else:
    print('  Both are reasonable. You are near the floor for this machine with')
    print('  this many apps open. Further gains mean closing apps or dimming.')
"
echo
echo "report: $OUT"
