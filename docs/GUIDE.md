# GUIDE — every script in detail

Companion docs: **[SAMPLE-REPORT.md](SAMPLE-REPORT.md)** (annotated real output),
**[METHOD.md](METHOD.md)** (how to find a root cause),
**[GOTCHAS.md](GOTCHAS.md)** (measurement traps), **[CASE-STUDY.md](CASE-STUDY.md)**
(a worked investigation).

Written against macOS 26 on Apple Silicon. Scripts assume they live in
`~/mac-perf-toolkit/bin/`.

---

# PART 1 — START HERE: WHICH TOOL FOR WHICH SYMPTOM

| Symptom | Run this | Time |
|---|---|---|
| "Battery drains overnight with lid closed" | `sleep-recent.sh` | 5 s |
| "How long should my battery last?" | `watts.sh` then the runtime table in Part 6 | 10 min |
| "Something is eating CPU but I don't know what" | `mac-hotspot.sh` | 60 s |
| "Process X is at 90% — **why**?" | `mac-hotspot.sh X` | 30 s |
| "Machine is hot / fans are on" | `mac-hotspot.sh` then `power-breakdown.sh` | 3 min |
| "Disk is writing constantly" | `io-hunt.sh` | 40 s |
| "Logs / diagnostics folder is huge" | `log-spam.sh` | 60 s |
| "Wi-Fi says connected but nothing works" | `wifi-doctor.sh` | 15 s |
| "Full health check, don't know where to start" | `mac-sleepcheck.sh` (sudo) | 90 s |
| "Deep one-time inventory" | `mac-sleepcheck.sh` (sudo) | 5 min |
| "Watch it over hours/days" | `mac-watch2.sh` then `mac-leakcheck.py` | 24 h |
| "Where is my network traffic going?" | `mac-netaudit.sh` (sudo) | 2 min |

**Golden rule:** run the *diagnostic* first, read it, then run the *fix*. Every fix script
defaults to dry-run or inventory mode and requires an explicit `--apply` / `--remove`.

---

# PART 2 — SCRIPT REFERENCE

## 2.1 Sleep & battery

### `mac-sleepcheck.sh` — the main health report
```bash
bash ~/mac-perf-toolkit/bin/mac-sleepcheck.sh          # no sudo: everything except wattage
sudo bash ~/mac-perf-toolkit/bin/mac-sleepcheck.sh     # adds powermetrics + per-process energy
```
**What:** Seven sections — power settings (battery vs AC side by side), live sleep-blocking
assertions, full sleep/wake history with per-block battery drain, battery hardware and
charger, thermal state, live resource snapshot (CPU / RSS / cumulative CPU / mach ports /
file descriptors / TCP states / 48 h crashes), and powermetrics energy ranking.

**Why:** It is the only script that parses `pmset -g log` into real sleep→wake pairs with
drain arithmetic. Everything else in the kit has zero `pmset` coverage.

**Outputs:** `mac-sleepcheck-<stamp>.txt` and `-sleepwake.csv` in `~/Downloads`.
Also leaves the raw power log at `/tmp/mac-sleepcheck-pmlog-<stamp>.txt` — **copy that to
`~/Downloads` if you want someone to analyse it**, it is the richest artifact available.

**Read first:** section 3's "BATTERY SLEEPS OF 1 HOUR OR MORE" and the wattage line in
section 4. Healthy is **0.2–0.5 %/hr**.

---

### `sleep-recent.sh` — "how did last night go?"
```bash
bash ~/mac-perf-toolkit/bin/sleep-recent.sh          # last 12 h
bash ~/mac-perf-toolkit/bin/sleep-recent.sh 48       # last 48 h
```
**What:** Every sleep cycle in the window — duration, power source, battery in/out, %/hr,
dark-wake count, **what woke it**, and a per-cause breakdown of the dark wakes. Grades the
battery sleeps of 30+ minutes.

**Why:** This is the morning-after check. One command answers "did anything keep it awake
or wake it up." Needs `sleep-recent-parse.py` alongside it.

**If it says NO SLEEP CYCLES:** the lid genuinely hasn't been closed in that window.

---

### `watts.sh` — real battery draw
```bash
bash ~/mac-perf-toolkit/bin/watts.sh          # 10 min window (minimum for a true number)
bash ~/mac-perf-toolkit/bin/watts.sh 1800     # 30 min, tighter
```
**What:** Measures draw two independent ways — charge-counter delta (mAh over elapsed
hours) and the mean of ~60 `InstantAmperage` samples — and tells you if they disagree.

**Why it exists in this form:** two earlier versions were wrong. See Part 5.2. **Do not
trust any single instantaneous battery reading on macOS.**

**Run it while doing nothing else.** `powermetrics` and `fs_usage` cost real watts.

---

### `sleeptest.sh` — short lid-closed test with fine resolution
```bash
bash ~/mac-perf-toolkit/bin/sleeptest.sh start    # then close the lid, ≥30 min
bash ~/mac-perf-toolkit/bin/sleeptest.sh stop
```
**What:** Reads `AppleRawCurrentCapacity` in **mAh** (~6249 full) instead of whole percent
— roughly 60× finer — so a 30-minute test resolves drain the % gauge cannot show at all.
Refuses to run if you are on AC.

**Why:** the percent gauge moves in 1% steps. At a healthy 0.3 %/hr you lose 0.05% in ten
minutes: invisible. mAh makes short *awake* tests meaningful.

> **LIMITATION — read this.** The mAh method is **invalid across a sleep window.** The
> bq40z651 gauge re-estimates capacity, and sleep triggers it: the pack cools and the
> reading revises *upward*. A real 93-minute lid-closed test went **5365 → 5432 mAh** —
> apparently gaining 67 mAh on battery, which is impossible. The script now detects a
> negative drain, refuses to grade, and falls back to the percent gauge.
> **For lid-closed tests use `sleep-recent.sh` instead** — percent gauge plus dark-wake
> count is the right instrument. Reserve mAh (`watts.sh`) for **awake** measurement over
> 10+ minutes, where no recalibration occurs.

---

### `sleep-drain.py` — standalone drain analyser
```bash
pmset -g log | python3 ~/mac-perf-toolkit/bin/sleep-drain.py
```
**What:** Pairs Sleep→Wake, ignores DarkWake as a block terminator, prints %/hr per cycle
and a weighted average for battery sleeps ≥30 min.

**Why:** No sudo, no temp files, works on a log piped from anywhere.

---

## 2.2 CPU & process attribution

### `mac-hotspot.sh` — **the most valuable tool in the kit**
```bash
sudo bash ~/mac-perf-toolkit/bin/mac-hotspot.sh                        # top 5 CPU consumers
sudo bash ~/mac-perf-toolkit/bin/mac-hotspot.sh Finder WindowServer    # named processes
```
**What:** Runs `sample(1)` against every process above 3% CPU and prints the hottest leaf
stack frames plus the heaviest call path. Also chases audio-holding processes, live sleep
assertions, and (with sudo) `fs_usage` on the #1 consumer.

**Why:** Every other tool tells you *which* process is hot. This tells you **why**. On this
machine it is what actually cracked all three major findings:

| Process | What `sample` revealed |
|---|---|
| Finder | 3× `TInfoExtractorThread` + hundreds of `getattrlist`/`fsgetpath` per ms on one path → recursive folder sizing |
| fileproviderd | Dispatch queue literally named `com.microsoft.OneDrive.FileProvider/O{6}e: database` hitting `sqlite3_step` → OneDrive |
| WindowServer | CoreAnimation threads `display.external-0/1/2` → phantom displays |

**Always run with sudo** — without it, `sample` cannot read WindowServer and silently
reports nothing.

---

### `power-breakdown.sh` — SoC vs display vs radios
```bash
sudo bash ~/mac-perf-toolkit/bin/power-breakdown.sh
```
**What:** Total draw minus SoC power (CPU+GPU+Neural Engine from `powermetrics`) = the
residual: display, Wi-Fi/Bluetooth, SSD, PMU. Also reads backlight brightness in nits and
LED drive current.

**Why:** "Energy Impact" is a unitless Apple heuristic that only covers software. It cannot
see your display. Once your SoC is under ~1 W, **the display is your battery life** and no
amount of process-killing changes that.

---

## 2.3 Disk, log and I/O

### `io-hunt.sh` — who is writing to disk
```bash
sudo bash ~/mac-perf-toolkit/bin/io-hunt.sh
```
**What:** Three complementary views — `powermetrics --show-process-io` (who, in bytes),
`fs_usage -f diskio` (which file paths), `fs_usage -f filesys` (buffered writes). Plus
unified-log write rate, local Time Machine snapshots, and the usual suspects.

**Why:** No single macOS tool answers "what is writing to my SSD."

---

### `log-spam.sh` — what is flooding the unified log
```bash
sudo bash ~/mac-perf-toolkit/bin/log-spam.sh
```
**What:** Ranks log writers over 3 minutes, then shows the *actual repeated messages* from
the top offender with addresses and numbers normalised so duplicates collapse. Reports
`/var/db/diagnostics` size and snapshot count.

**Threshold:** over ~100k lines in 5 minutes means you have a spammer. This machine was at
**130,020 lines / 5 min = 433 lines/second** and a 2.2 GB diagnostics store.

---

### `io-fix.sh` — apply the safe I/O fixes
```bash
sudo bash ~/mac-perf-toolkit/bin/io-fix.sh            # dry run
sudo bash ~/mac-perf-toolkit/bin/io-fix.sh --apply
```
Sets `NSQuitAlwaysKeepsWindows` false (stops `talagentd` saving window state), moves stale
saved state aside, thins Time Machine local snapshots to 4. All reversible.

---

## 2.4 Targeted fixes

### `finder-fix.sh` — the recursive folder-sizing loop
```bash
bash ~/mac-perf-toolkit/bin/finder-fix.sh            # diagnose
bash ~/mac-perf-toolkit/bin/finder-fix.sh --apply    # permanent fix
```
**What:** Finds every place `calculateAllSizes` is true in Finder's prefs, turns them all
off, moves stale `.DS_Store` view state out of six hot folders (to
`~/Downloads/_dsstore_backup`), closes windows and restarts Finder.

**Why it matters:** this is a **saved setting**, not stale state. A reboot does not fix it —
Finder re-arms the loop at every launch. On this machine `calculateAllSizes` was true in
**10 places** including `StandardViewSettings`, the template every folder inherits, with
`FXPreferredViewStyle=Nlsv` (List view default). Result: **475 energy impact, the single
largest consumer on the machine**, and it had recurred three times across reboots.

**After:** 15.6% CPU → 0.1%. **Trade-off:** folder sizes show as `--` in List view.

---

### `wd-remove.sh` — Western Digital software
```bash
sudo bash ~/mac-perf-toolkit/bin/wd-remove.sh            # inventory
sudo bash ~/mac-perf-toolkit/bin/wd-remove.sh --remove   # quarantine
```
Boots out and **disables** the LaunchAgents (the step `killall` cannot do), quits the
processes, moves everything to `~/Downloads/_wd_removed/` with a generated `restore.sh`.

**Why this mattered here:** WD ships `/Library/Application Support/WDDesktop.app/Contents/Resources/kdd`,
a binary that calls the deprecated `mach_msg_trap()` — **forbidden on Apple Silicon**. It
crash-looped **27 times in a 90-second burst on every boot** until launchd throttled it.
Removing WD also dropped WindowServer from 42.7% → 2.7% CPU.

---

### `vpn-cleanup.sh` — ExpressVPN daemon
```bash
sudo bash ~/mac-perf-toolkit/bin/vpn-cleanup.sh            # inventory
sudo bash ~/mac-perf-toolkit/bin/vpn-cleanup.sh --disable  # reversible
sudo bash ~/mac-perf-toolkit/bin/vpn-cleanup.sh --remove   # quarantine files
```
**Check section 4 first.** If a **network system extension** is registered, deleting the app
leaves it loaded and inspecting traffic forever. Correct order: sign out in the app → quit →
drag to Trash → approve the extension-removal prompt → then `--remove` for leftovers.

`bootout` stops it now; **`disable` is what makes it stick across reboots.**

---

### `suggest-off.sh` — Siri Suggestions / Proactive
```bash
bash ~/mac-perf-toolkit/bin/suggest-off.sh            # show
bash ~/mac-perf-toolkit/bin/suggest-off.sh --apply
```
**Critical distinction:** `suggestd` / `duetexpertd` / `coreduetd` are **Proactive** (2015),
not **Apple Intelligence** (2024). Turning Apple Intelligence off does **not** stop them.
Controls are System Settings → **Spotlight** → Siri Suggestions, and → **Apple Intelligence
& Siri → Siri Suggestions & Privacy → "Learn from this App"** per app.

`suggestd` was **204 minutes of CPU in 18.5 h uptime — 18% of a core**, the #1 slow burner.

---

### `display-audit.sh` — phantom displays
```bash
sudo bash ~/mac-perf-toolkit/bin/display-audit.sh    # SUDO IS MANDATORY
```
Counts physical displays vs WindowServer's CoreAnimation pipelines, lists system extensions
and virtual-display drivers, checks AirPlay Receiver and remembered arrangements.

**Known bug:** its `pgrep -if "Duet"` matches **`coreduetd`** and reports "Duet Display
installed and running" falsely. Ignore section 4's app list; verify by exact process name.

---

### `bt-findmy.sh` — Bluetooth / Find My / talagentd
```bash
sudo bash ~/mac-perf-toolkit/bin/bt-findmy.sh
```
Measures `talagentd`'s **sustained** I/O over 60 s (vs one misleading sample), explains why
`searchpartyd` runs even with Find My Mac off, and lists paired Bluetooth devices.

**Known bug:** the connected/idle split is wrong (prints the same list twice). The *count*
is correct. This machine had **18 paired devices**, many stale — that is what drives
`searchpartyd` + `locationd` to 35% of all log lines.

---

### `wifi-doctor.sh` — Wi-Fi connected but dead
```bash
bash ~/mac-perf-toolkit/bin/wifi-doctor.sh              # diagnose
sudo bash ~/mac-perf-toolkit/bin/wifi-doctor.sh --fix   # escalating repair
```
Tests layer by layer: radio/association → IP/lease/route → VPN tunnel interference → DNS →
captive portal → TCP state. `--fix` escalates: flush DNS → renew DHCP → re-associate →
radio cycle, stopping as soon as it works.

**Why toggling Wi-Fi "fixes" plane wifi:** your DNS is pinned to corporate servers reachable
only through the VPN. When the tunnel drops, every lookup goes to two dead addresses — link
fine, nothing resolves, portal unreachable. Toggling forces a new DHCP lease which
reinstalls the *venue's* DNS.

**Prevention:** add `1.1.1.1` / `8.8.8.8` after your corporate resolvers; turn off Private
Wi-Fi Address for that SSID; connect → pass portal → *then* VPN.

---


---

# PART 3 — RAW COMMAND REFERENCE

## 3.1 Power & sleep

| Command | What it tells you |
|---|---|
| `pmset -g` | Live settings for the current power source + **who is preventing sleep** |
| `pmset -g custom` | Battery and AC settings side by side — the one to check |
| `pmset -g assertions` | Who holds sleep assertions right now |
| `pmset -g log` | The full power event history (~7 days) — the richest source |
| `pmset -g sched` | Scheduled future wakes |
| `pmset -g ps` | Current source, charge, time remaining |
| `pmset -g therm` | Thermal / CPU throttling state |
| `sudo pmset -c <k> <v>` | Set AC-only. `-b` battery-only, `-a` both |

**Assertion types — this distinction matters:**
- `PreventUserIdleSystemSleep` / `NoIdleSleep` — block the **idle timer only**. Do **not** stop lid-close sleep.
- `PreventSystemSleep` — the only one that actually blocks sleep.

**Settings that decide lid-closed battery drain:**
```
tcpkeepalive  0   (1 = radios stay alive holding TCP sockets = drain)
powernap      0   (1 = periodic dark wakes to sync)
womp          0   (wake on network / magic packet)
standby       1   (allow deep state)
hibernatemode 3   (safe sleep)
ttyskeepawake 0   (terminals block sleep)
sleep         >0  (on AC, 0 means it NEVER idle-sleeps)
```

## 3.2 Process forensics

| Command | Use |
|---|---|
| `sample <pid> 5 -file out.txt` | **Stack traces.** The evidence tool. Needs sudo for system procs |
| `sudo fs_usage -w -f filesys <pid>` | Every filesystem call — reveals loops |
| `sudo fs_usage -w -f diskio` | Actual disk I/O with paths |
| `sudo spindump <pid> 5` | Whole-system stack sampling |
| `ps -Aceo pid,%cpu,%mem,rss,comm -r` | Top by instantaneous CPU |
| `ps -Aceo pid,time,comm \| sort -k2 -r` | **Cumulative CPU** — finds slow burners |
| `top -l 1 -stats pid,command,mem,ports,threads` | Mach ports and thread counts |
| `sudo powermetrics --samplers tasks --show-process-energy` | Energy impact ranking |
| `sudo powermetrics --samplers tasks --show-process-io` | Per-process disk bytes |
| `sudo powermetrics --samplers cpu_power,gpu_power` | **Real SoC watts** |

## 3.3 Crash reports — read these properly

```bash
# what crashed in 48 h
find ~/Library/Logs/DiagnosticReports /Library/Logs/DiagnosticReports -type f -mtime -2 \
  | sed 's|.*/||; s|-[0-9]\{4\}-.*||' | sort | uniq -c | sort -rn

# WHY did it crash + WHOSE code is loaded  <-- this is the important one
ls -t ~/Library/Logs/DiagnosticReports/<name>-*.ips | head -1 | xargs python3 -c "
import sys,json
d=json.loads(open(sys.argv[1]).read().split('\n',1)[1])
print('crashed  :', d.get('captureTime'))
print('exception:', d.get('exception'))
ext=[i for i in d.get('usedImages',[]) if i.get('path') and
     not i['path'].startswith(('/usr/lib','/System','/Library/Apple'))]
print('non-Apple images:', len(ext))
for i in ext: print('  ', i.get('path'))"
```

**This single technique produced the biggest finding of the session.** `kdd` looked like
Apple's CoreDuet knowledge daemon. The loaded-images list proved it was
`/Library/Application Support/WDDesktop.app/Contents/Resources/kdd` — Western Digital's.
Every conclusion drawn from the name alone was wrong.

## 3.4 Logs, launchd, extensions

```bash
log show --last 3m --style compact | awk '{print $4}' | sed 's/\[.*//' | sort | uniq -c | sort -rn | head
du -sh /var/db/diagnostics /var/db/uuidtext

launchctl list | grep -i <name>
launchctl print system | grep -oE 'com\.vendor[A-Za-z0-9._-]*'
sudo launchctl bootout system/<label>     # stop now
sudo launchctl disable system/<label>     # stop at boot  <-- the part people miss

systemextensionsctl list                  # network/security extensions
kmutil showloaded --list-only | grep -v com.apple
pluginkit -m -p com.apple.FinderSync -A   # cloud-storage Finder extensions
```

## 3.5 Battery hardware

```bash
system_profiler SPPowerDataType | head -40      # cycles, condition, max capacity
ioreg -rn AppleSmartBattery | grep -E '"(CurrentCapacity|AppleRawCurrentCapacity|Voltage|CycleCount|InstantAmperage|ExternalConnected|TimeRemaining)"'
```
`InstantAmperage` is **unsigned 64-bit**; subtract 2^64 if > 2^63. **Use Python, not awk** —
awk's doubles cannot hold it.

## 3.6 Memory, network, disk

```bash
sysctl vm.swapusage                       # swap: should be 0.00M
vm_stat                                   # free/active/inactive/wired/compressor
netstat -an -p tcp | awk '/^tcp/{s[$NF]++} END{for(k in s) print s[k], k}' | sort -rn
lsof -nP -i -sTCP:ESTABLISHED | awk '$2~/^[0-9]+$/{c[$1]++} END{for(p in c) print c[p], p}' | sort -rn
tmutil listlocalsnapshots /
sudo tmutil thinlocalsnapshots / 999999999999 4     # keep 4 newest
```

---

# PART 7 — ROUTINE CHECKS

**Every morning after a night on battery**
```bash
bash ~/mac-perf-toolkit/bin/sleep-recent.sh
```
Want: drain < 0.5 %/hr, < 1 dark wake/hr, no `SLEEP/WAKE FAILURES`.

**Weekly**
```bash
sudo bash ~/mac-perf-toolkit/bin/mac-sleepcheck.sh
```
Watch: swap stays 0.00M; no process over ~10% of a core cumulative; crash counts flat;
`FIN_WAIT_1`/`CLOSE_WAIT` low; mach ports not climbing (>20k on one process = leak).

**When it feels slow or hot**
```bash
sudo bash ~/mac-perf-toolkit/bin/mac-hotspot.sh
```

**Monthly**
```bash
sudo bash ~/mac-perf-toolkit/bin/mac-netaudit.sh
sudo bash ~/mac-perf-toolkit/bin/log-spam.sh
sudo tmutil thinlocalsnapshots / 999999999999 4
```

**Reboot weekly.** It resets mach port tables, clears orphaned `utun` interfaces, and
restarts WindowServer. It does **not** fix saved settings — those need the fix scripts.

---

# PART 8 — APPLYING THIS TO ANOTHER MAC

1. Copy `~/Downloads/*.sh` and `*.py` across. They are self-contained (bash + python3 stdlib).
2. Baseline first: `sudo bash mac-sleepcheck.sh`, keep the output.
3. Start a 24 h capture: `nohup bash mac-watch2.sh &`.
4. Work the ladder in Part 4.2 — **never conclude from a top-N table alone.**
5. Fix one thing at a time and re-measure after 10–15 min of settling.
6. Quarantine, never delete. Keep the `restore.sh`.

**The five questions that found everything here:**

1. What has the most **cumulative** CPU since boot? *(finds slow burners)*
2. What does `sample` say it is **doing**? *(finds the loop)*
3. What files is it **touching**? *(finds the target)*
4. **Whose code** is in the crash report? *(finds the vendor)*
5. Does the number **survive a longer measurement window**? *(kills false alarms)*
