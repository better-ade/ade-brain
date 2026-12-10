#!/bin/bash
# story T2: make_hub's PATH hides a live session on the machine from bin/work, and leaves `ps -p` calls alone
. "$(dirname "$0")/helpers.sh"
make_hub
(cd "$HUB" && bin/new projects/demo >/dev/null)
R="$(mktemp -d)/demo-code"; mkdir -p "$R" && git -C "$R" init -q
printf '| demo-code | %s | main | Owner | none |\n' "$R" >> "$HUB/projects/demo/ACCESS.md"
(cd "$HUB" && bin/setup >/dev/null)
S="$(mktemp -d)"; spid=""
trap '[ -n "$spid" ] && kill "$spid" 2>/dev/null' EXIT

t2_live_session_hidden() {
  printf '#!/bin/bash\nsleep 60\n' > "$S/claude"; chmod +x "$S/claude"
  "$S/claude" --remote-control demo & spid=$!
  sleep 0.5
  # the stand-in is really in the real process list, so the test proves the filter and not an absent process
  /bin/ps -axww -o pid=,command= | grep -F -- "--remote-control demo" | grep -q "^ *$spid " || fail "stand-in not running"
  (cd "$HUB" && WORK_DRY=1 bin/work projects/demo >/dev/null 2>&1); assert_eq "$?" "0" "work ignores a live session"
  kill "$spid" 2>/dev/null; wait "$spid" 2>/dev/null; spid=""
}

t2_pid_calls_pass_through() {
  local want got first real
  first="$(command -v ps)"; grep -q T2-PS-STANDIN "$first" 2>/dev/null || fail "make_hub's PATH has no ps stand-in first ($first)"
  real=/bin/ps; [ -x "$real" ] || real=/usr/bin/ps
  want="$("$real" -p $$ -o command= 2>&1)"
  got="$(ps -p $$ -o command= 2>&1)"
  [ -n "$got" ] || fail "ps -p printed nothing"
  assert_eq "$got" "$want" "ps -p passes through"
}

# the stand-in runs no command through PATH: test_keys shims every command (grep included) with one that runs
# `ps -o command= -p $PPID`, so a stand-in that called grep would loop. Each shim here stops at depth 5 (marker file).
t2_no_path_tools() {
  local SH M c r want got
  SH="$(mktemp -d)"; M="$SH/runaway"; : > "$M"
  for c in grep awk sed cat; do r="$(type -P "$c")"
    printf '#!/bin/bash\nd="${T2_DEPTH:-0}"\nif [ "$d" -gt 5 ] || [ -s %q ]; then echo "$0" >> %q; exit 2; fi\nexport T2_DEPTH=$((d + 1))\nps -o command= -p $PPID >/dev/null 2>&1\nexec %q "$@"\n' \
      "$M" "$M" "$r" > "$SH/$c"; chmod +x "$SH/$c"; done
  real=/bin/ps; [ -x "$real" ] || real=/usr/bin/ps
  got="$(PATH="$SH:$PATH" perl -e 'alarm 15; exec @ARGV' ps -axww -o pid=,command= 2>&1)"
  [ ! -s "$M" ] || fail "the stand-in called a PATH tool (shim depth passed 5)"
  [ -z "$(grep -F -- "--remote-control" <<<"$got")" ] || fail "full list still shows a --remote-control line"
  [ -n "$got" ] || fail "full list printed nothing"
  want="$("$real" -p $$ -o command= 2>&1)"; got="$(PATH="$SH:$PATH" perl -e 'alarm 15; exec @ARGV' ps -p $$ -o command= 2>&1)"
  assert_eq "$got" "$want" "ps -p under shimmed tools"
  [ ! -s "$M" ] || fail "the stand-in called a PATH tool (shim depth passed 5)"
}

# one test by name (bash tests/test_helpers_ps.sh t2_pid_calls_pass_through), or both
if [ -n "${1:-}" ]; then "$1"; else t2_live_session_hidden; t2_pid_calls_pass_through; t2_no_path_tools; fi
echo ok
