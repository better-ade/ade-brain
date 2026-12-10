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

# one test by name (bash tests/test_helpers_ps.sh t2_pid_calls_pass_through), or both
if [ -n "${1:-}" ]; then "$1"; else t2_live_session_hidden; t2_pid_calls_pass_through; fi
echo ok
