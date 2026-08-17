# mac-perf-toolkit

Diagnose why an Apple Silicon Mac is slow, hot, or draining battery — and prove *what* is
causing it instead of guessing from a top-N list.

18 self-contained scripts. Bash + Python 3 standard library only. No dependencies, no
install, nothing phones home. Every fix script is dry-run by default and quarantines
rather than deletes.

Built and validated on macOS 26 / Apple Silicon.

---

## Why this exists

Activity Monitor tells you *which* process is busy. It almost never tells you **why**, and
the aggregate numbers it shows are wrong often enough to send you down the wrong path.

Real examples from the machine this was built on:

| Looked like | Actually was | Found by |
|---|---|---|
| Finder "just being slow" | Recursively computing folder sizes on every window, forever — a saved preference that survived three reboots | `sample` → `TInfoExtractorThread`, `fs_usage` → hundreds of `getattrlist` calls per millisecond on one path |
| `fileproviderd` eating CPU | OneDrive hammering its SQLite index | `sample` → a dispatch queue literally named `com.microsoft.OneDrive.FileProvider…: database` |
| `WindowServer` at 45% | Compositing **three external displays that were not connected** | `sample` → `coreanimation.display.external-0/1/2` |
| A daemon crashing 27× per boot | A third-party binary calling an API forbidden on Apple Silicon — not the Apple daemon of the same name | crash report's **loaded images** list |
| `coreaudiod` holding 31k sleep assertions | Completely idle. The count was a multi-day lifetime tally | `sample` → stack was entirely `semaphore_wait_trap` |

The last row is the point. **Aggregate counters tell you where to look. They are not
evidence.** This toolkit is built around getting to evidence quickly.

---

## Install

```bash
git clone https://github.com/condorman11/mac-perf-toolkit.git ~/mac-perf-toolkit
chmod +x ~/mac-perf-toolkit/bin/*
```

Optional — put them on your `PATH`:

```bash
echo 'export PATH="$HOME/mac-perf-toolkit/bin:$PATH"' >> ~/.zshrc && source ~/.zshrc
```

Some scripts need `sudo` (noted below). macOS may prompt once for Full Disk Access for
Terminal — required for `fs_usage` and reading some logs.

---

## Which tool for which symptom

| Symptom | Run | Sudo | Time |
|---|---|---|---|
| Battery drains overnight, lid closed | `sleep-recent.sh` | no | 5 s |
| How long *should* my battery last? | `watts.sh` | no | 10 min |
| Something is eating CPU, don't know what | `mac-hotspot.sh` | yes | 60 s |
| Process X is at 90% — **why?** | `mac-hotspot.sh X` | yes | 30 s |
| Machine is hot / fans on | `mac-hotspot.sh` then `power-breakdown.sh` | yes | 3 min |
| Disk writing constantly | `io-hunt.sh` | yes | 40 s |
| Logs / diagnostics folder huge | `log-spam.sh` | yes | 60 s |
| Wi-Fi connected but nothing works | `wifi-doctor.sh` | no | 15 s |
| Full health check | `mac-sleepcheck.sh` | yes | 90 s |
| Finder pegged at high CPU | `finder-fix.sh` | no | 10 s |
| Phantom / ghost displays | `display-audit.sh` | **yes** | 20 s |

**Golden rule:** run the diagnostic, read it, *then* run the fix.

---

## The scripts

### Diagnose

| Script | What it does |
|---|---|
| `mac-sleepcheck.sh` | Full health report: power settings, sleep-blocking assertions, sleep/wake history with per-block battery drain, battery health, thermal, live resources, energy ranking |
| `mac-hotspot.sh` | **The one that matters.** `sample`s every process above 3% CPU and prints the hot stack frames — tells you *why*, not just *which* |
| `sleep-recent.sh` | Last N hours of sleep: duration, drain %/hr, dark-wake count, and **what woke it** |
| `watts.sh` | Real battery draw, measured two independent ways over a long window |
| `sleeptest.sh` | Short lid-closed drain test using the mAh counter (finer than the % gauge) |
| `sleep-drain.py` | Standalone drain analyser: `pmset -g log \| python3 sleep-drain.py` |
| `power-breakdown.sh` | Splits total draw into SoC vs display vs radios vs SSD |
| `io-hunt.sh` | Which process is writing to disk, and to which files |
| `log-spam.sh` | What is flooding the unified log, with the actual repeated messages |
| `display-audit.sh` | Physical displays vs WindowServer's compositor pipelines; finds phantoms |
| `bt-findmy.sh` | Why `searchpartyd`/`locationd` are busy; paired Bluetooth inventory |
| `wifi-doctor.sh` | Layer-by-layer Wi-Fi diagnosis (radio → DHCP → route → VPN → DNS → portal) |

### Fix — all reversible

| Script | What it fixes |
|---|---|
| `finder-fix.sh --apply` | Finder's recursive folder-sizing loop (a saved setting reboots don't clear) |
| `io-fix.sh --apply` | `talagentd` window-state churn; thins Time Machine local snapshots |
| `suggest-off.sh --apply` | Siri Suggestions / Proactive (`suggestd`, `duetexpertd`, `coreduetd`) |
| `vpn-cleanup.sh --disable` | Stops a VPN daemon **and keeps it stopped at boot** |
| `wd-remove.sh --remove` | Removes Western Digital Discovery / Desktop cleanly |
| `wifi-doctor.sh --fix` | Escalating Wi-Fi repair, least invasive first |

Fix scripts quarantine to `~/Downloads/_*_backup/` with a generated `restore.sh`.
**Nothing is ever deleted.**

---

## Documentation

- **[docs/GUIDE.md](docs/GUIDE.md)** — every script in detail: what, why, how, what to read first
- **[docs/METHOD.md](docs/METHOD.md)** — how to find a root cause on any Mac. The transferable part
- **[docs/GOTCHAS.md](docs/GOTCHAS.md)** — macOS measurement traps that produce confident nonsense
- **[docs/SAMPLE-REPORT.md](docs/SAMPLE-REPORT.md)** — annotated real output: what each section means and which numbers lie
- **[docs/CASE-STUDY.md](docs/CASE-STUDY.md)** — a real end-to-end investigation, including every wrong turn

---

## Routine use

```bash
# every morning after a night on battery
sleep-recent.sh                 # want: <0.5 %/hr, <1 dark wake/hr, no failures

# weekly
sudo mac-sleepcheck.sh          # want: swap 0.00M, no process >10% of a core cumulative

# when it feels slow or hot
sudo mac-hotspot.sh
```

---

## What "good" looks like

| Metric | Healthy |
|---|---|
| Sleep drain, lid closed on battery | **0.2–0.5 %/hr** (1–4% over 8 h) |
| Dark wakes while asleep | **< 1 per hour** |
| Swap used | **0.00 MB** |
| SoC power (CPU+GPU+ANE) idle | **< 1 W** |
| Total draw, screen on, light use | **3–6 W** |
| Mach ports, any one process | **< 5,000** (>20,000 is a leak) |
| TCP `CLOSE_WAIT` / `FIN_WAIT_1` | **low single digits** |
| Sleep/wake failures in 7 days | **0** |

---

## Safety

- Read-only unless you pass `--apply`, `--fix`, `--remove` or `--disable`
- Fixes move files to a backup folder and write a `restore.sh`
- Nothing is uploaded, transmitted, or logged anywhere
- Reports are written to `~/Downloads/` — **they contain hostnames, process lists, and
  network endpoints. Review before sharing one.**

---

## Contributing

These were written against macOS 26 on Apple Silicon. Key names and log formats move
between releases — `DisplaySets`, assertion strings and `pmset -g log` wording have all
changed before. Issues and PRs welcome, especially version-specific fixes.

## License

MIT — see [LICENSE](LICENSE).
