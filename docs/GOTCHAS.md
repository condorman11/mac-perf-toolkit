# GOTCHAS — macOS measurement traps

Things that produce confident, wrong answers. Every one of these was hit for real while
building this toolkit.

---

## Battery and power

**`InstantAmperage` latches.** It comes from the pack's gas-gauge chip, which refreshes
roughly every 10–30 s. Sampling every 2 s re-reads the same value. Five identical readings
look like precision and are one measurement.

**`AppleRawCurrentCapacity` recalibrates — including upward.** The gauge re-estimates
capacity, and sleep triggers it (the pack cools, the estimate revises). A 93-minute
lid-closed test went **5365 → 5432 mAh**, apparently gaining 67 mAh while on battery.

> **Any negative drain is an artifact, never a result.**

**Short windows lie.** Two back-to-back 90-second measurements on an unchanged machine
returned **0.46 W** and **11.93 W**. Use ≥10 minutes and cross-check two methods.

**`InstantAmperage` is unsigned 64-bit.** Subtract 2^64 when the value exceeds 2^63.
**Do this in Python, not awk** — awk's doubles cannot represent the value, and the
subtraction silently returns 0.

```python
ia = int(value)
if ia > 2**63: ia -= 2**64
watts = abs(ia) * millivolts / 1e6
```

**`ioreg` output contains a giant `BatteryData` blob** with keys like `"Voltage"=12274`
(no spaces around `=`). A loose grep for `"Voltage"` matches inside it and returns a dict.
Anchor on the spaced form: `^ *"Voltage" = [0-9]+$`.

**"Energy Impact" is unitless and software-only.** It ranks processes against each other.
It does not convert to watts and cannot see your display.

---

## Processes

**`ps %cpu` is invalid for the first ~60 s of a process's life.** It divides CPU time by
elapsed lifetime. A freshly restarted process reads in the hundreds of percent.

**Cumulative CPU time never decreases.** If your monitor sorts by "CPU Time", a process
that misbehaved for hours stays at the top until reboot — even after you fix it. Sort by
`%CPU` for current behaviour.

**`sample` needs sudo for system processes.** Without it, it returns nothing for
WindowServer and similar — which reads as "no problem found" rather than "permission
denied."

**`top -l 1` CPU is a since-launch average**, not current. Take CPU from `ps`; take mach
ports and threads from `top`.

**Process names are not identities.** Vendors ship binaries named identically to Apple
daemons. Always confirm via the executable path or a crash report's loaded-images list.

**`pgrep -f` matches the whole command line.** It will match — and if you pipe to `kill`,
terminate — unrelated shells whose arguments merely mention the path. Match on the
resolved executable instead, and exclude `bash|zsh|sh|sudo`.

**Substring process matching produces false positives.** A `pgrep -if "Duet"` intended for
Duet Display matched `coreduetd`, an unrelated Apple daemon. Match exact names.

---

## Sleep and `pmset`

**Charge stamps appear on `Sleep` and `DarkWake` lines, not on `Wake` lines.** If you pair
sleep-charge to wake-charge you will get nothing. Look ahead to the next charge-bearing
event.

**`pmset -g log` contains `Wake Requests` lines** whose first token is `Wake`. A naive
type-field regex captures them as real wakes and produces dozens of zero-duration "sleep
cycles" — and a completely false conclusion about sleep history.

Filter: skip messages starting with `Requests`; require `Entering Sleep` on the sleep side.

**Charge source strings are mixed case.** Logs contain `Using Batt (Charge:95%)` and
`Using AC (Charge:95%)`. A case-sensitive match for `BATT` silently drops every battery
reading. **This single bug hid an entire sleep dataset.**

**`kern.boottime` output contains `usec` too.** A greedy `.*sec = ` matches `usec = 0` and
yields 1970. Anchor on `.*{ *sec = `.

**Assertion types are not equivalent:**
- `PreventUserIdleSystemSleep` / `NoIdleSleep` — block the **idle timer only**. They do
  **not** prevent lid-close sleep.
- `PreventSystemSleep` — the only one that actually blocks sleep.

Reporting the first two as "keeping your Mac awake" when the lid is closed is wrong.

**Apple Silicon has no `standbydelay` threshold.** The sleep state at 30 minutes is the
same as at 8 hours, so short tests are more representative than they'd be on Intel.

**`sleep 0` on AC disables the *idle* timer only.** Closing the lid still sleeps the
machine.

---

## Displays

**macOS 26 stores display arrangements in**
`~/Library/Preferences/ByHost/com.apple.windowserver.displays.<HW-UUID>.plist`
under the key **`DisplaySets`** — *not* `DisplayAnyUserSets`, and *not* in
`/Library/Preferences/`.

Find your hardware UUID:
```bash
ioreg -rd1 -c IOPlatformExpertDevice | awk -F'"' '/IOPlatformUUID/{print $4}'
```

**ByHost files are keyed to the hardware UUID.** Copies from previous Macs arrive via
Migration Assistant and are **inert** — macOS only reads the one matching the current UUID.
Finding five of them is normal and only one matters.

**`cfprefsd` caches these.** `mv`-ing the plist can be undone when the cache flushes at
shutdown. Use `defaults -currentHost delete <domain> <key>`.

**Compositor threads persist for the life of the process.** Clearing stale display state
takes effect at the *next* WindowServer start. The threads will still be there until you
log out or reboot — that is not a failed fix.

---

## Parsing

**`netstat -ib` shifts columns on `<Link#>` rows** because the Address field is empty.
Index from the right (`$(NF-4)`, `$(NF-1)`) and filter to `<Link#>` rows only — an
interface appears once per address family and summing every row double-counts.

**`lsof` output concatenated from multiple invocations repeats the header.** Filter with
`$2 ~ /^[0-9]+$/`.

**In `lsof -nP -i`, `$8` is the protocol and `$9` is the address.** IPv6 addresses are
bracketed — take the port as the last colon-segment and strip `[]`.

**`dig +time=1 +tries=1` is too aggressive on VPN paths.** Most reverse lookups time out.
Use `+time=3` or skip rDNS.

**`system_profiler SPBluetoothDataType` has Connected and Not Connected sections.** A
regex that runs past the boundary reports paired devices as connected — you cannot have six
sets of wireless earbuds connected at once. Sanity-check counts against physical reality.

**`head -N` on an inventory hides the total.** Reporting "9 snapshots" from a `head -10`
when there were 20 is a self-inflicted wound. Count first, truncate second.

---

## Environment

**Full Disk Access** is required for Terminal to run `fs_usage` and read some logs.

**SIP** prevents disabling Apple system daemons via `launchctl disable`. If a first-party
daemon misbehaves, your options are configuration or living with it — not removal.

**`log show` is slow over long windows.** Keep predicates tight and windows short
(`--last 3m`).
