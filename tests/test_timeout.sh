#!/bin/bash
# _timeout_fallback (bin/lib.sh, story TF1): the timeout of a Mac without GNU coreutils. Called by name, so it is tested
# on every machine, also where `timeout` is GNU's.
. "$(dirname "$0")/helpers.sh"
. "$REPO/bin/lib.sh"
F="$(mktemp -d)"
# a command that waits for a child and ends as soon as the child is killed; $1 is how long, $2 a file for both PIDs
cat > "$F/waits.sh" <<'S'
#!/bin/bash
sleep "$1" </dev/null >/dev/null 2>&1 & c=$!
[ -n "${2:-}" ] && echo "$$ $c" > "$2"
wait "$c"
S
chmod +x "$F/waits.sh"
# slow_pkill: the watcher's pkill (one subshell down, not the caller's own) takes 0.5 s more, so the command is gone and
# the caller is trying to stop the watcher while it is still halfway (the caller's pkill ends only one of the sleeps)
slow_pkill() { SLOW_FROM=$BASH_SUBSHELL
  pkill() { command pkill "$@"; local r=$? i
    if [ "$BASH_SUBSHELL" -gt "$SLOW_FROM" ]; then for i in 1 2 3 4 5; do sleep 0.1; done; fi; return "$r"; }; }

deadline_is_124() { (
  slow_pkill; _timeout_fallback 1 "$F/waits.sh" 60; assert_eq "$?" 124 "a command past its deadline, slow watcher"
) 2>/dev/null || fail "deadline_is_124: a killed command did not return 124"; }

deadline_under_load() {
  local i out
  out="$(for i in $(seq 1 40); do ( _timeout_fallback 1 "$F/waits.sh" 60; echo "$?" ) & done 2>/dev/null; wait)"
  assert_eq "$(printf '%s\n' "$out" | sort | uniq -c | tr -s ' ' | sed 's/^ //')" "40 124" "40 at once past the deadline"
}

in_time_keeps_status() {
  local s out rc
  s=$SECONDS
  _timeout_fallback 30 true; assert_eq "$?" 0 "a quick command"
  _timeout_fallback 30 bash -c 'exit 7'; assert_eq "$?" 7 "a quick failing command"
  out="$(_timeout_fallback 30 bash -c 'sleep 0.3; echo said; exit 7')"; rc=$?
  assert_eq "$rc/$out" "7/said" "status and output of a command that ends in time"
  ( slow_pkill; _timeout_fallback 30 bash -c 'sleep 0.3; exit 7' ); assert_eq "$?" 7 "ends in time, slow watcher"
  [ $((SECONDS - s)) -lt 15 ] || fail "in_time_keeps_status: the caller waited for the deadline ($((SECONDS - s)) s)"
}

deadline_kills_children() {
  local p n=0
  _timeout_fallback 1 "$F/waits.sh" 60 "$F/pids" 2>/dev/null; assert_eq "$?" 124 "the deadline passed"
  [ "$(wc -w < "$F/pids" | tr -d ' ')" = 2 ] || fail "deadline_kills_children: the PIDs were not recorded"
  for p in $(cat "$F/pids"); do
    n=0; while kill -0 "$p" 2>/dev/null && [ "$n" -lt 20 ]; do sleep 0.1; n=$((n + 1)); done
    kill -0 "$p" 2>/dev/null && { kill "$p"; fail "deadline_kills_children: process $p still runs"; }
  done
  n=$SECONDS; _timeout_fallback 1 sleep 12 2>/dev/null; assert_eq "$?" 124 "a command with no child"
  [ $((SECONDS - n)) -lt 10 ] || fail "deadline_kills_children: a command with no child ran on ($((SECONDS - n)) s)"
}

bad_deadline_still_stops() {
  local s=$SECONDS
  _timeout_fallback 2sec sleep 12 2>/dev/null; assert_eq "$?" 124 "a deadline sleep does not take"
  [ $((SECONDS - s)) -lt 10 ] || fail "bad_deadline_still_stops: the command ran with no limit ($((SECONDS - s)) s)"
}

deadline_is_124; deadline_under_load; in_time_keeps_status; deadline_kills_children; bad_deadline_still_stops
rm -rf "$F"
echo ok
