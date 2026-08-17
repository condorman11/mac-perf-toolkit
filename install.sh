#!/bin/bash
# Adds this toolkit's bin/ to your PATH.
set -eu
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/bin"
chmod +x "$D"/*.sh "$D"/*.py 2>/dev/null || true
RC="$HOME/.zshrc"; [ -n "${BASH_VERSION:-}" ] && [ -f "$HOME/.bash_profile" ] && RC="$HOME/.bash_profile"
if grep -qF "$D" "$RC" 2>/dev/null; then
  echo "already on PATH in $RC"
else
  printf '\n# mac-perf-toolkit\nexport PATH="%s:$PATH"\n' "$D" >> "$RC"
  echo "added to $RC — run: source $RC"
fi
echo
echo "scripts installed:"; ls -1 "$D" | sed 's/^/  /'
echo
echo "start with:  sudo mac-sleepcheck.sh      (full health report)"
echo "         or: sleep-recent.sh             (how did last night go)"
