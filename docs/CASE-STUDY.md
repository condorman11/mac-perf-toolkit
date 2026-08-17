# CASE STUDY — a real investigation, wrong turns included

A MacBook Pro (Apple Silicon, macOS 26) that ran hot, felt sluggish, and was suspected of
draining battery overnight with the lid closed.

Machine details are anonymised. The technical findings are verbatim.

---

## The starting complaint

> "Is my Mac sleeping properly with the lid closed on battery, and what's eating resources?"

Reasonable question. The answer turned out to be **sleep was never the problem** — but it
took five parser bugs to prove it, and the real causes were nothing anyone had suspected.

---

## Act 1 — the question was already answered on disk

The obvious move is to run an overnight test. That would have cost a night and produced one
data point.

Instead: `pmset -g log` retains roughly **seven days** of power history, including battery
charge stamps on every sleep event. The answer was already there.

Getting it out took five fixes to the parser:

| Bug | Effect |
|---|---|
| `Wake Requests` lines parsed as real wakes | 66 bogus zero-duration "cycles" and the false conclusion *"this machine has never slept more than 16 minutes"* |
| Charge regex case-sensitive (`BATT` vs the log's `Batt`) | Every row showed no power source and no battery values. **Fixing this one line produced the entire dataset** |
| `ioreg` grep matched the `BatteryData` blob | Wattage calculation crashed |
| Greedy regex matched `usec = 0` | Boot time printed as 1970 |
| Measured a process 3 s after restart | Reported 248.8% CPU |

**Result once fixed:**

```
WEIGHTED AVERAGE: 0.27 %/hr over 7.5 h asleep on battery
-> about 2% lost over an 8-hour night
   benchmark: healthy = 0.2-0.5 %/hr
```

Better than the healthy benchmark. Later confirmed twice by direct test — 3 h 28 min at
100% → 100%, and 1 h 33 min at 93% → 93%.

**Lesson: check whether the data already exists before designing an experiment.**

---

## Act 2 — the awake draw was the real problem

Sleep was fine; the machine was drawing **11–14 W while awake** when 3–6 W is normal for an
idle Apple Silicon laptop. Four causes, all found by sampling:

### Finder — recursively sizing every folder

`sample` showed three concurrent `TInfoExtractorThread` queues. `fs_usage` showed hundreds
of `getattrlist` and `fsgetpath` calls against the *same path* inside single milliseconds.

The cause was `calculateAllSizes = true` in **ten** places in Finder's preferences —
including `StandardViewSettings`, the template every folder inherits, with List view as the
default. Every window opened anywhere started walking a directory tree.

**This is why it survived three reboots.** It was never stale state; it was a saved
setting that re-armed at every launch. Energy impact **475** — the largest single consumer
on the machine. After the fix: **15.6% → 0.1% CPU**, permanently.

### `fileproviderd` — it was OneDrive

The dispatch queue in the stack was literally named
`com.microsoft.OneDrive.FileProvider/O{6}e: database`, hitting `sqlite3_step`.

Energy **208 → 19.5** after quitting the app. It had also been holding **27,155 mach
ports**.

Worth knowing: `fileproviderd` is **one system daemon shared by every cloud-sync
extension**. Quitting one app doesn't idle it if others are registered. This machine had
nine sync providers installed.

### WindowServer — compositing displays that didn't exist

`sample` showed CoreAnimation thread groups for `display.primary`, `display.external-0`,
`external-1` and `external-2` — on a machine with **one** built-in screen and nothing
plugged in.

The stale state was in
`~/Library/Preferences/ByHost/com.apple.windowserver.displays.<HW-UUID>.plist`
under the key **`DisplaySets`**, which held exactly **3** entries. Not
`DisplayAnyUserSets`, not `/Library/Preferences/` — both of which were checked first and
were wrong.

### A crash loop that wasn't Apple's

A daemon had crashed **27 times in a 90-second burst** at every boot. Its name matches a
well-known Apple daemon, so the entire first analysis — a theory about Apple's on-device
intelligence subsystem — was built on that assumption.

Reading the crash report's **loaded images** ended it in one line:

```
non-Apple images loaded: 1
   /Library/Application Support/<Vendor>Desktop.app/Contents/Resources/<name>
```

A storage vendor's bundled binary, same filename as the Apple daemon. The exception:

```
EXC_GUARD / GUARD_TYPE_MACH_PORT
"mach_msg_trap() called with msgh_id 3418. The trap is not allowed on this platform."
```

It calls an API **forbidden on Apple Silicon**. It cannot work. It crash-loops on every
boot of every M-series Mac it is installed on, until launchd throttles it.

Removing that vendor's software also dropped **WindowServer from 42.7% → 2.7% CPU** —
its Electron app, device agent and trash observer had been driving real compositor work.
An earlier note had dismissed `fs_usage` catching WindowServer walking that app's bundle as
"probably an icon lookup, not worth chasing tonight." It was worth chasing.

---

## Act 3 — the things that were wrong

Five accusations made from aggregate counters, all withdrawn after sampling:

| Accused | Evidence used | Reality |
|---|---|---|
| `coreaudiod` | 31,096 sleep assertions in the log | Idle. 0.2% CPU, stack entirely `semaphore_wait_trap`. The count was a **7-day lifetime tally**, mostly pre-reboot |
| A Wi-Fi daemon | 1,434 MB RSS, 20 min CPU | 0.0% CPU, stack `__select`. RSS was mapped, not resident pressure |
| Apple's intelligence subsystem | 27 crashes of a same-named daemon | Third-party binary. Entire theory irrelevant |
| `talagentd` | 2.5 MB/s disk writes | **One burst** after mass app churn. Zero I/O across the next 30 s. A 60-second re-measurement settled it |
| Phantom display pipelines | "the CPU cost" | Idle threads. The cost came from a different app. Correct finding, wrong ranking |

**Five for five from tables. Zero wrong conclusions from `sample`.**

---

## Act 4 — where the watts actually were

With the software fixed:

```
CPU 0.37 W + GPU 0.01 W + Neural Engine 0.00 W = 0.38 W
Total draw ~7-9 W
```

**~95% of the draw was not the SoC.** The display, at 382 nits on a mini-LED panel, was
drawing an estimated 4–6 W — more than everything else combined.

At that point the brightness slider is worth more than any remaining process work: roughly
0.3–0.5 W per notch, and dropping from 382 to ~180 nits moves an 8–10 hour machine to
about 12.

**Lesson: know when to stop optimising software.** Below ~1 W of SoC power, the answer is
hardware and habit, not processes.

---

## Act 5 — the log flood

Separately, the unified log was taking **433 lines per second** into a 2.2 GB store.
Ranking writers over three minutes named them immediately:

- **35%** — two daemons of the Find My / Bluetooth LE subsystem, all failure messages:
  `Failed to create BluetoothAdvertisementData`, `Missing critical data`, `Failed to parse`.
  Driven by **18 paired Bluetooth devices**, many stale. Find My Mac being off doesn't stop
  this — locating your own Mac is only one of four jobs that subsystem does.
- **8.6%** — a widget in a launch/terminate loop, taking a fresh sleep assertion on every
  spawn. It had appeared in every assertion dump all session with a different PID each time,
  and nobody noticed the pattern until the log was ranked.

---

## Final state

| Metric | Before | After |
|---|---|---|
| Swap used | 12,747 MB (88% full) | **0.00 MB** |
| Finder | 37 h cumulative CPU | **0.1%** |
| WindowServer | 42.7% | **2.7%** |
| `fileproviderd` | 27.9% | **1.5%** |
| SoC power | — | **0.38 W** |
| Sleep drain | unknown | **0.27 %/hr, verified twice** |
| Vendor crash loop | 27 per boot | **0** |
| TCP `FIN_WAIT_1` | 106 | **0** |

---

## What generalises

1. **Check the logs before designing a test.** A week of history was already on disk.
2. **`sample` is the difference between a guess and an answer.** Every real finding came
   from a stack trace or a crash report's loaded images.
3. **Read crash reports properly.** The process name is not the identity.
4. **A problem that survives a reboot is a saved setting.** Stop rebooting; find the pref.
5. **Verify your own tooling.** Five parser bugs stood between the data and the answer, and
   one of them produced a confidently wrong conclusion that survived several rounds.
6. **Know when the software work is done.** Under ~1 W of SoC, go look at the screen.
