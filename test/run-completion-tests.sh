#!/usr/bin/env bash
# Run the TAB completion tests inside a real Doom session (needs tmux).
set -eu
dir=$(cd "$(dirname "$0")" && pwd)
report=$(mktemp)
socket="completion-test-$$"
trap 'tmux -L "$socket" kill-server 2>/dev/null || true; rm -f "$report"' EXIT

tmux -L "$socket" new-session -d -x 140 -y 40 \
  "COMPLETION_TEST_REPORT='$report' emacs -nw -l '$dir/completion-test.el'"

for _ in $(seq 90); do
  grep -q '^DONE' "$report" && break
  sleep 1
done

cat "$report"
grep -q "^DONE" "$report" || tmux -L "$socket" capture-pane -p | tail -15
grep -q '^DONE .* unexpected=0$' "$report"
