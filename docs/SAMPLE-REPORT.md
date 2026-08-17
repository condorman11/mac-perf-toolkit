# SAMPLE REPORT — annotated `mac-sleepcheck.sh` output

Real output from a real machine, with identifiers replaced. **Annotations are in
`>>>` blocks** and are not part of the script's output.

### What was redacted and why

| Original | Replaced with | Reason |
|---|---|---|
| Hostname | `examplemac` | identifies the machine on a network |
| Username, `/Users/<name>` | `user`, `/Users/user` | identifies the person |
| Battery serial number | `XXXXXXXXXXXXXXXX` | hardware-unique |
| Hardware / display UUIDs | `<UUID>` | hardware-unique |
| Third-party app names | `Browser`, `ChatApp`, `Editor`, `CloudSync`, `SysMonitor`, `Notetaker`, `Conferencing`, `Office` | reveals installed software inventory |
| Corporate DNS servers, search domain | omitted | reveals employer network |
| Bluetooth device names | omitted | contains other people's names |

**Apple system daemon names are kept verbatim** — they are generic across all Macs and are
the entire diagnostic value of the report.

> **If you share your own report, redact at minimum the hostname, username, battery serial,
> and any corporate DNS or domain names.** `.gitignore` in this repo blocks report files
> from being committed by accident.

---

```
mac-sleepcheck  20260816-083521
host: examplemac  user: root
macOS: 26.5 (25F71)  model: MacBookPro
now:  2026-08-16 08:35:21 -0400
boot: 2026-08-15 14:02:17
up:   18:33
```

```
=== 1b. THE SETTINGS THAT MATTER FOR LID-CLOSED BATTERY DRAIN ---
  BATTERY  standby                1
  BATTERY  ttyskeepawake          0
  BATTERY  hibernatemode          3
  BATTERY  powernap               0
  BATTERY  displaysleep           2
  BATTERY  womp                   0
  BATTERY  sleep                  1
  BATTERY  tcpkeepalive           0
  AC       standby                1
  AC       ttyskeepawake          1
  AC       hibernatemode          3
  AC       powernap               1
  AC       displaysleep           10
  AC       womp                   1
  AC       sleep                  0
  AC       tcpkeepalive           1
```

> **>>> READ THIS FIRST.** The battery column is correct: `powernap 0`, `tcpkeepalive 0`,
> `womp 0`, `standby 1`, `hibernatemode 3`. That is the target state.
>
> The AC column is **untuned** and it shows up later in the data: `sleep 0` means it never
> idle-sleeps when plugged in, and `powernap 1` + `tcpkeepalive 1` + `womp 1` produced
> **2.0 dark wakes/hr on AC versus ~0 on battery**.
>
> Fix: `sudo pmset -c powernap 0 tcpkeepalive 0 womp 0 ttyskeepawake 0 sleep 10`

```
=== 2. SLEEP-BLOCKING ASSERTIONS RIGHT NOW ----------------------
Assertion status system-wide:
   PreventSystemSleep             0
   PreventUserIdleSystemSleep     1
   UserIsActive                   1
Listed by owning process:
   pid 364(powerd):    00:04:22 PreventUserIdleSystemSleep "Powerd - Prevent sleep while display is on"
   pid 772(sharingd):  00:03:07 PreventUserIdleSystemSleep "Handoff"
   pid 99023(ChatApp): 11:09:54 NoIdleSleepAssertion named: "Electron"
   pid 424(WindowServer): 00:00:00 UserIsActive "...AppleHIDKeyboardEventDriverV2..."
No kernel assertions.
```

> **>>> The distinction that trips everyone up.** `ChatApp` has held an assertion for
> **11 hours 9 minutes** — but it is `NoIdleSleepAssertion`, which blocks the **idle timer
> only**. It does **not** stop lid-close sleep.
>
> `PreventSystemSleep` is the only type that actually blocks sleep, and it reads **0**.
>
> So: this machine will sleep fine when you close the lid, but will never idle-sleep while
> the lid is open. Both facts matter; conflating them produces the wrong advice.

```
=== 3. SLEEP / WAKE HISTORY + BATTERY DRAIN PER SLEEP -----------
  log window: 2026-08-09 08:35:48  ->  2026-08-16 08:35:25
  parsed events: 179449

  event types:
    Assertions         178552
    WakeDetails            76
    HibernateStats         76
    Sleep                  74
    DarkWake               63
    Wake                   13

  13 completed sleep -> wake cycles

  slept at         woke at             hrs   src      batt    %/hr  dark  wake reason
  ---------------------------------------------------------------------------------------
  08-10 07:43:47   08-10 09:02:25     1.31  BATT 100->100%    0.00     8  smc.sysState.Wake
  08-10 10:24:39   08-10 12:51:38     2.45  BATT   96->96%    0.00    17  DarkWake to FullWake
  08-14 08:01:22   08-14 08:07:03     0.09  BATT 100->100%    0.00     5  smc.sysState.Wake
  08-15 04:28:18   08-15 04:40:04     0.20  BATT 100->100%    0.00     3  smc.sysState.Wake
  08-15 05:20:10   08-15 06:36:48     1.28  BATT   82->81%    0.78    10  Notification
  08-15 11:43:29   08-15 12:56:52     1.22  BATT   92->91%    0.82     6  smc.sysState.Wake
  08-15 13:10:44   08-15 13:30:11     0.32  BATT   79->79%    0.00     1  smc.sysState.Wake
  08-15 16:23:31   08-15 16:32:18     0.15  BATT   98->98%    0.00     0  smc.sysState.Wake
  08-15 17:55:37   08-15 19:10:13     1.24  BATT   95->95%    0.00     1  smc.sysState.Wake
  08-15 19:24:16   08-15 19:40:26     0.27  BATT   90->90%    0.00     0  smc.sysState.Wake
  08-16 05:01:01   08-16 08:29:35     3.48    AC 100->100%    0.00     7  smc.sysState.Wake

  --- BATTERY SLEEPS OF 1 HOUR OR MORE (the ones that matter) ---
    08-10 07:43 -> 09:02   1.31 h   100% -> 100%    0.00 %/hr    8 dark   EXCELLENT
    08-10 10:24 -> 12:51   2.45 h    96% ->  96%    0.00 %/hr   17 dark   EXCELLENT
    08-15 05:20 -> 06:36   1.28 h    82% ->  81%    0.78 %/hr   10 dark   OK
    08-15 11:43 -> 12:56   1.22 h    92% ->  91%    0.82 %/hr    6 dark   OK
    08-15 17:55 -> 19:10   1.24 h    95% ->  95%    0.00 %/hr    1 dark   EXCELLENT

    WEIGHTED AVERAGE: 0.27 %/hr over 7.5 h asleep on battery
    -> about 2% lost over an 8-hour night
       benchmark: a healthy MacBook in standby loses ~0.2-0.5 %/hr (1-4% overnight).
```

> **>>> This is the headline.** 0.27 %/hr beats the healthy benchmark. Three of five long
> battery sleeps lost **0%**.
>
> Note the pattern in the dark-wake column: the early sleeps (08-10, 08-15 morning) show
> **8, 17, 10, 6** — the later ones show **1, 0, 1, 0**. A reboot and a `pmset` config change
> happened on 08-15 at 14:02. Before: **8.05 dark wakes/hr.** After: **0.99/hr.**
>
> Also note the last row is **AC**, not BATT. The `src` column comes from the moment the
> machine entered sleep — read it before drawing conclusions. Its 7 dark wakes in 3.48 h are
> the AC-side `powernap 1` doing exactly what it is configured to do.

```
  --- WHAT IS WAKING IT (all wakes incl. dark) ---
       36  DarkWake  NUB.SPMI0Sw3IRQ
       26  DarkWake  smc.sysState.Wake(0x70070000)
       11  Wake      smc.sysState.Wake(0x70070000)
        1  Wake      UserActivity
        1  DarkWake  AOP.Outbox0_NotEmpty

    63 dark wakes over 168.0 h = 0.4 per hour
```

> **>>> Decoding wake reasons:**
> - `NUB.SPMI0Sw3IRQ ... rtc/Maintenance` — **macOS itself.** `powerd` schedules these
>   (`request=CSPNEvaluation`) to evaluate standby transitions, roughly hourly, ~45 s each.
>   **Not configurable, and you don't want to disable them** — they are the mechanism that
>   produces the low drain.
> - `smc.sysState.Wake ... lid` — you opened it.
> - `smc.sysState.Wake ... wifibt ... E_RX_IP_PACKET` / `E_CONNECTION_LOSS` — Wi-Fi link
>   events. `womp 0` blocks magic-packet wake but not these. Only removable by turning Wi-Fi
>   off.
> - `smc.sysState.Wake ... USB-C_plug` — charger connected or disconnected.
> - `AOP.Outbox0_NotEmpty` — Always-On Processor (lid sensor, motion, wake-word). Hardware.
>
> Total dark-wake time here is roughly 220 s out of 208 min ≈ **0.25% of a charge**.
> Eliminating every one would buy about four minutes of runtime.

```
  --- SLEEP-PREVENTING ASSERTIONS SEEN IN THE LOG ---
    30943  coreaudiod
     1180  runningboardd
      689  ChatApp
      547  sharingd
      476  bluetoothd
```

> **>>> A trap.** `coreaudiod` at 30,943 looks damning and is not. That is a **lifetime
> tally across the whole 7-day log**, most of it before a reboot. Sampled live it was at
> 0.2% CPU with a stack entirely in `semaphore_wait_trap` — completely idle.
>
> **Counts in a log window are not current state.** Verify with
> `sudo mac-hotspot.sh coreaudiod` before acting.

```
=== 4. BATTERY HEALTH + CHARGER ---------------------------------
      Model Information:
          Serial Number: XXXXXXXXXXXXXXXX
          Device Name: bq40z651
      Charge Information:
          Fully Charged: Yes
          State of Charge (%): 100
      Health Information:
          Cycle Count: 55
          Condition: Normal
          Maximum Capacity: 100%

--- instantaneous draw (negative amperage = discharging) ---
"CurrentCapacity" = 100
"TimeRemaining" = 245
"AppleRawCurrentCapacity" = 5822
"ExternalConnected" = No
"CycleCount" = 55
  => approx 25.3 W draw from battery
```

> **>>> Do not trust that 25.3 W.** It is one read of a gas-gauge register that refreshes
> every 10–30 s, taken at 100% charge seconds after unplugging — the least reliable moment
> available. Use `watts.sh` over 10+ minutes.
>
> **Battery health is the useful part here:** 55 cycles, 100% maximum capacity, Condition
> Normal. That rules out the battery as a cause and it takes one line to check.

```
=== 6. LIVE RESOURCE SNAPSHOT — WHAT IS EATING THE MACHINE NOW --
load:      { 2.77 4.24 4.85 }
processes: 1339
threads:   6883

--- memory ---
vm.swapusage: total = 0.00M  used = 0.00M  free = 0.00M  (encrypted)
  free 1.67 GB | active 58.64 GB | inactive 58.26 GB | wired 6.40 GB | compressor 1.35 GB
```

> **>>> `swapusage 0.00M` is the number that matters.** Free memory of 1.67 GB looks alarming
> and is not, because 58 GB is *inactive* — reclaimable on demand. With zero swap and a small
> compressor there is no memory pressure. Judge memory by swap and compressor, not by "free".

```
--- top 25 by CPU (ps: instantaneous) ---
    PID  %CPU %MEM    RSS  ELAPSED COMM
  98109      46.6   1.1      1473MB 11:15:34     Finder
  424         8.3   0.8      1010MB 18:17:16     WindowServer
  819         6.5   0.6       845MB 18:17:11     corespotlightd
  394         5.3   0.0        48MB 18:17:16     launchservicesd
  427         4.6   0.2       259MB 18:17:16     loginwindow
  392         2.9   0.0        33MB 18:17:16     opendirectoryd
  783         2.0   0.3       362MB 18:17:11     fileproviderd

--- top 20 by CUMULATIVE CPU TIME SINCE BOOT (finds slow burners) ---
  802      204:04.14       0.0  suggestd
  424      187:50.41      11.4  WindowServer
  783       83:16.48       1.2  fileproviderd
  54903     81:50.78       0.0  mediaanalysisd
  819       33:58.36       3.8  corespotlightd
  416       33:36.89       0.3  bluetoothd
  5826      32:16.13       0.0  spotlightknowledged.updater
  494       22:22.06       0.0  airportd
  793       18:06.62       0.0  duetexpertd
  386       17:39.87       0.0  coreduetd
```

> **>>> Compare the two lists — this is the single most useful habit in the whole report.**
>
> `Finder` is top of the instantaneous list at 46.6%, but is **absent from the cumulative
> list** — so it has burned very little total CPU. That is a momentary spike, not the problem.
>
> `suggestd` is at **0.0% right now** and **204 minutes cumulative over 18.5 h uptime** —
> **18% of one core, sustained, all night.** It is the real top consumer and instantaneous
> sorting hides it completely.
>
> `suggestd` / `duetexpertd` / `coreduetd` are **Proactive** (Siri Suggestions, 2015 vintage),
> **not** Apple Intelligence. Turning Apple Intelligence off does not stop them — the control
> is System Settings → Spotlight → Siri Suggestions, and → Siri Suggestions & Privacy →
> "Learn from this App".
>
> `mediaanalysisd` at 81 min is Photos analysing a library. Normal one-time work; it stops
> on its own.

```
--- mach ports / threads (top 20 by ports — leak detector) ---
PID    COMMAND          MEM   #PORTS #TH
29314  Browser          3312M 5328   14
424    WindowServer     2621M 13238  29
98109  Finder           1237M 4630   7
```

> **>>> WindowServer at 13,238 mach ports** is high. Ports accumulate and only reset when the
> process restarts, which for WindowServer means logout or reboot. Over ~20,000 on one
> process is a leak worth investigating; a weekly reboot keeps this in check.

```
--- TCP connection state census ---
      70  ESTABLISHED
      22  LISTEN
      12  TIME_WAIT
       4  CLOSE_WAIT
```

> **>>> Healthy.** `CLOSE_WAIT` means the remote closed and the local app never called
> `close()` — a file-descriptor leak. Single digits is fine. On the same machine two days
> earlier this read **248 ESTABLISHED / 106 FIN_WAIT_1 / 74 CLOSE_WAIT**, which is a
> connection table in genuine distress.

```
--- crash reports in the last 48h ---
  27 <vendor-daemon>
   7 <browser-extension>
   2 JetsamEvent
   1 WindowServer_2026-08-15-144155.cpu_resource.diag
   1 suggestd_2026-08-16-044708.diag
   1 spotlightknowledged_2026-08-16-010610.cpu_resource.diag
```

> **>>> The single most valuable line in the report.** 27 crashes of one daemon in 48 hours.
>
> Its filename matched a well-known Apple daemon, so the first analysis went entirely down
> the wrong path. Reading the crash report's **loaded images** settled it in one line:
>
> ```
> non-Apple images loaded: 1
>    /Library/Application Support/<Vendor>Desktop.app/Contents/Resources/<name>
> ```
>
> A storage vendor's bundled binary, and the exception was:
>
> ```
> EXC_GUARD / GUARD_TYPE_MACH_PORT
> "mach_msg_trap() called with msgh_id 3418. The trap is not allowed on this platform."
> ```
>
> It calls an API **forbidden on Apple Silicon**. It can never work. All 27 crashes were in a
> single 90-second burst at boot, until launchd throttled it.
>
> **Never infer ownership from a process name.** See METHOD.md §6 for the parser.
>
> `cpu_resource.diag` entries are macOS filing a report because a process exceeded a CPU
> limit — free evidence pointing at your worst offenders. Two JetsamEvents mean macOS killed
> something to reclaim memory.

```
=== 7. POWERMETRICS (5 s sample) --------------------------------
Name                      ID     CPU ms/s  Wakeups  Energy Impact
Browser                   29314  90.31     39.87    275.35
WindowServer              424    183.20    237.24   242.30
ChatApp Helper (Renderer) 99318  68.82     38.08    117.60
WindowManager             717    16.27      0.00     56.16
ChatApp                   99023  44.49     58.32     39.46
airportd                  494    33.20      2.18     28.94
DEAD_TASKS                -1     22.33      5.96     20.24
fileproviderd             783    43.29      6.35     19.12
kernel_task               0      79.38   1319.87     15.84
powermetrics              64240  10.93      0.20     14.25
```

> **>>> Energy Impact is unitless, software-only, and ranks by power rather than CPU alone.**
> It cannot see your display.
>
> Two things to notice. `powermetrics` appears **in its own output at 14.25** — diagnostics
> cost real watts, so never treat a measurement taken during heavy diagnostics as a baseline.
>
> `DEAD_TASKS` is the bucket for processes that started and exited during the sample. At 20 it
> is background noise. Immediately after quitting several apps the same field hit **7,126** —
> 13× everything else combined. **Wait 10–15 minutes after making changes before measuring.**

---

## Reading order

1. **§1b** — are the battery-side settings right? (`powernap 0`, `tcpkeepalive 0`, `womp 0`)
2. **§3** — the weighted `%/hr` and the dark-wake column. Everything else is secondary.
3. **§6 cumulative CPU** — the slow burners. Compare against the instantaneous list.
4. **§6 crashes** — anything at double digits, then read its loaded images.
5. **§4** — battery cycles and maximum capacity, to rule the hardware in or out.
6. **§6 swap** — must be `0.00M`.

## What this report got wrong on its own

Worth stating plainly, because it is the reason `mac-hotspot.sh` exists:

- `coreaudiod`'s 30,943 assertions — a lifetime tally, the process was idle
- `Finder` at 46.6% — a spike, not a burner; the cumulative list proved it
- `25.3 W` — a single latched gauge read at the worst possible moment
- `airportd` at 28.94 energy and 1.4 GB elsewhere in the run — sampled idle, RSS was mapped

**Four misleading numbers in one report.** The report tells you where to look. `sample` tells
you what is true.
