#!/bin/bash
# sleep-recent.sh - how did lid-closed sleep on battery go recently?
#   bash ~/mac-perf-toolkit/bin/sleep-recent.sh          # last 12 h
#   bash ~/mac-perf-toolkit/bin/sleep-recent.sh 48       # last 48 h
set -u
export SR_HOURS="${1:-12}"
pmset -g log 2>/dev/null > /tmp/sr-pmlog.txt
python3 "$(dirname "$0")/sleep-recent-parse.py" /tmp/sr-pmlog.txt
