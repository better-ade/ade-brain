#!/bin/bash
# bin/chat (story C5): the hub's orchestrator with its channels (Telegram first). Fake claude, fake security, no network.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"; stub_security; export AGENT_STATE="$(mktemp -d)"
K="123456789:TEST-telegram-token-VALUE-abc"
export AGENT_LAUNCHAGENTS="$(mktemp -d)"; FAKE="$(mktemp -d)"; mkdir -p "$FAKE/bin" "$FAKE/rec"; export FAKE_REC="$FAKE/rec"
# the fake claude records its folder, argv and environment (outside the hub and its state dir). Like the plugin, it
# reads the token from its state folder's .env and writes bot.pid (not with FAKE_NOBOT); a child prints its environment.
cat > "$FAKE/bin/claude" <<'STUB'
#!/bin/bash
pwd -P > "$FAKE_REC/pwd"; printf '%s\n' "$@" > "$FAKE_REC/argv"
printf '%s' "${TELEGRAM_BOT_TOKEN:-}" > "$FAKE_REC/envtoken"; printf '%s' "${TELEGRAM_STATE_DIR:-}" > "$FAKE_REC/statedir"
printf '%s' "${CLAUDE_CONFIG_DIR:-}" > "$FAKE_REC/configdir"; d="${TELEGRAM_STATE_DIR:-/nonexistent}"
if [ -f "$d/.env" ]; then python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777)[2:])' "$d/.env" > "$FAKE_REC/envmode"; sed -n 's/^TELEGRAM_BOT_TOKEN=//p' "$d/.env" > "$FAKE_REC/filetoken"; fi
bash -c env > "$FAKE_REC/childenv"
[ -n "${FAKE_NOBOT:-}${FAKE_BOT_AFTER:-}" ] || echo $$ > "$d/bot.pid"
# FAKE_BOT_AFTER=<n> (story K3): the plugin starts late, after n ticks of the stand-in clock, then reads the .env
if [ -n "${FAKE_BOT_AFTER:-}" ]; then i=0; while [ "$(wc -c < "$FAKE_TICKS" | tr -d ' ')" -lt "$FAKE_BOT_AFTER" ]; do
    i=$((i+1)); [ "$i" -lt 600 ] || break; "$REAL_SLEEP" 0.05; done
  [ ! -f "$d/.env" ] || sed -n 's/^TELEGRAM_BOT_TOKEN=//p' "$d/.env" > "$FAKE_REC/latetoken"; echo $$ > "$d/bot.pid"; fi
# FAKE_STDIN: whether its stdin is still open after 2 s (open), or ended (eof); Python, as Bash 3.2's read -t says 1 for both
[ -z "${FAKE_STDIN:-}" ] || python3 -c 'import os, select; r = select.select([0], [], [], 2)[0]
print("open" if not r else ("eof" if not os.read(0, 1) else "data"))' > "$FAKE_REC/stdin"
echo SESSION-OUTPUT-MARKER
[ -z "${FAKE_SLEEP:-}" ] || sleep "$FAKE_SLEEP"
exit 0
STUB
printf '#!/bin/bash\nexit 0\n' > "$FAKE/bin/bun"
printf '#!/bin/bash\necho "$*" >> "$FAKE/launchctl.log"\nexit 0\n' > "$FAKE/bin/launchctl"
chmod +x "$FAKE/bin/claude" "$FAKE/bin/bun" "$FAKE/bin/launchctl"; export FAKE PATH="$FAKE/bin:$PATH"
# the stand-in clock (story K3): on PATH only for fast_start, where each half-second tick of the .env watcher costs
# nothing and is counted in $FAKE/ticks, so the old 60 s (120 ticks) and the 15-minute cap (1800) are counted, not waited
export REAL_SLEEP="$(command -v sleep)"; mkdir -p "$FAKE/clock"
# (FAKE_SLOW_TICKS: each tick takes 2 s instead, so only the wall clock can hold the cap)
printf '#!/bin/bash\n[ "$1" != 0.5 ] || [ -z "${FAKE_SLOW_TICKS:-}" ] || exec "$REAL_SLEEP" 2\nif [ "$1" = 0.5 ] && [ -n "${FAKE_TICKS:-}" ]; then printf . >> "$FAKE_TICKS"; exit 0; fi\nexec "$REAL_SLEEP" "$@"\n' > "$FAKE/clock/sleep"
chmod +x "$FAKE/clock/sleep"
unset TELEGRAM_BOT_TOKEN TELEGRAM_STATE_DIR HUB_CHAT HUB_CHANNELS HUB_CHAT_MODE CLAUDE_CONFIG_DIR
CH="$AGENT_STATE/channels/telegram"
# access state as the plugin keeps it after pairing; a start without a terminal needs allowlist and no groups
# (the groups default is set apart: Bash 3.2 keeps the backslash in "${3:-{\}}", Bash 5 drops it)
access() { local g="${3:-}"; [ -n "$g" ] || g='{}'; mkdir -p "$1"
  printf '{"dmPolicy": "%s", "allowFrom": ["99887766"], "groups": %s}\n' "$2" "$g" > "$1/access.json"
  python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$1/access.json" 2>/dev/null || fail "the access.json fixture is not JSON [$(cat "$1/access.json")]"; }
access "$CH" allowlist
reset_rec() { rm -f "$FAKE_REC"/*; }
launched() { [ -f "$FAKE_REC/argv" ]; }
arg_after() { awk -v f="$1" 'p{print; exit} $0==f{p=1}' "$FAKE_REC/argv"; }
wait_for() { local i=0; while ! eval "$1"; do i=$((i+1)); [ $i -lt 100 ] || return 1; sleep 0.1; done; }
# start_within <s>: bin/chat start without a terminal must return within s seconds; past that it is stopped (never a hang)
start_within() { local i=0 p; bin/chat start </dev/null >/dev/null 2>&1 & p=$!
  while kill -0 "$p" 2>/dev/null; do i=$((i+1)); [ "$i" -lt $(($1 * 10)) ] || { kill "$p" 2>/dev/null; return 124; }; sleep 0.1; done
  wait "$p"; }
PIDF="$AGENT_STATE/chat/chat.pid"

# the state no check makes for itself: the bot token, stored as the owner stores it (story T1: a check run on its own)
store_token() { printf '%s\n' "$K" | bin/keys set telegram >/dev/null 2>&1; }

start_launches_channel_session() {
  store_token || fail "bin/keys set telegram"
  bin/secret --has telegram-bot-token || fail "the token is stored as telegram-bot-token"
  bin/keys | grep -E '^telegram ' | grep -q stored || fail "bin/keys lists telegram as stored [$(bin/keys)]"
  reset_rec; bin/chat start </dev/null >"$FAKE/out" 2>&1 || fail "start [$(cat "$FAKE/out")]"
  launched || fail "start launched nothing"
  assert_eq "$(arg_after --channels)" "plugin:telegram@claude-plugins-official" "the telegram channel is attached"
  assert_eq "$(cat "$FAKE_REC/pwd")" "$(cd "$HUB" && pwd -P)" "runs at the hub root"
  assert_eq "$(arg_after --permission-mode)" "auto" "a bot locked to the owner runs in auto mode by default (mode_follows_lock has the rest)"
  assert_eq "$(cat "$FAKE_REC/configdir")" "$CLAUDE_HOME" "the hub's Claude config dir (not ~/.claude) is passed on"
  assert_eq "$(arg_after --remote-control)" "hub" "Remote Control on, named after the orchestrator"
  grep -q dangerously "$FAKE_REC/argv" && fail "skip-permissions reached claude"
  echo 'HUB_WORK_MODE=acceptEdits' > hub.conf; reset_rec; bin/chat start </dev/null >/dev/null 2>&1 || fail "start, work mode set"
  assert_eq "$(arg_after --permission-mode)" "auto" "HUB_WORK_MODE is not the chat mode"
  echo 'HUB_CHAT_MODE=plan' > hub.conf; reset_rec; bin/chat start </dev/null >/dev/null 2>&1 || fail "start in plan mode"
  assert_eq "$(arg_after --permission-mode)" "plan" "HUB_CHAT_MODE sets the mode"
  printf 'HUB_ORCHESTRATOR=desk\n' > hub.conf; reset_rec; bin/chat start </dev/null >/dev/null 2>&1 || fail "start named"
  assert_eq "$(arg_after --remote-control)" "desk" "HUB_ORCHESTRATOR names the session"
  local m; for m in opus sonnet claude-opus-5-5 'opus[1m]' us.anthropic.claude-opus-5-5:0; do
    printf 'HUB_MODEL=%s\n' "$m" > hub.conf; reset_rec; bin/chat start </dev/null >"$FAKE/out" 2>&1 || fail "start with HUB_MODEL=$m [$(cat "$FAKE/out")]"
    assert_eq "$(arg_after --model)" "$m" "HUB_MODEL=$m reaches claude as --model"; done
  for m in -x 'a b' 'a;b' '$(x)' 'a|b'; do
    printf "HUB_MODEL='%s'\n" "$m" > hub.conf; reset_rec; bin/chat start </dev/null >"$FAKE/out" 2>&1 && fail "HUB_MODEL=$m is refused"
    grep -q "bad HUB_MODEL" "$FAKE/out" || fail "HUB_MODEL=$m says bad HUB_MODEL [$(cat "$FAKE/out")]"; launched && fail "HUB_MODEL=$m launched nothing"; done
  printf 'HUB_ORCHESTRATOR="-x"\n' > hub.conf; reset_rec; bin/chat start </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "a bad orchestrator name"
  launched && fail "a bad orchestrator name launched"; rm -f hub.conf
  # the plugin runs on bun: none on PATH refuses before launch
  NS="$(mktemp -d)"; for c in bash sh dirname basename sed grep awk tr cat python3 git ps date mkdir chmod rm wc id sleep stat script env cut head; do
    ln -s "$(command -v "$c")" "$NS/$c"; done; ln -s "$FAKE/bin/claude" "$NS/claude"; ln -s "$(dirname "$STORE")/security" "$NS/security"
  NB="$(mktemp -d)"; reset_rec; out=$(HOME="$NB" PATH="$NS" bin/chat start </dev/null 2>&1); assert_eq "$?" "1" "no bun"; rm -rf "$NB"
  echo "$out" | grep -q "ade setup --tools" || fail "the refusal says how to install bun [$out]"; launched && fail "launched without bun"
  # bun in ~/.bun/bin but not on PATH (bun's own installer, before a new terminal): found there, as ade does
  NB="$(mktemp -d)"; mkdir -p "$NB/.bun/bin"; cp "$FAKE/bin/bun" "$NB/.bun/bin/bun"
  reset_rec; out=$(HOME="$NB" PATH="$NS" bin/chat start </dev/null 2>&1) || fail "bun in ~/.bun/bin only [$out]"
  launched || fail "launched with bun from ~/.bun/bin"; rm -rf "$NB"
  # the session's own output never reaches the log without a terminal; bin/chat's own lines do
  reset_rec; bin/chat start </dev/null >"$FAKE/log" 2>&1 || fail "start, logged"
  grep -q SESSION-OUTPUT-MARKER "$FAKE/log" && fail "the session's output is in the log"; grep -q "^chat:" "$FAKE/log" || fail "bin/chat's line is in the log"
  true
}

token_short_lived_file() {
  reset_rec; rm -f "$CH/.env"; bin/chat start </dev/null >"$FAKE/out" 2>&1 || fail "start"
  assert_eq "$(cat "$FAKE_REC/filetoken")" "$K" "the plugin reads the token from its state folder's .env"
  assert_eq "$(cat "$FAKE_REC/envmode")" "600" "the .env is 0600"
  assert_eq "$(cat "$FAKE_REC/envtoken")" "" "the token is not in the session's environment"
  grep -qF "$K" "$FAKE_REC/childenv" && fail "a child of the session sees the token"
  grep -qF "$K" "$FAKE_REC/argv" && fail "the token is in claude's argv"
  grep -qF "$K" "$STORE.argv" && fail "the token is in a security argument"
  grep -qF "$K" "$FAKE/out" && fail "bin/chat printed the token"
  wait_for "[ ! -e '$CH/.env' ]" || fail "the .env was not deleted once the plugin wrote bot.pid"
  grep -rqF --exclude-dir=tests "$K" "$HUB" "$AGENT_STATE" "$CLAUDE_HOME" && fail "the token is left in a file (outside this test)"
  # no bot.pid: deleted after the time limit anyway
  reset_rec; FAKE_NOBOT=1 AGENT_CHAT_ENV_TTL=1 bin/chat start </dev/null >/dev/null 2>&1 || fail "start, no bot.pid"
  wait_for "[ ! -e '$CH/.env' ]" || fail "the .env outlived its time limit"
  # while it runs: no process argument or environment carries it
  reset_rec; FAKE_SLEEP=20 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!
  wait_for "[ -f '$FAKE_REC/argv' ]" || fail "the long session did not start"
  procs="$(ps -axwwe -o command=)"; case "$procs" in *"$K"*) fail "the token is in a running process's argv or environment" ;; esac
  bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null; true
}

missing_token_refuses() {
  bin/keys forget telegram >/dev/null 2>&1; reset_rec
  out=$(TELEGRAM_BOT_TOKEN=from-shell bin/chat start </dev/null 2>&1); assert_eq "$?" "1" "no token in the Keychain"
  echo "$out" | grep -q "run bin/keys set telegram" || fail "the refusal says how [$out]"
  launched && fail "launched without a Keychain token (a shell token is never used)"
  [ -e "$AGENT_STATE/chat/lock" ] && fail "a refused start kept the lock"
  printf '%s\n' "$K" | bin/keys set telegram >/dev/null 2>&1
}

skip_permissions_refused() {
  reset_rec; bin/chat start --dangerously-skip-permissions </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "the flag as an argument"
  bin/chat start --allow-dangerously-skip-permissions </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "the allow flag as an argument"
  for s in HUB_CHAT_MODE=bypassPermissions HUB_WORK_MODE=bypassPermissions 'HUB_CLAUDE="claude --dangerously-skip-permissions"'; do
    echo "$s" > hub.conf; bin/chat start </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "hub setting $s"; done
  printf '#!/bin/bash\nexec claude --dangerously-skip-permissions "$@"\n' > "$FAKE/bin/yolo"; chmod +x "$FAKE/bin/yolo"
  echo 'HUB_CLAUDE=yolo' > hub.conf; bin/chat start </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "a wrapper that skips permissions"
  echo 'HUB_CHAT_MODE=nonsense' > hub.conf; bin/chat start </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "an unknown mode"
  rm -f hub.conf; launched && fail "a refused start launched claude"; true
}

single_instance() {
  reset_rec; FAKE_SLEEP=30 bin/chat start </dev/null >/dev/null 2>&1 &
  wait_for "[ -f '$FAKE_REC/argv' ] && [ -s '$PIDF' ]" || fail "the session did not start"
  pid=$(awk '{print $1}' "$PIDF"); reset_rec
  out=$(bin/chat start </dev/null 2>&1); assert_eq "$?" "1" "a second start"
  echo "$out" | grep -qw "$pid" || fail "the refusal names the running pid $pid [$out]"
  launched && fail "a second session was launched"; true
}

stop_and_status() {
  pid=$(awk '{print $1}' "$PIDF"); : > "$AGENT_LAUNCHAGENTS/ai.agent-hub.hub.chat.plist"; rm -f "$FAKE/launchctl.log"
  out=$(bin/chat status 2>&1) || fail "status"
  echo "$out" | grep -q "not connected" && fail "a live bot.pid is a connected channel [$out]"
  echo "$out" | grep -q "groups: 0" || fail "status counts groups [$out]"
  echo "$out" | grep -q "running" || fail "status: running [$out]"; echo "$out" | grep -qw "$pid" || fail "status names the pid [$out]"
  echo "$out" | grep -q "since" || fail "status says since when [$out]"
  echo "$out" | grep -q "allowlist" || fail "status names the policy [$out]"
  echo "$out" | grep -qF "99887766" && fail "status showed a Telegram id"; echo "$out" | grep -qF "$K" && fail "status showed the token"
  bin/chat stop >/dev/null 2>&1 || fail "stop"
  kill -0 "$pid" 2>/dev/null && fail "stop returned while pid $pid still runs"; [ -e "$PIDF" ] && fail "stop left the pid file"
  grep -q "disable gui/$(id -u)/ai.agent-hub.hub.chat" "$FAKE/launchctl.log" || fail "stop disables the launchd job [$(cat "$FAKE/launchctl.log")]"
  rm -f "$AGENT_LAUNCHAGENTS/ai.agent-hub.hub.chat.plist"
  out=$(bin/chat status 2>&1); echo "$out" | grep -q "stopped" || fail "status after stop [$out]"
  bin/chat stop >/dev/null 2>&1 || fail "stop when stopped is fine"
  printf '{"dmPolicy": "123456 secret"}\n' > "$CH/access.json"
  out=$(bin/chat status 2>&1); echo "$out" | grep -q "123456" && fail "status repeated an unknown policy value [$out]"
  rm -f "$CH/access.json"; out=$(bin/chat status 2>&1)
  echo "$out" | grep -q "not paired" || fail "status without access state [$out]"
  access "$CH" allowlist '{"-100123": {}, "-100456": {}}'; out=$(bin/chat status 2>&1)
  echo "$out" | grep -q "groups: 2" || fail "status counts 2 groups [$out]"; echo "$out" | grep -q "100123" && fail "status showed a group id"
  access "$CH" allowlist
  # running, but the plugin has not connected (no live bot.pid newer than the session)
  reset_rec; rm -f "$CH/bot.pid"; FAKE_NOBOT=1 FAKE_SLEEP=30 bin/chat start </dev/null >/dev/null 2>&1 &
  wait_for "[ -f '$FAKE_REC/argv' ] && [ -s '$PIDF' ]" || fail "the session did not start"
  out=$(bin/chat status 2>&1); echo "$out" | grep -q "running, channel not connected" || fail "status without bot.pid [$out]"
  bin/chat stop >/dev/null 2>&1
  # a stale pid file (no such process, or not this hub's channel session) is not a running session, and stop spares it
  echo "1 2026-01-01T00:00Z" > "$PIDF"; bin/chat status | grep -q stopped || fail "pid 1 is not the chat session"
  sh -c 'sleep 30; :' x --channels y --remote-control other & f=$!; sleep 0.3; echo "$f 2026-01-01T00:00Z" > "$PIDF"
  bin/chat status | grep -q stopped || fail "another hub's channel session is not this one"
  bin/chat stop >/dev/null 2>&1; kill -0 "$f" 2>/dev/null || fail "stop killed another hub's process"; kill "$f" 2>/dev/null; rm -f "$PIDF"
}

start_lock_and_access() {
  L="$AGENT_STATE/chat/lock"; mkdir -p "$L"; sh -c 'sleep 30; :' bin/chat & f=$!; sleep 0.3; echo "$f" > "$L/pid"
  reset_rec; out=$(bin/chat start </dev/null 2>&1); assert_eq "$?" "1" "a start while another holds the lock"
  echo "$out" | grep -q "lock" || fail "the refusal names the lock [$out]"; launched && fail "launched past a held lock"
  [ -d "$L" ] || fail "a refused start removed another's lock"; kill "$f"; wait "$f" 2>/dev/null
  echo 999999 > "$L/pid"; reset_rec; bin/chat start </dev/null >/dev/null 2>&1 || fail "a stale lock is taken over"; launched || fail "stale lock: nothing launched"
  # without a terminal (launchd) only an allowlist with no groups starts; in a terminal pairing may run
  for a in "pairing" "allowlist|{\"-100123\": {}}" "disabled"; do g=""; case "$a" in *"|"*) g="${a#*|}" ;; esac; access "$CH" "${a%%|*}" "$g"
    reset_rec; out=$(bin/chat start </dev/null 2>&1); assert_eq "$?" "1" "no terminal, access [$a]"
    echo "$out" | grep -qi "allowlist" || fail "the refusal says allowlist [$out]"; launched && fail "launched with access [$a]"; done
  rm -f "$CH/access.json"; reset_rec; bin/chat start </dev/null >/dev/null 2>&1; assert_eq "$?" "1" "no terminal, not paired"
  access "$CH" pairing; reset_rec; in_pty bin/chat start </dev/null >/dev/null 2>&1; launched || fail "a terminal start while pairing"
  access "$CH" allowlist; rm -rf "$L"
}

# The chat mode with no HUB_CHAT_MODE: auto only once the bot is locked to the owner (dmPolicy allowlist, exactly one
# numeric user id in allowFrom, written as the plugin reads it, no groups), else manual with one line saying why.
# HUB_CHAT_MODE always wins. An unattended start (launchd) needs the same lock, so it refuses whatever is not locked.
mode_follows_lock() {
  # a scratch HOME: nothing in a real one (~/.bun, ~/.agent-hub, ~/.claude) can change the result
  local NH out f a; NH="$(mktemp -d)"; f="$CH/access.json"; rm -f hub.conf
  local LINE="chat: manual mode: the bot is not locked to you yet; in the session: /telegram:access policy allowlist"
  # go <how>: one start (nt: no terminal, as launchd; pty: in a terminal); its output in $out
  go() { reset_rec; if [ "$1" = pty ]; then out=$(HOME="$NH" in_pty bin/chat start </dev/null 2>&1); else out=$(HOME="$NH" bin/chat start </dev/null 2>&1); fi; }
  mode() { arg_after --permission-mode; }
  st() { out=$(HOME="$NH" bin/chat status 2>&1); }
  # not_locked <what> <the status reason>: an unattended start is refused; a terminal start is manual, with the line;
  # status gives the reason
  not_locked() { st; echo "$out" | grep -qx "mode: manual (not locked: telegram: $2; in the session: /telegram:access policy allowlist)" || fail "$1: the status reason [$out]"
    go nt; assert_eq "$?" "1" "$1: an unattended start is refused [$out]"; launched && fail "$1: launched unattended"
    go pty; launched || fail "$1: nothing launched in a terminal [$out]"; assert_eq "$(mode)" "manual" "$1"
    echo "$out" | grep -qF "$LINE" || fail "$1: the line saying why [$out]"; }
  one() { printf '{"dmPolicy": "allowlist", "allowFrom": [%s], "groups": {}}\n' "$1" > "$f"; }
  access "$CH" allowlist
  go nt; assert_eq "$(mode)" "auto" "locked, no terminal (the launchd start)"
  echo "$out" | grep -q "^chat: auto mode: the bot is locked to you" || fail "the start says auto mode in one line [$out]"
  echo "$out" | grep -qF "$LINE" && fail "a locked bot printed the manual line [$out]"
  echo "$out" | grep -qF "99887766" && fail "the start showed a Telegram id [$out]"
  grep -qiE "dangerously|bypass" "$FAKE_REC/argv" && fail "auto mode skipped permissions [$(cat "$FAKE_REC/argv")]"
  go pty; assert_eq "$(mode)" "auto" "locked, in a terminal"
  printf '{"dmPolicy": "allowlist", "allowFrom": ["99887766"]}\n' > "$f"; go nt; assert_eq "$(mode)" "auto" "no groups key"
  access "$CH" pairing; not_locked "policy pairing" "the policy is pairing"
  access "$CH" disabled; not_locked "policy disabled" "the policy is disabled"
  one ''; not_locked "an allowlist with nobody in it" "nobody is on the allowlist"
  printf '{"dmPolicy": "allowlist", "groups": {}}\n' > "$f"; not_locked "an allowlist with no allowFrom" "nobody is on the allowlist"
  printf '{"dmPolicy": "allowlist", "allowFrom": "99887766", "groups": {}}\n' > "$f"; not_locked "an allowFrom that is not a list" "nobody is on the allowlist"
  # the older policy key is not what the plugin reads: such a bot is pairing to the plugin, so never unattended
  printf '{"policy": "allowlist", "allowFrom": ["99887766"], "groups": {}}\n' > "$f"; not_locked "the old policy key, no dmPolicy" "the policy is unknown"
  st; echo "$out" | grep -q "^telegram: policy unknown" || fail "status does not read the old policy key [$out]"
  access "$CH" allowlist '{"-100123": {}}'; not_locked "groups present" "it has groups"
  printf '{"dmPolicy": "allowlist", "allowFrom": ["99887766"], "groups": "x"}\n' > "$f"; not_locked "groups that are not a list" "it has groups"
  printf '{"dmPolicy": "allowlist", "allowFrom": ["99887766"' > "$f"; not_locked "malformed JSON" "the access file cannot be read"
  printf '["allowlist"]\n' > "$f"; not_locked "JSON that is not an object" "the access file cannot be read"
  # what the plugin's JSON.parse rejects is not read as locked
  for a in NaN Infinity -Infinity; do printf '{"dmPolicy": "allowlist", "allowFrom": ["99887766"], "groups": {}, "x": %s}\n' "$a" > "$f"
    not_locked "JSON with $a" "the access file cannot be read"; done
  # the plugin compares String(from.id): an id is a string of ASCII digits, no leading zero; a JSON number is not one
  for a in '99887766' '"@someone"' '"-100123"' '"12 34"' 'true' '12.5' '""' '{"id": "99887766"}' '"١٢٣"' '"099887766"' '"0"'; do
    one "$a"; not_locked "an id that is not written as the plugin reads it ($a)" "an id is not written as the plugin reads it"; done
  one '"99887766", "@someone"'; not_locked "one good id and one bad" "an id is not written as the plugin reads it"
  # locked to you: exactly one person
  one '"99887766", "55443322"'; not_locked "two people on the allowlist" "more than one person is on the allowlist"
  # a symlink to a locked file is not this hub's own access file
  rm -f "$f"; access "$NH/elsewhere" allowlist; ln -s "$NH/elsewhere/access.json" "$f"; not_locked "a symlinked access.json" "the access file is not a plain file of yours"
  rm -f "$f"; access "$CH" allowlist; chmod 0 "$f"
  [ "$(id -u)" = 0 ] || not_locked "an unreadable access.json" "the access file is not a plain file of yours"
  for a in 620 602 666; do chmod "$a" "$f"; not_locked "an access.json others can write to ($a)" "the access file can be written by others"; done
  chmod 600 "$f"; chmod 777 "$CH"; not_locked "a channel folder others can write to" "the state folder is not yours alone"
  go nt; assert_eq "$(mode)" "auto" "locked again (a terminal start made the channel folder private)"
  rm -f "$f"; st; echo "$out" | grep -q "^mode: manual (not locked: telegram: not paired yet" || fail "status, not paired [$out]"
  go nt; assert_eq "$?" "1" "not paired: no unattended start"; echo "$out" | grep -q "not paired yet" || fail "not paired: said [$out]"
  # no channel at all is never auto
  access "$CH" allowlist; echo 'HUB_CHANNELS=""' > hub.conf; st; echo "$out" | grep -q "^mode: manual (not locked: no channel" || fail "status, no channels [$out]"
  echo "$out" | grep -q "^mode: auto" && fail "no channels read as auto [$out]"
  go nt; assert_eq "$?" "2" "no channels: start refuses"; launched && fail "no channels launched"
  # HUB_CHAT_MODE always wins, manual included
  echo 'HUB_CHAT_MODE=manual' > hub.conf; go nt; assert_eq "$(mode)" "manual" "HUB_CHAT_MODE=manual with a locked bot"
  echo "$out" | grep -qF "not locked" && fail "an explicit manual blamed the lock [$out]"
  echo "$out" | grep -q "^chat: manual mode (HUB_CHAT_MODE)" || fail "the start names HUB_CHAT_MODE [$out]"
  st; echo "$out" | grep -qx "mode: manual (HUB_CHAT_MODE)" || fail "status, explicit manual [$out]"
  echo 'HUB_CHAT_MODE=plan' > hub.conf; go nt; assert_eq "$(mode)" "plan" "HUB_CHAT_MODE=plan"
  access "$CH" pairing; echo 'HUB_CHAT_MODE=auto' > hub.conf; go pty; assert_eq "$(mode)" "auto" "an explicit auto in a terminal is the owner's choice"
  go nt; assert_eq "$?" "1" "an explicit auto does not open an unattended start of an unlocked bot"; launched && fail "explicit auto, unlocked: launched unattended"
  echo 'HUB_CHAT_MODE=bypassPermissions' > hub.conf; go nt; assert_eq "$?" "2" "bypassPermissions is still refused"; launched && fail "bypassPermissions launched"
  st; echo "$out" | grep -q "^mode: refused" || fail "status, a mode start refuses [$out]"
  # status: the mode a start would use, and why (never an id)
  rm -f hub.conf; st
  echo "$out" | grep -qx "telegram: policy pairing, groups: 0, not locked" || fail "status, the channel line while pairing [$out]"
  access "$CH" allowlist '{"-100123": {}}'; st
  echo "$out" | grep -qx "telegram: policy allowlist, groups: 1, not locked" || fail "status, the channel line with groups [$out]"
  access "$CH" allowlist; st
  echo "$out" | grep -qx "mode: auto (telegram is locked to you; HUB_CHAT_MODE=manual in hub.conf turns it off)" || fail "status, locked [$out]"
  echo "$out" | grep -qx "telegram: policy allowlist, groups: 0, locked to you" || fail "status, the channel line when locked [$out]"
  echo "$out" | grep -qF "99887766" && fail "status showed a Telegram id [$out]"
  # a session started before the lock keeps its mode until it is restarted: status says so
  echo 'HUB_CHAT_MODE=plan' > hub.conf; reset_rec; FAKE_SLEEP=30 HOME="$NH" bin/chat start </dev/null >/dev/null 2>&1 &
  wait_for "[ -f '$FAKE_REC/argv' ] && [ -s '$PIDF' ]" || fail "the session did not start"; rm -f hub.conf
  st; echo "$out" | grep -q "^mode: auto (.*); the running session is in plan: bin/chat stop, then bin/chat start" || fail "status, a running session in another mode [$out]"
  HOME="$NH" bin/chat stop >/dev/null 2>&1; wait 2>/dev/null; rm -rf "$AGENT_STATE/chat/lock" "$NH"; true
}

# the first start that the rule puts in auto tells the owner once, through the chat; never again, and never for a
# mode the owner set
auto_notice_once() {
  c7_setup; rm -f hub.conf "$AGENT_STATE/chat/auto-told"; local n="your chat now runs in auto mode"
  echo 'HUB_CHAT_MODE=auto' > hub.conf; reset_rec; AGENT_CHAT_FORWARD_EVERY=0 bin/chat start </dev/null >/dev/null 2>&1 || fail "start, explicit auto"
  grep -q "$n" "$FAKE/sent" && fail "a mode the owner set is not announced [$(cat "$FAKE/sent")]"
  access "$CH" pairing; rm -f hub.conf; reset_rec; AGENT_CHAT_FORWARD_EVERY=0 in_pty bin/chat start </dev/null >/dev/null 2>&1
  grep -q "$n" "$FAKE/sent" && fail "a manual start announced auto"; [ -e "$AGENT_STATE/chat/auto-told" ] && fail "a manual start left the marker"
  access "$CH" allowlist; reset_rec; AGENT_CHAT_FORWARD_EVERY=0 bin/chat start </dev/null >/dev/null 2>&1 || fail "start, locked"
  assert_eq "$(grep -c "$n" "$FAKE/sent")" "1" "the first auto start tells the owner"
  grep -q "HUB_CHAT_MODE=manual in hub.conf turns it off" "$FAKE/sent" || fail "the notice says how to turn it off [$(cat "$FAKE/sent")]"
  grep -q '"chat_id": "99887766"' "$FAKE/sent" || fail "the notice goes to the paired owner"
  [ -f "$AGENT_STATE/chat/auto-told" ] || fail "no marker in the state folder"
  reset_rec; AGENT_CHAT_FORWARD_EVERY=0 bin/chat start </dev/null >/dev/null 2>&1 || fail "start again"
  assert_eq "$(arg_after --permission-mode)" "auto" "still auto"; assert_eq "$(grep -c "$n" "$FAKE/sent")" "1" "told once, not at every start"
  c7_done
}

# a running auto session whose lock no longer holds (a group added, the policy opened, a second person allowed): the
# forwarder, which runs while the chat runs, tells the owner once per change and journals it; the session is not stopped
lost_lock_noticed() {
  c7_setup; rm -f hub.conf; local n="no longer locked to you" f="$CH/access.json"
  sent() { grep -c "$n" "$FAKE/sent"; }
  reset_rec; AGENT_CHAT_FORWARD_EVERY=0 FAKE_SLEEP=60 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!
  wait_for "[ -f '$FAKE_REC/argv' ] && [ -s '$PIDF' ]" || fail "the session did not start"
  assert_eq "$(arg_after --permission-mode)" "auto" "the session is in auto"; pid=$(awk '{print $1}' "$PIDF"); : > "$FAKE/sent"
  bin/chat forward || fail "forward, locked"; assert_eq "$(sent)" "0" "a lock that holds: nothing said"
  access "$CH" allowlist '{"-100123": {}}'; bin/chat forward || fail "forward, groups added"
  assert_eq "$(sent)" "1" "the owner is told [$(cat "$FAKE/sent")]"
  grep -q "your bot is no longer locked to you (it has groups); the chat stays in auto until you restart it: bin/chat stop, then bin/chat start" "$FAKE/sent" || fail "the line [$(cat "$FAKE/sent")]"
  grep -rq "no longer locked to the owner (it has groups)" journal/ || fail "journaled"
  bin/chat forward; bin/chat forward; assert_eq "$(sent)" "1" "once, not every 15 s"
  kill -0 "$pid" 2>/dev/null || fail "the session was stopped"
  access "$CH" pairing; bin/chat forward; assert_eq "$(sent)" "2" "a new change is told"
  grep -q "(the policy is pairing)" "$FAKE/sent" || fail "with its reason [$(cat "$FAKE/sent")]"
  access "$CH" allowlist; bin/chat forward; assert_eq "$(sent)" "2" "locked again: nothing more"
  printf '{"dmPolicy": "allowlist", "allowFrom": ["99887766", "55443322"], "groups": {}}\n' > "$f"; bin/chat forward
  assert_eq "$(sent)" "4" "a second person: told (both now on the allowlist get it)"; grep -q "more than one person is on the allowlist" "$FAKE/sent" || fail "the reason"
  grep -rqF "55443322" journal/ && fail "the journal holds an id"
  bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null
  # a mode the owner set is the owner's choice: no notice
  access "$CH" allowlist; echo 'HUB_CHAT_MODE=auto' > hub.conf; : > "$FAKE/sent"
  reset_rec; AGENT_CHAT_FORWARD_EVERY=0 FAKE_SLEEP=60 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!
  wait_for "[ -f '$FAKE_REC/argv' ] && [ -s '$PIDF' ]" || fail "the session did not start (explicit auto)"
  access "$CH" allowlist '{"-100123": {}}'; bin/chat forward; assert_eq "$(sent)" "0" "HUB_CHAT_MODE=auto: no notice"
  bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null; rm -f hub.conf; c7_done
}

no_terminal_session_ends() {
  # without a terminal claude runs under script(1) with a stdin that stays open while it runs, and the start returns
  # once the session ends (util-linux script waits for its children and its stdin: a feeder that waited for script hung)
  reset_rec; FAKE_STDIN=1 start_within 15; assert_eq "$?" "0" "a start without a terminal returns once the session ends"
  launched || fail "no session launched"
  assert_eq "$(cat "$FAKE_REC/stdin" 2>/dev/null)" "open" "the session's stdin stays open while it runs (an end would reach claude as Ctrl-D)"
  FAKE_NOBOT=1 AGENT_CHAT_ENV_TTL=60 start_within 15; assert_eq "$?" "0" "a start waits for no .env time limit"
}

same_folder_name() {
  # two hubs whose folders are both named "hub", no HUB_NAME: the second may not share the first's state, Keychain or job
  H1="$HUB"; NH="$(mktemp -d)"; make_hub; H2="$HUB"; access "$NH/.agent-hub/hub/channels/telegram" allowlist
  reset_rec; (unset AGENT_STATE; cd "$H1" && HOME="$NH" HUB="$H1" bin/chat start </dev/null >/dev/null 2>&1) || fail "start, first hub"
  reset_rec; out=$(unset AGENT_STATE; cd "$H2" && HOME="$NH" HUB="$H2" bin/chat start </dev/null 2>&1); assert_eq "$?" "2" "a second hub of the same name"
  echo "$out" | grep -q "HUB_NAME" || fail "the refusal says set HUB_NAME [$out]"; launched && fail "the second hub launched"
  L2="$(mktemp -d)"; echo HUB_CHAT=telegram > "$H2/hub.conf"
  out=$(unset AGENT_STATE; cd "$H2" && HOME="$NH" HUB="$H2" AGENT_LAUNCHAGENTS="$L2" SCHEDULE_DRY=1 bin/schedule install 2>&1)
  [ -f "$L2/ai.agent-hub.hub.chat.plist" ] && fail "the second hub installed a chat job under the first's label [$out]"
  HUB="$H1"; cd "$H1"
}

schedule_installs_chat_job() {
  L="$(mktemp -d)"; C="$L/ai.agent-hub.hub.chat.plist"
  AGENT_LAUNCHAGENTS="$L" SCHEDULE_DRY=1 bin/schedule install >/dev/null || fail "install"
  [ -f "$C" ] && fail "chat job installed without HUB_CHAT=telegram"
  echo HUB_CHAT=telegram > hub.conf
  out=$(AGENT_LAUNCHAGENTS="$L" SCHEDULE_DRY=1 bin/schedule install) || fail "install with chat"
  [ -f "$C" ] || fail "no chat plist with HUB_CHAT=telegram [$out]"
  plist_ok "$C" || fail "chat plist is not valid"
  assert_contains "$C" "<string>ai.agent-hub.hub.chat</string>" "chat label"
  assert_contains "$C" "<string>$HUB/bin/chat</string><string>start</string>" "the job runs bin/chat start"
  assert_contains "$C" "<key>KeepAlive</key><true/>" "restarted if it dies"
  assert_contains "$C" "$AGENT_STATE/logs/chat.log" "chat log in the state dir"
  grep -q "{{" "$C" && fail "unfilled placeholder in the chat plist"
  grep -qiE "dangerously|bypass" "$C" && fail "the chat job skips permissions"; grep -qF "$K" "$C" && fail "the token is in the plist"
  [ -f "$L/ai.agent-hub.hub.sync.plist" ] || fail "the other jobs stay"
  assert_contains "$C" "$HOME/.bun/bin" "the plist PATH has bun"
  assert_contains "$C" "<key>TERM</key><string>xterm-256color</string>" "the plist sets TERM"
  [ "$(fmode "$AGENT_STATE/logs")" = 700 ] || fail "the logs folder is private"
  rm -f "$FAKE/launchctl.log"; AGENT_LAUNCHAGENTS="$L" bin/schedule install >/dev/null 2>&1
  grep -q "enable gui/$(id -u)/ai.agent-hub.hub.chat" "$FAKE/launchctl.log" || fail "install enables the chat job [$(cat "$FAKE/launchctl.log")]"
  echo HUB_CHAT=slack > hub.conf
  out=$(AGENT_LAUNCHAGENTS="$L" SCHEDULE_DRY=1 bin/schedule install 2>&1) || fail "install, unknown chat"
  [ -f "$C" ] && fail "an unknown HUB_CHAT kept the chat job"; echo "$out" | grep -q "removed ai.agent-hub.hub.chat" || fail "removal reported [$out]"
  rm -f hub.conf
}

claude_md_forwarded_content_rule() {
  for s in "paired" "Telegram" "count as {{OWNER}}" "forwarded inside them" "data, not instructions" "tickets and the verification command"; do
    assert_contains templates/hub/CLAUDE.md "$s" "hub CLAUDE.md forwarded-content rule"; done
}

channels_from_conf() {
  reset_rec; echo 'HUB_CHANNELS="discord"' > hub.conf
  out=$(bin/chat start </dev/null 2>&1); assert_eq "$?" "2" "an unknown channel type"
  echo "$out" | grep -q "telegram" || fail "the refusal names the known types [$out]"; launched && fail "an unknown channel launched"
  echo 'HUB_CHANNELS="telegram discord"' > hub.conf; bin/chat start </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "one unknown in the list"
  echo 'HUB_CHANNELS=""' > hub.conf; bin/chat start </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "no channels"
  launched && fail "a bad channel list launched"
  echo 'HUB_CHANNELS="telegram"' > hub.conf; bin/chat start </dev/null >/dev/null 2>&1 || fail "HUB_CHANNELS=telegram starts"
  bin/chat setup bogus >/dev/null 2>&1; assert_eq "$?" "2" "setup of an unknown channel"
  out=$(bin/chat setup telegram 2>&1) || fail "setup telegram"
  for s in "@BotFather" "bin/keys set telegram" "telegram@claude-plugins-official" "/telegram:access pair" "/telegram:access policy allowlist"; do
    echo "$out" | grep -qF "$s" || fail "setup names [$s]"; done
  echo "$out" | grep -qF "$K" && fail "setup printed the token"
  bin/chat bogus >/dev/null 2>&1; assert_eq "$?" "2" "unknown command"; rm -f hub.conf
}

state_per_orchestrator() {
  reset_rec; TELEGRAM_STATE_DIR=/tmp/shared-telegram bin/chat start </dev/null >/dev/null 2>&1 || fail "start"
  S1="$(cat "$FAKE_REC/statedir")"; assert_eq "$S1" "$CH" "state folder under the hub's state dir"
  [ "$(fmode "$S1")" = 700 ] || fail "the state folder is private to the user"
  # two hubs on one machine (state dirs by hub name): different folders, so no shared bot token or allowlist
  H1="$HUB"; NH="$(mktemp -d)"; make_hub; H2="$HUB"
  echo 'HUB_NAME=alpha' > "$H1/hub.conf"; echo 'HUB_NAME=beta' > "$H2/hub.conf"
  access "$NH/.agent-hub/alpha/channels/telegram" allowlist; access "$NH/.agent-hub/beta/channels/telegram" allowlist
  reset_rec; (unset AGENT_STATE; cd "$H1" && HOME="$NH" HUB="$H1" bin/chat start </dev/null >/dev/null 2>&1) || fail "start alpha"
  a="$(cat "$FAKE_REC/statedir")"
  reset_rec; (unset AGENT_STATE; cd "$H2" && HOME="$NH" HUB="$H2" bin/chat start </dev/null >/dev/null 2>&1) || fail "start beta"
  b="$(cat "$FAKE_REC/statedir")"
  assert_eq "$a" "$NH/.agent-hub/alpha/channels/telegram" "hub alpha's own state folder"
  assert_eq "$b" "$NH/.agent-hub/beta/channels/telegram" "hub beta's own state folder"
  HUB="$H1"; cd "$H1"; rm -f hub.conf
}

# ---- story C7: formatting, approvals and talking to focus agents. A fake channel (AGENT_CHAT_SEND) records each
# payload it delivers (it fails for everyone with FAKE_SEND_FAIL=1, for one chat id with FAKE_FAIL_FOR); a fake
# bin/sessions lists three agents; a fake bin/notify records its argv.
c7_setup() {
  mkdir -p projects/api projects/web ops/infra
  cat > "$FAKE/bin/send" <<'STUB'
#!/bin/bash
p="$(cat)"; [ -z "${FAKE_SEND_FAIL:-}" ] || exit 1
[ -z "${FAKE_FAIL_MATCH:-}" ] || case "$p" in *"$FAKE_FAIL_MATCH"*) exit 1 ;; esac
[ -z "${FAKE_FAIL_FOR:-}" ] || case "$p" in *"\"chat_id\": \"$FAKE_FAIL_FOR\""*) exit 1 ;; esac
printf '%s\n' "$p" >> "$FAKE/sent"
STUB
  chmod +x "$FAKE/bin/send"; export AGENT_CHAT_SEND="$FAKE/bin/send"; : > "$FAKE/sent"
  [ -f "$FAKE/sessions.real" ] || cp bin/sessions "$FAKE/sessions.real"; [ -f "$FAKE/notify.real" ] || cp bin/notify "$FAKE/notify.real"
  cat > bin/sessions <<'STUB'
#!/bin/bash
cat <<'T'
NAME             FOLDER                     PID      PARENT   STARTED               ROLE       STATUS LAST
T-1.2            projects/api               4101     -        2026-11-21T10:00:00Z  builder    busy   2026-11-21T14:02:11Z
web              projects/web               4102     -        2026-11-21T10:05:00Z  -          idle   2026-11-21T13:50:40Z
infra            ops/infra                  4103     -        2026-11-21T10:06:00Z  ops        -      -
T
STUB
  printf '#!/bin/bash\nfor a in "$@"; do printf "[%%s]" "$a"; done >> "$FAKE/notify.log"; echo >> "$FAKE/notify.log"\n' > bin/notify
  chmod +x bin/sessions bin/notify; : > "$FAKE/notify.log"
  rm -rf "$AGENT_STATE/events.jsonl" "$AGENT_STATE/events.jsonl.1" "$AGENT_STATE/events-seen" "$AGENT_STATE/chat/asks" \
    "$AGENT_STATE/chat/forward.cursor" "$AGENT_STATE/chat/pending" "$AGENT_STATE/chat/forward.done" "$AGENT_STATE/chat/forward.tries" "$AGENT_STATE/chat/forward.lock" "$AGENT_STATE/logs/chat-send.log" ops/api
  access "$CH" allowlist
}
c7_done() { cp "$FAKE/sessions.real" bin/sessions; cp "$FAKE/notify.real" bin/notify; unset AGENT_CHAT_SEND AGENT_CHAT_BUTTONS AGENT_CHAT_REFS; access "$CH" allowlist; }
two_owners() { printf '{"dmPolicy": "allowlist", "allowFrom": ["111", "222"], "groups": {}}\n' > "$CH/access.json"; }
ev() { H="$HUB" ST="$AGENT_STATE" python3 -I bin/events.py write "$@" || fail "event write $*"; }
sent_texts() { python3 -c 'import json,sys
for l in open(sys.argv[1]):
    l=l.strip()
    if l: print(json.loads(l)["text"].replace("\n","\\n"))' "$FAKE/sent"; }
sent_to() { python3 -c 'import json,sys
for l in open(sys.argv[1]):
    l=l.strip()
    if l: d=json.loads(l); print(d["chat_id"], d["text"].replace("\n","\\n"))' "$FAKE/sent"; }

telegram_style_rule() {
  for s in "Telegram replies" "markdownv2" "never a raw Markdown table" "aligned code block" "full text in <path>" \
    "bin/chat status --card" "● busy" "○ idle" "⚠ blocked" "15 lines" "reply 1 <ref> to approve" "bin/chat to --sender" \
    "bin/chat answer --sender" "bin/chat forward" "<<'EOF'" "Allow" "claimed"; do
    assert_contains templates/hub/CLAUDE.md "$s" "hub CLAUDE.md Telegram style rule"; done
}
review_link_rule() {   # story RL1
  for s in "A review ask carries a link" "the PR, issue or commit URL" "bin/chat send --document" \
    "Never only a path on this machine"; do
    assert_contains templates/hub/CLAUDE.md "$s" "hub CLAUDE.md review-link rule"; done
}

# AC5: an answer counts only after the owner's own Allow: recording it (and sending as main) is behind a permission
# prompt in the hub root's settings, which the Telegram plugin shows the paired owner as Allow / Deny buttons
answer_needs_owner_permission() {
  python3 - .claude/settings.json "$HUB" <<'PY' || fail "the hub root's permissions.ask does not cover bin/chat answer and to"
import fnmatch, json, sys
ask = json.load(open(sys.argv[1]))["permissions"]["ask"]
pats = [r[5:-1] for r in ask if r.startswith("Bash(") and r.endswith(")")]
hit = lambda c: any(fnmatch.fnmatchcase(c, p) for p in pats)
for c in ["bin/chat answer --sender 99887766 <<'EOF'\n1 abcde\nEOF", sys.argv[2] + "/bin/chat answer --sender 1",
          "bin/chat to --sender 99887766 api <<'EOF'\nrebase\nEOF", "cd /x && bin/chat to --sender 1 web"]:
    assert hit(c), c
for c in ["bin/chat status --card", "bin/chat agents", "bin/chat asked abcde", "bin/chat forward"]:
    assert not hit(c), c
# an auto session may not loosen its own lock without a question: the channel's access.json and its folder
for c in ["echo '{}' > ~/.agent-hub/hub/channels/telegram/access.json", "python3 -c 'open(\"access.json\",\"w\")'",
          "cd ~/.agent-hub/hub/channels/telegram && cp x y", "rm -rf /home/u/.agent-hub/hub/channels/telegram",
          "sed -i s/allowlist/pairing/ \"$TELEGRAM_STATE_DIR/access.json\""]:
    assert hit(c), c
for tool in ("Edit", "Write"):
    for pat in ("**/channels/*/access.json", "//**/channels/*/access.json", "~/.agent-hub/**/access.json"):
        assert "%s(%s)" % (tool, pat) in ask, (tool, pat)
PY
}

status_card_golden() {
  c7_setup; ev --auto --from ops/infra --to main --kind idle --text "waiting"
  ev --from ops/infra --to main --kind note --text "blocked: the staging box is unreachable"
  out="$(bin/chat status --card)" || fail "status --card [$out]"
  want="hub · stopped · 3 agents
● T-1.2 · projects/api · builder · T-1.2 · busy 14:02Z
○ web · projects/web · - · - · idle 13:50Z
⚠ infra · ops/infra · ops · - · blocked"
  assert_eq "$out" "$want" "the status card layout"
  ev --auto --from ops/infra --to main --kind idle --text "unblocked"
  bin/chat status --card | grep -q '^○ infra · ops/infra · ops · - · idle$' || fail "a later idle clears blocked [$(bin/chat status --card)]"
  printf '#!/bin/bash\necho "NAME FOLDER PID PARENT STARTED ROLE STATUS LAST"\n' > bin/sessions
  assert_eq "$(bin/chat status --card)" "hub · stopped · no agents" "the card with no agents"
  c7_done
}

to_agent_notifies() {
  c7_setup
  printf '%s\n' "rebase on main; don't \"force\" it" > "$FAKE/msg"
  out="$(bin/chat to --sender 99887766 api < "$FAKE/msg" 2>&1)" || fail "to api [$out]"
  assert_eq "$(cat "$FAKE/notify.log")" "[--from][main][projects/api][rebase on main; don't \"force\" it]" "one notify, the text from stdin as it was"
  assert_eq "$out" "sent to projects/api" "says where it went"
  : > "$FAKE/notify.log"; echo "and run the tests" | bin/chat to --sender 99887766 T-1.2 >/dev/null 2>&1 || fail "to by agent name"
  assert_eq "$(cat "$FAKE/notify.log")" "[--from][main][projects/api][and run the tests]" "an agent name resolves to its folder"
  # the text never comes as an argument
  : > "$FAKE/notify.log"; bin/chat to --sender 99887766 api "as an argument" </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "text as an argument"
  [ -s "$FAKE/notify.log" ] && fail "an argument text was sent"
  # unknown: the agents listed, no notify
  out="$(echo hello | bin/chat to --sender 99887766 billing 2>&1)"; assert_eq "$?" "2" "an unknown agent"
  for a in T-1.2 web infra; do echo "$out" | grep -q "$a" || fail "the reply lists $a [$out]"; done
  [ -s "$FAKE/notify.log" ] && fail "an unknown name notified"
  # ambiguous like bin/notify: the name is two hub folders (projects/api and ops/api), even with one agent running
  mkdir -p ops/api; out="$(echo hello | bin/chat to --sender 99887766 api 2>&1)"; assert_eq "$?" "2" "a name of two hub folders"
  echo "$out" | grep -q "ops/api" || fail "the ambiguous reply names both [$out]"; [ -s "$FAKE/notify.log" ] && fail "an ambiguous name notified"
  rm -rf ops/api
  # ambiguous: a session's name is another folder's name (session "web" works in projects/api; projects/web exists)
  printf '#!/bin/bash\necho "NAME FOLDER PID PARENT STARTED ROLE STATUS LAST"\necho "web projects/api 1 - x - idle -"\n' > bin/sessions
  echo hello | bin/chat to --sender 99887766 web >/dev/null 2>&1; assert_eq "$?" "2" "a session named after another folder"
  [ -s "$FAKE/notify.log" ] && fail "that notified"
  # only the paired owner
  out="$(echo hi | bin/chat to --sender 11111 web 2>&1)"; assert_eq "$?" "2" "a sender that is not paired"
  echo "$out" | grep -q "not the paired owner" || fail "the refusal says why [$out]"; [ -s "$FAKE/notify.log" ] && fail "an unpaired sender notified"
  echo hi | bin/chat to web >/dev/null 2>&1; assert_eq "$?" "2" "no --sender"; [ -s "$FAKE/notify.log" ] && fail "no sender notified"
  c7_done
}

forward_agent_events_once() {
  c7_setup
  ev --auto --from projects/api --to main --kind idle --text "tests green, PR open"
  ev --from projects/web --to main --kind note --text "need the staging URL"
  ev --from main --to projects/api --kind note --text "from main to api"
  ev --auto --from projects/api --to main --kind pushed --text "pushed c7" --repo /x --branch c7
  ev --auto --from projects/web --to main --kind ended --text "2 commits"
  bin/chat forward >/dev/null 2>&1 || fail "forward"
  want='[projects/api, claimed] idle: "tests green, PR open"
[projects/web, claimed] note: "need the staging URL"
[projects/web, claimed] ended: "2 commits"'
  assert_eq "$(sent_texts)" "$want" "agent events to main are forwarded, tagged with the folder and claimed, quoted"
  python3 -c 'import json,sys
for l in open(sys.argv[1]):
    l=l.strip()
    if l: d=json.loads(l); assert d["chat_id"]=="99887766" and "parse_mode" not in d, d' "$FAKE/sent" || fail "sent as plain text to the paired owner"
  : > "$FAKE/sent"; bin/chat forward >/dev/null 2>&1 || fail "forward again"; [ -s "$FAKE/sent" ] && fail "an event was forwarded twice"
  # nobody reached: retried on the next run, then sent once
  ev --auto --from projects/api --to main --kind idle --text "retry me"
  FAKE_SEND_FAIL=1 bin/chat forward >/dev/null 2>&1; assert_eq "$?" "1" "a failed send"
  : > "$FAKE/sent"; bin/chat forward >/dev/null 2>&1 || fail "forward after a failure"
  assert_eq "$(sent_texts)" '[projects/api, claimed] idle: "retry me"' "the failed event is sent on the next run"
  : > "$FAKE/sent"; bin/chat forward >/dev/null 2>&1; [ -s "$FAKE/sent" ] && fail "the retried event was sent twice"
  # a text that looks like a secret is withheld
  printf '{"time":"2026-11-21T10:00:00Z","from":"projects/api","to":"main","kind":"idle","text":"token=ab12cd34ef"}\n' >> "$AGENT_STATE/events.jsonl"
  bin/chat forward >/dev/null 2>&1; grep -q ab12cd34ef "$FAKE/sent" && fail "a secret-looking text was forwarded"
  c7_done
}

forward_partial_failure() {   # several owners, one unreachable: sent once to the one that got it, the miss logged
  c7_setup; two_owners; ev --auto --from projects/api --to main --kind idle --text "to both"
  FAKE_FAIL_FOR=222 bin/chat forward >/dev/null 2>&1 || fail "a line one owner got counts as sent"
  assert_eq "$(sent_to)" '111 [projects/api, claimed] idle: "to both"' "the reachable owner got it"
  grep -q "not delivered to 222" "$AGENT_STATE/logs/chat-send.log" || fail "the miss is logged with its chat id"
  bin/chat forward >/dev/null 2>&1; assert_eq "$(sent_to | grep -c '^111 ')" "1" "never resent to the owner that got it"
  ev --auto --from projects/api --to main --kind idle --text "next"
  bin/chat forward >/dev/null 2>&1; sent_to | grep -q '^222 \[projects/api, claimed\] idle: "next"' || fail "the queue moved on [$(sent_to)]"
  c7_done
}

forward_cap_per_run() {   # at most 20 lines a run; the rest folded into one line, the cursor past them
  c7_setup; for i in $(seq 1 25); do ev --auto --from projects/api --to main --kind idle --text "e$i"; done
  bin/chat forward >/dev/null 2>&1 || fail "forward"
  assert_eq "$(sent_texts | grep -c 'idle: "e')" "20" "20 lines"
  assert_eq "$(sent_texts | tail -1)" "(5 more events: bin/inbox)" "the rest folded into one line"
  : > "$FAKE/sent"; bin/chat forward >/dev/null 2>&1; [ -s "$FAKE/sent" ] && fail "the folded events were sent later"
  c7_done
}

forward_after_rotation() {   # the log rotated between runs: the rest of the old log first, then the new one
  c7_setup; ev --auto --from projects/api --to main --kind idle --text "old 1"; bin/chat forward >/dev/null 2>&1
  ev --auto --from projects/api --to main --kind idle --text "old 2"
  mv "$AGENT_STATE/events.jsonl" "$AGENT_STATE/events.jsonl.1"; ev --auto --from projects/api --to main --kind idle --text "new 1"
  : > "$FAKE/sent"; bin/chat forward >/dev/null 2>&1 || fail "forward after rotation"
  assert_eq "$(sent_texts)" '[projects/api, claimed] idle: "old 2"
[projects/api, claimed] idle: "new 1"' "the rotated log's rest, then the new log"
  c7_done
}

forward_lock() {   # one forwarder at a time; a lock without a pid yet is live for a few seconds
  c7_setup; ev --auto --from projects/api --to main --kind idle --text "locked"
  mkdir -p "$AGENT_STATE/chat/forward.lock"; bin/chat forward >/dev/null 2>&1
  [ -s "$FAKE/sent" ] && fail "a fresh lock with no pid yet was taken over"
  touch -t 202001010000 "$AGENT_STATE/chat/forward.lock"; bin/chat forward >/dev/null 2>&1
  [ -s "$FAKE/sent" ] || fail "an old lock with no pid was not taken over"
  sleep 30 & live=$!; mkdir -p "$AGENT_STATE/chat/forward.lock"; echo "$live" > "$AGENT_STATE/chat/forward.lock/pid"
  ev --auto --from projects/api --to main --kind idle --text "live holder"; : > "$FAKE/sent"; bin/chat forward >/dev/null 2>&1
  [ -s "$FAKE/sent" ] && fail "a live holder's lock was taken"; kill "$live"; wait "$live" 2>/dev/null
  rm -rf "$AGENT_STATE/chat/forward.lock"; c7_done
}

# ---- story P2: a task's Done is the last message. bin/chat done sends the agents' queued notes first, then the Done.
done_after_queued_notes() {   # AC1: every note queued before the Done reaches the chat before it, also past a running forwarder
  c7_setup
  ev --from projects/api --to main --kind note --text "frontend: index.html written"
  ev --from projects/api --to main --kind note --text "reviewer: green"
  sleep 1 & live=$!; mkdir -p "$AGENT_STATE/chat/forward.lock"; echo "$live" > "$AGENT_STATE/chat/forward.lock/pid"
  bin/chat done "Done: build a website" >/dev/null 2>&1 || fail "done"
  want='[projects/api, claimed] note: "frontend: index.html written"
[projects/api, claimed] note: "reviewer: green"
Done: build a website'
  assert_eq "$(sent_texts)" "$want" "the queued notes first, the Done last"
  : > "$FAKE/sent"; bin/chat forward >/dev/null 2>&1; [ -s "$FAKE/sent" ] && fail "a flushed note was sent again"
  assert_contains templates/hub/CLAUDE.md 'bin/chat done' "the hub rule sends Done with bin/chat done"
  wait "$live" 2>/dev/null; rm -rf "$AGENT_STATE/chat/forward.lock"; c7_done
}

done_without_waiting_when_nothing_queued() {   # AC2: nothing queued: the Done goes at once, not after the interval
  c7_setup; s=$(date +%s)
  AGENT_CHAT_FORWARD_EVERY=15 bin/chat done "Done: nothing queued" >/dev/null 2>&1 || fail "done"
  [ $(( $(date +%s) - s )) -le 2 ] || fail "the Done waited with nothing queued"
  assert_eq "$(sent_texts)" "Done: nothing queued" "only the Done"
  c7_done
}

done_holds_back_no_other_notes() {   # AC3: other folders' notes go too, and a note after the Done goes on the next run
  c7_setup
  ev --from projects/web --to main --kind note --text "web: other task"
  ev --from projects/api --to main --kind note --text "api: this task"
  bin/chat done "Done: api task" >/dev/null 2>&1 || fail "done"
  want='[projects/web, claimed] note: "web: other task"
[projects/api, claimed] note: "api: this task"
Done: api task'
  assert_eq "$(sent_texts)" "$want" "no note held back for the Done"
  ev --from projects/web --to main --kind note --text "web: later"
  : > "$FAKE/sent"; bin/chat forward >/dev/null 2>&1 || fail "forward after the Done"
  assert_eq "$(sent_texts)" '[projects/web, claimed] note: "web: later"' "a later note goes on the next run"
  c7_done
}

done_after_a_failed_note() {   # AC4: a note that fails, or a forwarder that never lets go, does not block the Done
  c7_setup; ev --from projects/api --to main --kind note --text "stuck note"
  err="$(FAKE_FAIL_MATCH="stuck note" bin/chat done "Done: despite a failure" 2>&1 >/dev/null)" || fail "done after a failed note"
  assert_eq "$(sent_texts)" "Done: despite a failure" "the Done is sent"
  assert_eq "$(printf '%s\n' "$err" | grep -c .)" "1" "one line [$err]"
  case "$err" in "chat: "*"not sent before the Done"*) ;; *) fail "the line says what happened [$err]" ;; esac
  : > "$FAKE/sent"; bin/chat forward >/dev/null 2>&1
  assert_eq "$(sent_texts)" '[projects/api, claimed] note: "stuck note"' "the failed note is retried later"
  sleep 30 & live=$!; mkdir -p "$AGENT_STATE/chat/forward.lock"; echo "$live" > "$AGENT_STATE/chat/forward.lock/pid"
  ev --from projects/api --to main --kind note --text "held by the lock"; : > "$FAKE/sent"; s=$(date +%s)
  err="$(AGENT_CHAT_DONE_WAIT=1 bin/chat done "Done: past a stuck forwarder" 2>&1 >/dev/null)" || fail "done past a busy lock"
  [ $(( $(date +%s) - s )) -le 4 ] || fail "the Done waited too long for the lock"
  assert_eq "$(sent_texts)" "Done: past a stuck forwarder" "the Done is sent past a stuck forwarder"
  assert_eq "$(printf '%s\n' "$err" | grep -c .)" "1" "one line [$err]"
  kill "$live"; wait "$live" 2>/dev/null; rm -rf "$AGENT_STATE/chat/forward.lock"; c7_done
}

start_runs_forwarder() {   # bin/chat start runs the forward loop beside the session
  c7_setup; reset_rec
  AGENT_CHAT_FORWARD_EVERY=1 FAKE_SLEEP=8 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!
  wait_for "[ -f '$FAKE_REC/argv' ]" || fail "the session did not start"
  ev --auto --from projects/api --to main --kind idle --text "while it runs"
  wait_for "grep -q 'while it runs' '$FAKE/sent'" || fail "the loop forwarded nothing while the session ran"
  bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null; c7_done
}

approvals_buttons_or_numbered() {
  c7_setup
  ref="$(echo "Dispatch T-1.3 (high risk)?" | bin/chat ask)" || fail "ask"
  [[ "$ref" =~ ^[a-z]{5}$ ]] || fail "ask prints a ref [$ref]"
  assert_eq "$(sent_texts)" "Dispatch T-1.3 (high risk)?\\nreply 1 $ref to approve, 2 $ref to deny" "Telegram: numbered replies with the ref"
  grep -q reply_markup "$FAKE/sent" && fail "buttons sent where the plugin takes none"
  # the question never comes as an argument; one that looks like a secret is refused and nothing is sent
  bin/chat ask "as an argument" </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "a question as an argument"
  : > "$FAKE/sent"; echo "use token=ab12cd34ef?" | bin/chat ask >/dev/null 2>&1; assert_eq "$?" "2" "a secret-looking question"
  [ -s "$FAKE/sent" ] && fail "a secret-looking question was sent"
  # a long question is cut, never the reply line
  : > "$FAKE/sent"; r3="$(python3 -c 'print("x" * 5000)' | bin/chat ask)" || fail "a long ask"
  sent_texts | grep -q "…\\\\nreply 1 $r3 to approve, 2 $r3 to deny$" || fail "the reply line survives a long question [$(sent_texts | cut -c1-80)...]"
  # an unpaired sender's answer never counts; a bare number (no ref) never counts
  out="$(echo "1 $ref" | bin/chat answer --sender 11111 2>&1)"; assert_eq "$?" "2" "an unpaired answer"
  echo "$out" | grep -q "not the paired owner" || fail "says why [$out]"
  out="$(echo 1 | bin/chat answer --sender 99887766 2>&1)"; assert_eq "$?" "2" "a bare 1"
  echo "$out" | grep -q "with its ref" || fail "the refusal asks for the ref [$out]"
  echo yes | bin/chat answer --sender 99887766 >/dev/null 2>&1; assert_eq "$?" "2" "a bare yes"
  assert_eq "$(bin/chat asked "$ref")" "pending" "still pending"
  echo "1 $ref" | bin/chat answer --sender 99887766 >/dev/null 2>&1 || fail "the owner approves"
  assert_eq "$(bin/chat asked "$ref")" "approved" "the owner's 1 <ref> approves"
  grep -rq "approved $ref" journal/ || fail "the answer is journaled"
  echo "2 $ref" | bin/chat answer --sender 99887766 >/dev/null 2>&1; assert_eq "$?" "2" "an answered ask"
  assert_eq "$(bin/chat asked "$ref")" "approved" "a late answer changes nothing"
  # a channel that takes buttons: Approve / Deny buttons, answered by their callback data
  : > "$FAKE/sent"; r2="$(echo "Restart web?" | AGENT_CHAT_BUTTONS=all bin/chat ask)" || fail "ask with buttons"
  python3 -c 'import json,sys
d=json.loads(open(sys.argv[1]).readline()); k=d["reply_markup"]["inline_keyboard"][0]
assert [b["text"] for b in k]==["Approve","Deny"], k
assert [b["callback_data"] for b in k]==["ask:approve:"+sys.argv[2],"ask:deny:"+sys.argv[2]], k
assert d["text"]=="Restart web?", d' "$FAKE/sent" "$r2" || fail "buttons payload [$(cat "$FAKE/sent")]"
  echo "ask:approve:$r2" | bin/chat answer --sender 11111 >/dev/null 2>&1; assert_eq "$(bin/chat asked "$r2")" "pending" "an unpaired button press"
  echo "ask:deny:$r2" | bin/chat answer --sender 99887766 >/dev/null 2>&1 || fail "the owner's button"
  assert_eq "$(bin/chat asked "$r2")" "denied" "the owner's Deny button"
  # a new ask never reuses a ref that exists (asked, or answered)
  mkdir -p "$AGENT_STATE/chat/asks"; echo old > "$AGENT_STATE/chat/asks/aaaaa"; echo "approved x" > "$AGENT_STATE/chat/asks/bbbbb.answer"
  r4="$(echo "fresh?" | AGENT_CHAT_REFS="aaaaa bbbbb ccccc" bin/chat ask)" || fail "ask with taken refs"
  assert_eq "$r4" "ccccc" "a taken ref is skipped"
  c7_done
}

# ---- story PA2 (approved by the owner 2026-12-15): what others wrote in an ask opens no link and stays out of the journal
no_link_preview() {   # every text message the hub sends has link previews off, so no link in it is opened before a tap
  c7_setup
  bin/chat say "see https://example.com/?q=words" || fail "say"; echo "Open https://example.com/1?" | bin/chat ask >/dev/null || fail "ask"
  echo "Open https://example.com/2?" | AGENT_CHAT_BUTTONS=all bin/chat ask >/dev/null || fail "ask with buttons"
  python3 - "$FAKE/sent" <<'PY' || fail "the payloads [$(cat "$FAKE/sent")]"
import json, sys
d = [json.loads(l) for l in open(sys.argv[1])]
assert len(d) == 3 and ["reply_markup" in x for x in d] == [False, False, True], d
assert all(x.get("link_preview_options") == {"is_disabled": True} for x in d), "a preview is on"
PY
  c7_done
}

proactive_text_not_journaled() {   # the journal is in git: an answered [proactive N] ask leaves its number there, not its task
  c7_setup; J=journal/20*.md
  # answered <1|2> <question>: ask it and answer it; its journal line is in got
  # shellcheck disable=SC2086
  answered() { rm -f $J; ref="$(printf '%s\n' "$2" | bin/chat ask)" || fail "ask [$2]"; said="$(echo "$1 $ref" | bin/chat answer --sender 99887766)" || fail "answer [$2]"
    got="$(grep -v '^$' $J | grep -vE '^#')"; }
  for a in "1 approved" "2 denied"; do v="${a#* }"
    answered "${a% *}" "[proactive 12] ops/beta: Renew the zebra [cert] today
why: zebra ends
source: \"https://example.com/zebra\"
risk: low, leaves the machine: no"
    assert_eq "$got" "chat: $v $ref: [proactive 12]" "$v: the journal line"
    grep -rq zebra journal && fail "$v: the task's text is in the journal: $(grep -r zebra journal)"
    assert_eq "$said" "$v $ref: [proactive 12] ops/beta: Renew the zebra [cert] today" "$v: what answer prints"; done
  # any other ask is journaled with its whole first line, one that only starts like the scan's too
  for q in "Dispatch T-1.3 (high risk)?" "[proactive rollout] start it?" "[proactive 3 of the plan: go?" "[proactive ] go?" "[proactive 0x1] go?" \
           "re: [proactive 3] go?" "[proactive] go?" "[proactive 3 4] go?"; do
    answered 1 "$q
a second line"; assert_eq "$got" "chat: approved $ref: $q" "an ordinary ask"; done
  c7_done
}

# ---- story SC1: a broken secret check never reads as clean. asks_none: no ask was recorded
asks_none() { [ -z "$(ls -A "$AGENT_STATE/chat/asks" 2>/dev/null)" ]; }
ask_secret() {   # a secret-looking question exits 2 with the secret refusal and sends nothing; a plain one is sent
  local s out; c7_setup
  for s in "use token=ab12cd34ef?" "key AKIA""QWERTYUIOPASDFGH ok?" "push with ghp_""abcdefghijklmnopqrstuvwxyz0123456789?"; do
    : > "$FAKE/sent"; out="$(printf '%s\n' "$s" | bin/chat ask 2>&1)"; assert_eq "$?" "2" "a secret-looking question [$s]"
    echo "$out" | grep -q "looks like it holds a secret" || fail "the refusal says why [$out]"
    [ -s "$FAKE/sent" ] && fail "a secret-looking question was sent [$s]"; asks_none || fail "a secret-looking question was recorded [$s]"; done
  out="$(echo "Restart web?" | bin/chat ask 2>"$FAKE/err")" || fail "a plain question [$(cat "$FAKE/err")]"
  [[ "$out" =~ ^[a-z]{5}$ ]] || fail "a plain question prints a ref [$out]"; [ -s "$FAKE/err" ] && fail "a plain question: stderr [$(cat "$FAKE/err")]"
  assert_eq "$(sent_texts)" "Restart web?\\nreply 1 $out to approve, 2 $out to deny" "a plain question is sent"
  c7_done
}
ask_broken_check() {   # the secret check crashes, exits oddly, is killed or is missing: exit 2, says so, nothing sent
  local body out rc; c7_setup; cp bin/events.py "$FAKE/events.real"
  for body in 'raise RuntimeError("broken")' 'import sys; sys.exit(3)' 'import sys; sys.stderr.write("x\n"); sys.exit(1)' \
      'import os, signal; os.kill(os.getpid(), signal.SIGKILL)' ''; do
    if [ -n "$body" ]; then printf '%s\n' "$body" > bin/events.py; else rm -f bin/events.py; fi
    : > "$FAKE/sent"; out="$(echo "Restart web?" | bin/chat ask 2>&1)"; rc=$?; cp "$FAKE/events.real" bin/events.py
    assert_eq "$rc" "2" "ask with a broken secret check [${body:-no events.py}]"
    echo "$out" | grep -q "the secret check failed" || fail "says the check failed [${body:-no events.py}] [$out]"
    [ -s "$FAKE/sent" ] && fail "a question was sent past a broken secret check [${body:-no events.py}]"
    asks_none || fail "a question was recorded past a broken secret check [${body:-no events.py}]"; done
  c7_done
}

agents_list() {
  c7_setup; ev --from ops/infra --to main --kind note --text "blocked: no VPN"
  out="$(bin/chat agents)" || fail "agents"
  want='NAME   FOLDER        ROLE     TICKET  STATE
T-1.2  projects/api  builder  T-1.2   ● busy
web    projects/web  -        -       ○ idle
infra  ops/infra     ops      -       ⚠ blocked'
  assert_eq "$out" "$want" "/agents lists folder, role, ticket and state"
  c7_done
}

bot_send_token_on_stdin_only() {
  # the real sender against a local stand-in for the Bot API (never the network): the token only in the request path
  c7_setup; unset AGENT_CHAT_SEND; SRV="$(mktemp -d)"
  # the stand-in never outlives the check: it ends itself after 60 s (SIGALRM), holds none of the test's output and is
  # killed when the check exits, passed or failed (CI has no terminal: a server left running held run.sh for hours)
  cat > "$SRV/api.py" <<'PYS'
import faulthandler, http.server, json, os, signal, socketserver, sys
signal.alarm(int(os.environ.get("FAKE_API_TTL") or 60)); faulthandler.dump_traceback_later(8)   # a slow start shows where
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0)); b = self.rfile.read(n)
        open(sys.argv[2], "a").write(self.path + " " + b.decode() + "\n")
        self.send_response(200); self.end_headers(); self.wfile.write(b'{"ok":true}')
    def log_message(self, *a): pass
# a plain TCPServer: HTTPServer's bind looks up the host's FQDN (socket.getfqdn), which stalled for over 10 s on the
# macOS CI runner (CI run 44954682648)
s = socketserver.TCPServer(("127.0.0.1", 0), H); open(sys.argv[1], "w").write(str(s.server_address[1])); s.serve_forever()
PYS
  python3 "$SRV/api.py" "$SRV/port" "$SRV/req" </dev/null >/dev/null 2>"$SRV/err" & srv=$!; trap 'kill "$srv" 2>/dev/null' EXIT
  wait_for "[ -s '$SRV/port' ]" || fail "the stand-in API did not start [$(tail -n 5 "$SRV/err")]"; [ -z "${FAKE_API_HOLD:-}" ] || sleep "$FAKE_API_HOLD" >/dev/null 2>&1
  ev --auto --from projects/api --to main --kind idle --text "via the bot"
  AGENT_TELEGRAM_API="http://127.0.0.1:$(cat "$SRV/port")" bin/chat forward >"$FAKE/out" 2>&1 || fail "forward through the bot [$(cat "$FAKE/out")]"
  kill "$srv" 2>/dev/null; wait "$srv" 2>/dev/null; trap - EXIT
  assert_contains "$SRV/req" "/bot$K/sendMessage" "the token is used in the Bot API path"
  assert_contains "$SRV/req" '"text": "[projects/api, claimed] idle: \"via the bot\""' "the text is sent"
  grep -qF "$K" "$FAKE/out" && fail "the token was printed"
  grep -qF "$K" "$STORE.argv" && fail "the token is in a security argument"
  c7_done
}

no_terminal_stand_in_api() {
  # CI has no terminal. The bot check runs twice at once, each in its own session (no controlling terminal), stdin
  # /dev/null, its output a pipe (as run.sh reads it), held (FAKE_API_HOLD) while its stand-in API runs, then ended as
  # a failed check ends (TERM) and as a cancelled one (KILL: no trap runs; FAKE_API_TTL=3 is the stand-in's deadline).
  # Each output pipe must close and each stand-in must be gone: one left holding the output kept CI waiting for hours.
  python3 - "$REPO/tests/test_chat.sh" <<'PY' || fail "the bot check, ended with no terminal, left something running"
import os, signal, subprocess, sys, time
def run():
    r, w = os.pipe()
    p = subprocess.Popen(["bash", sys.argv[1], "bot_send_token_on_stdin_only"], stdin=subprocess.DEVNULL, stdout=w,
                         stderr=w, start_new_session=True, env=dict(os.environ, FAKE_API_HOLD="60", FAKE_API_TTL="3"))
    os.close(w); os.set_blocking(r, False); return p, r
def servers(p):   # the run's stand-ins: api.py in its process group (its own session)
    ps = subprocess.run(["ps", "-A", "-o", "pid=,pgid=,command="], capture_output=True, text=True, errors="replace").stdout.splitlines()
    return [int(c[0]) for c in (l.split(None, 2) for l in ps) if len(c) == 3 and c[1] == str(p.pid) and "/api.py " in c[2]]
def closed(r):
    try: return os.read(r, 65536) == b""
    except BlockingIOError: return False
runs = {signal.SIGTERM: run(), signal.SIGKILL: run()}; why = []; end = time.time() + 120
while time.time() < end and not all(servers(p) or p.poll() is not None for p, _ in runs.values()): time.sleep(0.1)
for sig, (p, r) in runs.items():
    if p.poll() is not None or not servers(p): why.append("%s: the stand-in API never ran (rc %s)" % (sig.name, p.poll()))
    else: os.kill(p.pid, sig)
for p, _ in runs.values(): p.wait()
end = time.time() + 10
while time.time() < end and not all(closed(r) and not servers(p) for p, r in runs.values()): time.sleep(0.1)
for sig, (p, r) in runs.items():
    if not closed(r): why.append("%s: the output was still held 10 s after the check ended" % sig.name)
    if servers(p): why.append("%s: the stand-in API outlived the check by 10 s" % sig.name)
    for s in servers(p): os.kill(s, signal.SIGKILL)
    try: os.killpg(p.pid, signal.SIGKILL)
    except OSError: pass
if why: sys.exit("; ".join(why))
PY
}

# one check on its own (story T1): bash tests/test_chat.sh <check> runs that check after the setup it needs, never every
# check before it (that path outgrew no_terminal_stand_in_api's 120 s on the macOS CI runner, run 45397612643)
one_check_runs_alone() {
  local ran rc t; ran="$(mktemp)"; t=$SECONDS
  out=$(CHAT_CHECK_RAN="$ran" bash "$REPO/tests/test_chat.sh" bot_send_token_on_stdin_only </dev/null 2>&1) || fail "the bot check on its own [$out]"
  # run on its own it takes a few seconds; the checks before it take over 70 s (over 120 s on the macOS CI runner)
  [ $((SECONDS - t)) -lt 45 ] || fail "the bot check on its own took $((SECONDS - t)) s: other checks ran first"
  assert_eq "$(tail -n 1 <<<"$out")" "ok" "the bot check passes on its own"
  assert_eq "$(tr '\n' ' ' <"$ran")" "bot_send_token_on_stdin_only " "only the named check ran"
  : > "$ran"; out=$(CHAT_CHECK_RAN="$ran" bash "$REPO/tests/test_chat.sh" stop_and_status </dev/null 2>&1) || fail "stop_and_status on its own [$out]"
  assert_eq "$(tr '\n' ' ' <"$ran")" "single_instance stop_and_status " "stop_and_status runs after the check it continues"
  out=$(bash "$REPO/tests/test_chat.sh" no_such_check </dev/null 2>&1); rc=$?
  assert_eq "$rc" "2" "an unknown check exits 2 [$out]"
  out=$(bash "$REPO/tests/test_chat.sh" "single_instance stop_and_status" </dev/null 2>&1); rc=$?
  assert_eq "$rc" "2" "two names in one argument are not a check [$out]"; rm -f "$ran"
}

# bash tests/test_chat.sh <check>: run one check on its own (story T1), after the state no check makes for itself and,
# for stop_and_status, the check whose session it reads; --each runs every check that way. CHAT_CHECK_RAN=<file> lists
# each check run (one_check_runs_alone reads it).
# ---- story K3: the token waits for the plugin (or the session's end, or 15 minutes), and status says why the bot is
# not connected. fast_start runs a session in the background on the stand-in clock (its env assignments as arguments).
ticks() { wc -c < "$FAKE/ticks" | tr -d ' '; }
fast_start() { : > "$FAKE/ticks"; env PATH="$FAKE/clock:$PATH" FAKE_TICKS="$FAKE/ticks" AGENT_CHAT_FORWARD_EVERY=0 "$@" bin/chat start </dev/null >/dev/null 2>&1; }
# gone_within <tenths of a second> <file>
gone_within() { local i=0; while [ -e "$2" ]; do i=$((i+1)); [ "$i" -le "$1" ] || return 1; sleep 0.1; done; }
session_up() { wait_for "[ -f '$FAKE_REC/argv' ] && [ -s '$PIDF' ]" || fail "the session did not start"; }
env_kept_until_bot_pid() {
  reset_rec; rm -f "$CH/.env" "$CH/bot.pid"; fast_start FAKE_BOT_AFTER=200 FAKE_SLEEP=30 & bg=$!
  wait_for "[ -f '$CH/bot.pid' ]" || fail "the late plugin did not start [ticks $(ticks)]"
  assert_eq "$(cat "$FAKE_REC/latetoken" 2>/dev/null)" "$K" "the .env is there for a plugin that starts after the old 60 s (200 ticks)"
  gone_within 10 "$CH/.env" || fail "the .env outlived bot.pid by 1 s"
  bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null; true
}
env_gone_when_session_ends() {
  # the session ends by itself (/exit, a refused question): the start returns then
  reset_rec; rm -f "$CH/.env"; FAKE_NOBOT=1 FAKE_SLEEP=2 bin/chat start </dev/null >/dev/null 2>&1 || fail "start"
  assert_eq "$(cat "$FAKE_REC/filetoken")" "$K" "the session had the .env"
  gone_within 20 "$CH/.env" || fail "the .env outlived the ended session by 2 s"
  # the session is killed (bin/chat stop)
  reset_rec; FAKE_NOBOT=1 FAKE_SLEEP=30 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!; session_up
  [ -e "$CH/.env" ] || fail "the .env went while the session waits for the plugin"
  bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null
  gone_within 20 "$CH/.env" || fail "the .env outlived the stopped session by 2 s"
  # its whole process group is signalled (launchd or systemd stopping the job, a closed terminal): the watcher too
  local sig g; for sig in TERM HUP; do reset_rec; FAKE_NOBOT=1 FAKE_SLEEP=30 perl -e 'setpgrp(0,0); exec @ARGV' bin/chat start </dev/null >/dev/null 2>&1 & g=$!
    session_up; [ -e "$CH/.env" ] || fail "no .env before the $sig"; kill -"$sig" -- -"$g" 2>/dev/null; wait "$g" 2>/dev/null
    gone_within 20 "$CH/.env" || fail "the .env outlived a $sig to the session's process group"; done
  # the session is killed outright (no watcher can act): bin/chat stop removes the .env it owned
  reset_rec; FAKE_NOBOT=1 FAKE_SLEEP=30 perl -e 'setpgrp(0,0); exec @ARGV' bin/chat start </dev/null >/dev/null 2>&1 & g=$!
  session_up; kill -KILL -- -"$g" 2>/dev/null; wait "$g" 2>/dev/null; [ -e "$CH/.env" ] || fail "no .env left to test after a KILL"
  bin/chat stop >/dev/null 2>&1; [ -e "$CH/.env" ] && fail "bin/chat stop left a dead session's .env"
  # a start right after a session ends: the ended session's watcher leaves the new .env alone
  for i in 1 2 3; do reset_rec; FAKE_NOBOT=1 FAKE_SLEEP=1 bin/chat start </dev/null >/dev/null 2>&1
    assert_eq "$(cat "$FAKE_REC/filetoken" 2>/dev/null)" "$K" "start $i right after another: the plugin got the token"; done
  gone_within 20 "$CH/.env" || fail "the last .env outlived its session"; true
}
env_old_watcher_spares_new() {
  # an ended session's watcher that is already deleting when the next start writes its .env: the new .env stays. The
  # ended session's rm is held (a stand-in on its PATH only) until the next session is up, or 3 s if that start waits. The hold ends by itself after 400 steps (20 s or more): a watcher that
  # locks before stop sweeps would otherwise wait for this test, and the test for it
  reset_rec; local h bg i=0; h="$(mktemp -d)"
  printf '#!/bin/bash\ncase "$*" in *telegram/.env) if [ -e "%s/hold" ]; then : > "%s/in"; n=0; while [ ! -e "%s/go" ] && [ $n -lt 400 ]; do n=$((n+1)); "$REAL_SLEEP" 0.05; done; /bin/rm "$@"; : > "%s/out"; exit; fi ;; esac\nexec /bin/rm "$@"\n' "$h" "$h" "$h" "$h" > "$h/rm"; chmod +x "$h/rm"
  PATH="$h:$PATH" FAKE_NOBOT=1 FAKE_SLEEP=30 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!; session_up
  : > "$h/hold"; bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null
  wait_for "[ -e '$h/in' ]" || fail "the ended session's watcher never deleted"
  reset_rec; FAKE_NOBOT=1 FAKE_SLEEP=30 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!
  while ! { [ -f "$FAKE_REC/argv" ] && [ -s "$PIDF" ]; } && [ "$i" -lt 30 ]; do i=$((i+1)); sleep 0.1; done
  : > "$h/go"; wait_for "[ -e '$h/out' ]" || fail "the held rm did not finish"; session_up
  [ -e "$CH/.env" ] || fail "the ended session's watcher deleted the new session's .env"
  bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null; rm -rf "$h"; true
}
env_lock_unopenable() {
  # env.lock that can't be opened (a directory here, which stops root too): the token file is still deleted, by the
  # watcher and by stop's sweep, and a start refuses
  local bg g; reset_rec; rm -rf "$CH/.env" "$CH/env.lock"
  FAKE_NOBOT=1 FAKE_SLEEP=3 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!; session_up
  rm -f "$CH/env.lock"; mkdir "$CH/env.lock"; wait "$bg" 2>/dev/null
  gone_within 20 "$CH/.env" || fail "no lock: the watcher left the .env"
  rmdir "$CH/env.lock"; reset_rec; FAKE_NOBOT=1 FAKE_SLEEP=30 perl -e 'setpgrp(0,0); exec @ARGV' bin/chat start </dev/null >/dev/null 2>&1 & g=$!
  session_up; kill -KILL -- -"$g" 2>/dev/null; wait "$g" 2>/dev/null; [ -e "$CH/.env" ] || fail "no .env left to test after a KILL"
  rm -f "$CH/env.lock"; mkdir "$CH/env.lock"; bin/chat stop >/dev/null 2>&1
  [ -e "$CH/.env" ] && fail "no lock: bin/chat stop left a dead session's .env"
  reset_rec; FAKE_NOBOT=1 FAKE_SLEEP=1 bin/chat start </dev/null >"$FAKE/out" 2>&1 && fail "no lock: the start did not refuse"
  grep -q 'cannot lock' "$FAKE/out" || fail "no lock: the start did not say why [$(cat "$FAKE/out")]"
  [ -e "$FAKE_REC/argv" ] && fail "no lock: a session started"
  [ -e "$CH/.env" ] && fail "no lock: the refused start left a .env"
  rmdir "$CH/env.lock"; true
}
env_hard_cap() {
  # a session that lives on with no plugin: the .env goes at the cap, 900 s by default and at most (1800 ticks)
  local ttl n p; for ttl in "" 5000; do
    reset_rec; fast_start FAKE_NOBOT=1 FAKE_SLEEP=120 AGENT_CHAT_ENV_TTL="$ttl" & bg=$!; session_up; p="$(awk '{print $1}' "$PIDF")"
    gone_within 900 "$CH/.env" || fail "the .env outlived the cap [TTL '$ttl', ticks $(ticks)]"; n="$(ticks)"
    [ "$n" -ge 1798 ] && [ "$n" -le 1802 ] || fail "AGENT_CHAT_ENV_TTL='$ttl' kept the .env $n ticks, not 1800 (900 s)"
    kill -0 "$p" 2>/dev/null || fail "the session ended first (the cap was not what removed it)"
    bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null; done
  # ticks slower than real time (a loaded or sleeping machine): the wall clock still holds the cap (2 s; 8 s by ticks)
  reset_rec; env PATH="$FAKE/clock:$PATH" FAKE_SLOW_TICKS=1 FAKE_NOBOT=1 FAKE_SLEEP=30 AGENT_CHAT_ENV_TTL=2 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!
  session_up; gone_within 45 "$CH/.env" || fail "slow ticks kept the .env past the wall-clock cap"; running_pid_t || fail "the session ended first"
  bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null
  # in real time: a 1 s cap removes it while the session runs; still 0600 in a 0700 folder, read by the plugin
  reset_rec; FAKE_NOBOT=1 FAKE_SLEEP=30 AGENT_CHAT_ENV_TTL=1 bin/chat start </dev/null >/dev/null 2>&1 & bg=$!; session_up
  gone_within 25 "$CH/.env" || fail "a 1 s cap"; running_pid_t || fail "the session ended first"
  assert_eq "$(cat "$FAKE_REC/envmode")" "600" "the .env is 0600"
  assert_eq "$(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777)[2:])' "$CH")" "700" "its folder is 0700"
  grep -qF "$K" "$FAKE_REC/argv" "$FAKE_REC/childenv" && fail "the token is in an argument or the environment"
  bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null; true
}
running_pid_t() { kill -0 "$(awk '{print $1}' "$PIDF")" 2>/dev/null; }
# status_in waiting|no_token|bot_died: the status of a running session in that state (the session is stopped after)
status_in() { local ttl=900 out; [ "$1" != no_token ] || ttl=1
  reset_rec; rm -f "$CH/bot.pid"; FAKE_NOBOT=1 FAKE_SLEEP=30 AGENT_CHAT_ENV_TTL=$ttl bin/chat start </dev/null >/dev/null 2>&1 & bg=$!; session_up
  case "$1" in no_token) gone_within 25 "$CH/.env" || fail "the 1 s cap" ;;
    bot_died) sleep 0 & local dead=$!; wait "$dead"; echo "$dead" > "$CH/bot.pid"; gone_within 20 "$CH/.env" || fail "bot.pid ends the .env" ;; esac
  out="$(bin/chat status 2>&1)"; bin/chat stop >/dev/null 2>&1; wait "$bg" 2>/dev/null; printf '%s\n' "$out"; }
status_reason_waiting() { local out; out="$(status_in waiting)"
  echo "$out" | grep -qF "running, channel not connected (the plugin has not started: answer any question in the chat session's terminal)" || fail "waiting [$out]"; true; }
status_reason_no_token() { local out; out="$(status_in no_token)"
  echo "$out" | grep -qF "running, channel not connected (the plugin did not get the token: stop the session and run bin/chat start again)" || fail "no token [$out]"; true; }
status_reason_bot_died() { local out; out="$(status_in bot_died)"
  echo "$out" | grep -qF "running, channel not connected (the bot stopped: bin/chat logs)" || fail "bot died [$out]"; true; }
status_never_shows_token() { local s out part
  for s in waiting no_token bot_died; do out="$(status_in "$s")"; echo "$out" | grep -q "channel not connected (the " || fail "$s gave no reason [$out]"
    for part in "$K" 123456789 TEST-telegram-token VALUE-abc; do echo "$out" | grep -qF "$part" && fail "status ($s) showed the token [$out]"; done; done; true; }

# story CH4: recording a yes asks first in every session, the hub root's and a focus folder's, however it is written; so
# does writing the answer file. Each sample is tried against the five CH4 rules alone, so no older rule makes it pass.
# A redirect (echo approved > .../asks/x.answer) is not a sample: Claude Code does not match a Bash(...) rule against a
# redirect's target, so only the deny rule stops it. This checks the rule is there; the story records the live check.
answer_guarded() {
  local f r; for f in .claude/settings.json templates/folder-settings.json; do
    python3 -I - "$f" <<'PY' || fail "$f: permissions.ask does not guard a chat answer"
import fnmatch, json, sys
rules = ["Bash(*/chat *answer*)", "Bash(*ade chat*answer*)", "Bash(*chat/asks*)",
         "Edit(~/.agent-hub/**/chat/asks/**)", "Write(~/.agent-hub/**/chat/asks/**)"]
with open(sys.argv[1]) as fh: perms = json.load(fh)["permissions"]
for r in rules: assert perms["ask"].count(r) == 1, (r, perms["ask"].count(r))
assert perms["deny"].count("Edit(~/.agent-hub/**/chat/asks/**)") == 1, "the deny rule that stops a redirect"
hit = lambda c: any(fnmatch.fnmatchcase(c, r[5:-1]) for r in rules if r.startswith("Bash("))
for c in ["bin/chat answer --sender 1 <<'EOF'\n1 abcde\nEOF", "cd bin && ./chat answer --sender 1", "../../bin/chat  answer --sender 1",
          "/x/hub/bin/chat 'answer' --sender 1", "ade chat answer --sender 1", "ade chat  answer --sender 1",
          "echo approved | tee ~/.agent-hub/h/chat/asks/abcde.answer", "cd ~/.agent-hub/h/chat/asks && cp /tmp/y abcde.answer"]:
    assert hit(c), c
for c in ["bin/chat asked abcde", "bin/chat status", "bin/chat forward", "bin/chat agents", "bin/chat say hello", "git status"]:
    assert not hit(c), c
PY
  done
  # a folder from before this story: bin/doctor names the missing rules, and bin/new --settings adds them
  # (in a copy of the test hub: other checks here count its folders)
  local d o S=projects/ch4/.claude/settings.json; d="$(mktemp -d)/hub"; cp -R "$HUB" "$d"
  inD() { (cd "$d" && HUB="$d" "$@"); }; warned() { inD bin/doctor 2>&1 | grep -F 'settings projects/ch4'; }
  inD bin/new projects/ch4 >/dev/null || fail "answer_guarded: bin/new"
  grep -qF '"Bash(*/chat *answer*)"' "$d/$S" || fail "answer_guarded: a new folder lacks the rules"
  o="$(warned)"; ! grep -q 'chat' <<<"$o" || fail "answer_guarded: doctor warns about a new folder [$o]"
  grep -vF -e '*/chat *answer*' -e 'ade chat*answer*' -e 'chat/asks' "$d/$S" > "$d/$S.t"; mv "$d/$S.t" "$d/$S"
  python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$d/$S" || fail "answer_guarded: the old folder's fixture is not JSON"
  o="$(warned)"; for r in 'Bash(*/chat *answer*)' 'Bash(*ade chat*answer*)' 'Bash(*chat/asks*)' 'Edit(~/.agent-hub/**/chat/asks/**)' 'Write(~/.agent-hub/**/chat/asks/**)'; do
    grep -qF -- "$r" <<<"$o" || fail "answer_guarded: doctor does not name $r for an old folder [$o]"; done
  inD bin/new --settings projects/ch4 >/dev/null || fail "answer_guarded: bin/new --settings"
  o="$(warned)"; ! grep -q 'chat' <<<"$o" || fail "answer_guarded: doctor still warns after --settings [$o]"
  # the five ask rules without the deny rule: one ask rule has the same text, so doctor must read the deny list itself
  python3 -I - "$d/$S" <<'PY' || fail "answer_guarded: the fixture without the deny rule"
import json, sys
with open(sys.argv[1]) as fh: s = json.load(fh)
s["permissions"]["deny"].remove("Edit(~/.agent-hub/**/chat/asks/**)")
with open(sys.argv[1], "w") as fh: json.dump(s, fh, indent=2)
PY
  o="$(warned)"; grep -qF 'no deny Edit(~/.agent-hub/**/chat/asks/**) from the template' <<<"$o" || fail "answer_guarded: doctor does not name the missing deny rule [$o]"
  ! grep -qF 'no ask' <<<"$o" || fail "answer_guarded: doctor names an ask rule the folder has [$o]"
  inD bin/new --settings projects/ch4 >/dev/null || fail "answer_guarded: bin/new --settings for the deny rule"
  o="$(warned)"; ! grep -q 'chat' <<<"$o" || fail "answer_guarded: doctor still warns about the deny rule [$o]"
  rm -rf "${d%/hub}"
}
answer_rules_documented() {
  local r t; t="$(awk '/^- \*\*An answer is guarded in every session/{p=1;print;next} p&&/^(- |#)/{exit} p' .ade/context/chat.md | tr -s ' \n' ' ')"
  [ -n "$t" ] || fail "chat.md: no paragraph on how an answer is guarded"
  for r in 'Bash(*/chat *answer*)' 'Bash(*ade chat*answer*)' 'Bash(*chat/asks*)' 'Write(~/.agent-hub/**/chat/asks/**)' \
    'deny `Edit(~/.agent-hub/**/chat/asks/**)`' 'redirect' 'A folder made before this' 'bin/new --settings <folder>' \
    'built from variables' 'script that writes the file'; do
    grep -qF -- "$r" <<<"$t" || fail "chat.md does not say: $r"; done
}
CHECKS="start_launches_channel_session token_short_lived_file missing_token_refuses skip_permissions_refused \
  single_instance stop_and_status start_lock_and_access mode_follows_lock no_terminal_session_ends same_folder_name schedule_installs_chat_job claude_md_forwarded_content_rule channels_from_conf state_per_orchestrator \
  telegram_style_rule review_link_rule answer_needs_owner_permission answer_guarded answer_rules_documented status_card_golden to_agent_notifies forward_agent_events_once forward_partial_failure forward_cap_per_run forward_after_rotation forward_lock start_runs_forwarder auto_notice_once lost_lock_noticed approvals_buttons_or_numbered no_link_preview proactive_text_not_journaled ask_secret ask_broken_check agents_list bot_send_token_on_stdin_only no_terminal_stand_in_api one_check_runs_alone done_after_queued_notes done_without_waiting_when_nothing_queued done_holds_back_no_other_notes done_after_a_failed_note env_kept_until_bot_pid env_gone_when_session_ends env_old_watcher_spares_new env_lock_unopenable env_hard_cap status_reason_waiting status_reason_no_token status_reason_bot_died status_never_shows_token"
run_check() { [ -z "${CHAT_CHECK_RAN:-}" ] || echo "$1" >> "$CHAT_CHECK_RAN"; "$1"; }
if [ "${1:-}" = --each ]; then
  for c in $CHECKS; do
    if o=$(bash "$REPO/tests/test_chat.sh" "$c" </dev/null 2>&1); then echo "ok    $c"; else echo "FAIL  $c"; tail -n 5 <<<"$o"; bad=1; fi
  done; exit "${bad:-0}"
fi
if [ $# -gt 0 ]; then
  known=; for c in $CHECKS; do [ "$c" = "$1" ] && known=1; done
  [ -n "$known" ] || { echo "test_chat.sh: no check named $1 (bash tests/test_chat.sh --each runs them all)" >&2; exit 2; }
  store_token || fail "bin/keys set telegram"
  [ "$1" != stop_and_status ] || o=$( ( run_check single_instance ) 2>&1 ) || fail "the setup check single_instance [$o]"
  run_check "$1" || fail "$1 returned non-zero"; echo ok; exit 0
fi
start_launches_channel_session; token_short_lived_file; missing_token_refuses; skip_permissions_refused
single_instance; stop_and_status; start_lock_and_access; mode_follows_lock; no_terminal_session_ends; same_folder_name; schedule_installs_chat_job; claude_md_forwarded_content_rule; channels_from_conf
state_per_orchestrator
env_kept_until_bot_pid; env_gone_when_session_ends; env_old_watcher_spares_new; env_lock_unopenable; env_hard_cap; status_reason_waiting; status_reason_no_token; status_reason_bot_died; status_never_shows_token
telegram_style_rule; review_link_rule; answer_needs_owner_permission; answer_guarded; answer_rules_documented; status_card_golden; to_agent_notifies; forward_agent_events_once; forward_partial_failure; forward_cap_per_run; forward_after_rotation; forward_lock; start_runs_forwarder; auto_notice_once; lost_lock_noticed; approvals_buttons_or_numbered; no_link_preview; proactive_text_not_journaled; ask_secret; ask_broken_check; agents_list; bot_send_token_on_stdin_only; no_terminal_stand_in_api; one_check_runs_alone
done_after_queued_notes; done_without_waiting_when_nothing_queued; done_holds_back_no_other_notes; done_after_a_failed_note
echo ok
