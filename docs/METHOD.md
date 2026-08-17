# METHOD — how to find a root cause on any Mac

This is the transferable part of the toolkit. The scripts are conveniences; the method is
what actually solves problems.

---

## The core principle

> **Aggregate counters tell you WHERE to look. They are not evidence.**

A counter says a process is busy. It does not say what it is doing, why, or on whose
behalf. Acting on a counter alone produces confident, wrong conclusions.

Real examples where the counter lied:

| Counter said | Sampling showed |
|---|---|
| `coreaudiod` held 31,000 sleep assertions | Idle. Stack was entirely `semaphore_wait_trap`. The count was a multi-day lifetime tally, mostly from before a reboot |
| A daemon had 1.4 GB resident and 20 min CPU | 0.0% CPU, stack `__select` (idle). The RSS was mapped, not resident pressure |
| A daemon crashed 27 times — "it's Apple's X" | A third-party binary with the same filename. The whole theory built on the name was irrelevant |
| A process wrote 2.5 MB/s | One burst after mass app churn. Zero I/O in the next 30 seconds |
| Phantom compositor pipelines were "the CPU cost" | Idle threads. The cost was real work driven by a different app entirely |

Five conclusions, five wrong, all from reading tables.

---

## The escalation ladder

Work down this list. Stop when you have evidence, not before.

### 1. What changed?
```bash
uptime
find ~/Library/Logs/DiagnosticReports /Library/Logs/DiagnosticReports -type f -mtime -2 \
  | sed 's|.*/||; s|-[0-9]\{4\}-.*||' | sort | uniq -c | sort -rn
```
Recent installs, recent crashes, uptime. A machine up for 79 days has different problems
than one up for an hour.

### 2. Cumulative CPU, not instantaneous
```bash
ps -Aceo pid,time,%cpu,comm | sort -k2 -r | head -20
```
Instantaneous `%CPU` misses slow burners — a process at 4% for 18 hours costs far more
than one at 90% for 20 seconds.

**Caveat: cumulative CPU only ever increases.** A process that misbehaved for hours stays
pinned at the top until reboot, *even after you fix it*. Sort by `%CPU` to see now; sort by
`TIME` to see history. Do not confuse the two.

### 3. Energy impact — ranks by power, not CPU
```bash
sudo powermetrics --samplers tasks --show-process-energy -n 1 -i 5000
```
Blends CPU, wakeups, GPU and I/O. A process with few CPU cycles but thousands of timer
wakeups costs more battery than its CPU% suggests.

It is **unitless** and covers **software only** — it cannot see your display.

### 4. `sample` — what is it *doing*?
```bash
sudo sample <pid> 5 -file /tmp/out.txt
# the useful section:
awk '/Sort by top of stack/{f=1} f' /tmp/out.txt | head -25
```
**This is the single most valuable command in the toolkit.** The stack tells you the
function it is spinning in and often names the culprit outright — dispatch queues are
frequently labelled with the vendor and subsystem.

Needs `sudo` for system processes. Without it, `sample` silently returns nothing for
things like WindowServer — which reads as "no problem found."

### 5. `fs_usage` — what is it doing it *to*?
```bash
sudo fs_usage -w -f filesys <pid>     # every filesystem call
sudo fs_usage -w -f diskio            # actual disk I/O, with paths
```
Hundreds of identical calls against the same path inside a millisecond is a loop. This is
how a "slow Finder" became "recursively sizing one directory tree forever."

### 6. Crash reports — **whose code is it?**
```bash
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
**Do not trust a process name.** Vendors ship binaries with the same names as Apple
daemons. The loaded-images list is the only reliable attribution — it turned a dead-end
investigation of an Apple subsystem into a one-line answer about a third-party installer.

Also read `exception`. `EXC_GUARD` with *"trap is not allowed on this platform"* means the
binary calls an API forbidden on Apple Silicon — it can never work, and no configuration
will fix it.

### 7. Only now form a hypothesis.

---

## Measurement discipline

**Never measure during cleanup.** After killing several processes, the `DEAD_TASKS`
accounting bucket can dominate everything else by an order of magnitude, and quitting apps
often triggers a Spotlight reindex and an MDM check-in at the same time. Wait 10–15 minutes.

**`ps %cpu` is meaningless for the first ~60 s of a process's life.** It divides CPU time by
process lifetime; with a tiny denominator, normal startup reads as hundreds of percent. A
freshly restarted Finder measured **248.8%**.

**Battery gauges both quantise and recalibrate.**
- `InstantAmperage` is a gas-gauge register refreshed every 10–30 s. Five reads two seconds
  apart return the same latched value — one measurement that looks like five.
- `AppleRawCurrentCapacity` moves in steps *and revises itself upward*. Across sleep it can
  report **gaining** charge on battery.
- Two back-to-back 90-second measurements of an unchanged machine gave **0.46 W** and
  **11.93 W**.

Use ≥10 minute windows, cross-check two methods, and **treat any negative drain as a
recalibration artifact, never as a result.**

**Match the instrument to the state.** mAh delta for *awake* draw; percent gauge plus
`pmset` dark-wake count for *sleep*. Using the wrong one produces confident nonsense.

**Diagnostics cost watts.** `powermetrics` and `fs_usage` appear in their own output.

---

## Fix discipline

**`killall` is temporary.** launchd respawns daemons within seconds. You need both:
```bash
sudo launchctl bootout system/<label>     # stop now
sudo launchctl disable system/<label>     # stop at boot   <-- the step people miss
```

**A reboot does not fix a saved setting.** If a problem returns after every restart, stop
rebooting and go find the preference. One loop here survived three reboots because the
setting that armed it lived in `com.apple.finder`.

**`cfprefsd` caches preference files.** Moving a plist can be silently undone when the cache
flushes at shutdown. Use `defaults -currentHost delete <domain> <key>` instead of `mv`.

**Network and security system extensions must be deactivated by their owning app.**
Deleting the app leaves the extension registered and still inspecting traffic. Sign out →
quit → drag to Trash → approve the removal prompt → *then* clean up leftovers.

**Match process names exactly.** `pgrep -f` matches the entire command line and will kill
unrelated shells. Substring matching produces false positives — a search for one product
matched an unrelated Apple daemon whose name merely contained the same letters.

**Quarantine, never delete.** Move to a backup folder and write a `restore.sh`.

---

## Separate the layers

Once SoC power is under ~1 W, **software is not your battery problem**:

```
CPU 0.37 W + GPU 0.01 W + ANE 0.00 W = 0.38 W SoC
Total system draw ~7-9 W
-> ~95% is display + radios + SSD + PMU
```

A high-brightness mini-LED panel draws **4–6 W by itself** — more than everything else
combined. Each brightness notch is roughly 0.3–0.5 W. At that point the brightness slider
beats any amount of process-killing, and continuing to hunt processes is wasted effort.

`power-breakdown.sh` does this subtraction for you.

---

## The five questions

Everything in the case study was found by asking these, in order:

1. What has the most **cumulative** CPU since boot? *(finds slow burners)*
2. What does `sample` say it is **doing**? *(finds the loop)*
3. What files is it **touching**? *(finds the target)*
4. **Whose code** is in the crash report? *(finds the vendor)*
5. Does the number **survive a longer measurement window**? *(kills false alarms)*
