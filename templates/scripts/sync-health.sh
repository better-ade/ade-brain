#!/bin/bash
# Hub auto-sync health, read-only. Reads the log of `bin/sync --auto` (the launchd sync job, every 30 min).
# Copy to <folder>/monitors.d/sync-health.sh (bin/monitor runs it). Log: $AGENT_SYNC_LOG, or the first argument, or its own hub's (state_dir
# in that hub's bin/lib.sh), or, outside a hub, the newest ~/.agent-hub/*/logs/sync.log.
# One ALERT per run, the more specific first:
#  1. the last 2+ runs in a row failed ("failed:" / "refused:"): count, first failure time, and the blocking file and rule
#     only if bin/sync logged "blocked by gitleaks: <file>:<line> rule <id>" right before the LATEST failure (never a value);
#  2. no good run ("synced:" / "synced after rebase:" / "nothing to sync") for over 2 h (stuck on skips, launchd not running): "no successful run since <ts|never> (N min)".
# "skipped:", "removed stale lock" and gitleaks's own output lines are neutral for 1. Quiet when healthy: one status line only.
LOG="${AGENT_SYNC_LOG:-${1:-}}"
LIB="$(cd "$(dirname "$0")/../../.." 2>/dev/null && pwd)/bin/lib.sh"   # <hub>/projects/<x>/monitors.d/ -> <hub>/bin/lib.sh
[ -n "$LOG" ] || [ ! -f "$LIB" ] || LOG="$(. "$LIB"; echo "$(state_dir)/logs/sync.log")"
[ -n "$LOG" ] || LOG="$(ls -t "$HOME"/.agent-hub/*/logs/sync.log 2>/dev/null | head -1)"
NOW="$(date -u +%Y-%m-%dT%H:%MZ)"
[ -r "$LOG" ] || { echo "$NOW | sync log not found"; exit 0; }
r="$(awk '
  $1 !~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]+Z$/ { next }
  $2 == "failed:" || $2 == "refused:" { if (!n) first = $1; n++; blk = pend; pend = ""; next }
  $2 == "blocked" && $3 == "by" && $4 == "gitleaks:" { pend = $0; sub(/^[^ ]+ blocked by gitleaks: /, "", pend); next }
  { pend = "" }
  $2 == "synced:" || ($2 == "synced" && $3 == "after") || ($2 == "nothing" && $3 == "to") { n = 0; first = ""; blk = ""; ok = $1 }
  END { printf "%d|%s|%s|%s\n", n, first, blk, ok }
' "$LOG")"
IFS='|' read -r n first blk ok <<< "$r"
epoch() { date -ju -f "%Y-%m-%dT%H:%M:%SZ" "$1" +%s 2>/dev/null || date -u -d "$1" +%s 2>/dev/null; }
if [ "${n:-0}" -ge 2 ]; then
  echo "$NOW | sync failing: $n runs"
  echo "ALERT hub auto-sync failed $n runs in a row, first failure $first${blk:+; blocked by $blk}"
elif [ -z "$ok" ]; then
  echo "$NOW | sync: no good run"; echo "ALERT hub auto-sync: no successful run since never"
else
  age=$(( ( $(date -u +%s) - $(epoch "$ok") ) / 60 ))
  if [ "$age" -gt 120 ]; then echo "$NOW | sync stale"; echo "ALERT hub auto-sync: no successful run since $ok ($age min)"
  else echo "$NOW | sync ok ($n failed in a row)"; fi
fi
exit 0
