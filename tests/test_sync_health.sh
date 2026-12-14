#!/bin/bash
# sync-health monitor (fake logs: 0, 1, 2+ failures, recovery, noise) and bin/sync --auto naming the gitleaks file + rule.
. "$(dirname "$0")/helpers.sh"
M="$REPO/templates/scripts/sync-health.sh"; T="$(mktemp -d)"; L="$T/sync.log"; export AGENT_SYNC_LOG="$L"
F="commit refused (pre-commit hook, or the index was busy), 3 file(s) left uncommitted"
run() { "$M" > "$T/out" 2>&1; [ -z "${DBG:-}" ] || cat "$T/out"; }
ago() { date -u -v-"$1"M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$1 minutes ago" +%Y-%m-%dT%H:%M:%SZ; }
# 0 failures: healthy and quiet (last good run 10 min ago)
printf '%s synced: abc (2 file(s))\n' "$(ago 40)" > "$L"; printf '%s nothing to sync\n' "$(ago 10)" >> "$L"; run
grep -q '^ALERT' "$T/out" && fail "alert with 0 failures"; assert_contains "$T/out" "sync ok (0 failed" "0 failures status"
# 1 failure: still quiet
printf '%s failed: %s\n' "$(ago 5)" "$F" >> "$L"; run
grep -q '^ALERT' "$T/out" && fail "alert with 1 failure"
# 2 failures (skipped/noise between do not break the run): alert with count + first time
printf '2026-12-11T11:00:00Z skipped: another sync is running\nleaked-output-line without timestamp\n2026-12-11T11:30:00Z failed: %s\n' "$F" >> "$L"; run
assert_contains "$T/out" "ALERT hub auto-sync failed 2 runs in a row, first failure 20" "2 failures alert"
# more failures + a refused run + blocking file/rule
printf '2026-12-11T12:00:01Z failed: %s\n2026-12-11T12:30:00Z refused: other\n2026-12-11T12:45:00Z blocked by gitleaks: notes/x.md:4 rule gcp-api-key\n2026-12-11T12:45:01Z failed: %s\n' "$F" "$F" >> "$L"; run
assert_contains "$T/out" "; blocked by notes/x.md:4 rule gcp-api-key" "5 failures, file and rule of the latest"
# recovered run: quiet again, count reset, old block forgotten
printf '%s synced: def (5 file(s))\n' "$(ago 20)" >> "$L"; run
grep -q '^ALERT' "$T/out" && fail "alert after recovery"; assert_contains "$T/out" "sync ok (0 failed" "recovered"
# new single failure after recovery stays quiet
printf '%s failed: %s\n' "$(ago 5)" "$F" >> "$L"; run; grep -q '^ALERT' "$T/out" && fail "alert for 1 failure after recovery"
# fix 2: gitleaks failure then a busy failure names no file (only the latest failure's cause)
printf '%s synced: ok\n%s blocked by gitleaks: a/b.md:2 rule x\n%s failed: %s\n%s failed: commit refused, index busy\n' "$(ago 90)" "$(ago 60)" "$(ago 60)" "$F" "$(ago 30)" > "$L"; run
assert_contains "$T/out" "ALERT hub auto-sync failed 2 runs in a row" "2 failures"; grep -q "blocked by" "$T/out" && fail "old gitleaks file named on a busy failure"
printf '%s synced: ok\n%s failed: %s\n%s blocked by gitleaks: a/b.md:2 rule x\n%s failed: %s\n' "$(ago 90)" "$(ago 60)" "$F" "$(ago 30)" "$(ago 30)" "$F" > "$L"; run
assert_contains "$T/out" "blocked by a/b.md:2 rule x" "latest failure names its file"
# fix 1: good run 3 h old followed only by skips alerts; 40 min old stays quiet; no good run at all says never
printf '%s synced: x\n%s skipped: git is busy (index.lock)\n%s skipped: another sync is running\n' "$(ago 180)" "$(ago 60)" "$(ago 30)" > "$L"; run
grep -q "^ALERT hub auto-sync: no successful run since 20.*Z (1[0-9][0-9] min)" "$T/out" || { cat "$T/out"; fail "stale good run not alerted"; }
[ "$(grep -c '^ALERT' "$T/out")" = 1 ] || fail "more than one ALERT"
printf '%s synced: x\n%s skipped: git is busy (index.lock)\n' "$(ago 40)" "$(ago 10)" > "$L"; run
grep -q '^ALERT' "$T/out" && fail "alert for a 40 min old good run"
: > "$L"; run; assert_contains "$T/out" "ALERT hub auto-sync: no successful run since never" "empty log"
printf '%s skipped: git is busy\n' "$(ago 10)" > "$L"; run; assert_contains "$T/out" "since never" "only skips, never"
# consecutive-failure alert wins over stale (one ALERT)
printf '%s synced: x\n%s failed: %s\n%s failed: %s\n' "$(ago 300)" "$(ago 200)" "$F" "$(ago 100)" "$F" > "$L"; run
[ "$(grep -c '^ALERT' "$T/out")" = 1 ] && assert_contains "$T/out" "failed 2 runs in a row" "specific alert wins" || fail "double alert"
# a push after a rebase is a good run too
printf '%s failed: %s\n%s synced after rebase: abc x\n%s failed: %s\n' "$(ago 90)" "$F" "$(ago 60)" "$(ago 30)" "$F" > "$L"; run
grep -q '^ALERT' "$T/out" && fail "alert after a run synced by a rebase: $(cat "$T/out")"; assert_contains "$T/out" "sync ok (1 failed" "synced after rebase counts as good"
# missing log: no alert
rm -f "$L"; run; grep -q '^ALERT' "$T/out" && fail "alert with no log"; assert_contains "$T/out" "sync log not found" "missing log"
# bin/sync --auto: a gitleaks-blocked commit logs file + rule, never the value
if command -v gitleaks >/dev/null && command -v jq >/dev/null; then
  make_hub; L="$AGENT_SYNC_LOG"; cd "$HUB"; git config core.hooksPath .githooks; git add -A >/dev/null 2>&1; git commit -q --no-verify -m base
  k="AKIA""ZQ3DOSBSRNLJ6ZBW"; s="9fXvPj2LsZqk1Wm8""RtYb3Nc7Hd5Ea0Ug4Ko6Ti2s"
  printf 'aws_access_key_id = %s\naws_secret_access_key = %s\n' "$k" "$s" > memory/leak.txt
  bin/sync --auto; [ "$?" != 0 ] || fail "blocked sync exited 0"
  assert_contains "$AGENT_SYNC_LOG" "blocked by gitleaks: memory/leak.txt:1 rule aws-access-token" "file and rule logged"
  grep -q "$k\|$s" "$AGENT_SYNC_LOG" && fail "secret value in log"
  assert_contains "$AGENT_SYNC_LOG" "failed: commit refused" "failure still logged"
  rm memory/leak.txt; echo ok >> memory/MEMORY.md; bin/sync --auto; grep -q "blocked by gitleaks" <(tail -1 "$AGENT_SYNC_LOG") && fail "stale block on clean run"
fi
# in a hub's monitors.d, with two hubs on the machine: this hub's own log, not the newest one
make_hub; mkdir -p "$HUB/projects/acme/monitors.d" "$T/home/.agent-hub/hub/logs" "$T/home/.agent-hub/other/logs"; cp "$M" "$HUB/projects/acme/monitors.d/"
printf 'HUB_NAME=hub\n' > "$HUB/hub.conf"; printf '%s synced: x\n' "$(ago 300)" > "$T/home/.agent-hub/hub/logs/sync.log"
touch -t 202601010000 "$T/home/.agent-hub/hub/logs/sync.log"; printf '%s synced: x\n' "$(ago 5)" > "$T/home/.agent-hub/other/logs/sync.log"
env -u AGENT_SYNC_LOG -u AGENT_STATE -u HUB HOME="$T/home" "$HUB/projects/acme/monitors.d/sync-health.sh" > "$T/out" 2>&1
assert_contains "$T/out" "ALERT hub auto-sync: no successful run since 20" "another hub's fresh log hides this hub's stale sync"
echo ok
