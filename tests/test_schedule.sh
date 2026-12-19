#!/bin/bash
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"; export AGENT_STATE="$(mktemp -d)"
# dry install: one plist per job, labelled per hub, logs under the state dir; nothing is loaded
L="$(mktemp -d)"; out=$(AGENT_LAUNCHAGENTS="$L" SCHEDULE_DRY=1 bin/schedule install) || fail "schedule install"
P="$L/ai.agent-hub.hub.sync.plist"; [ -f "$P" ] || fail "sync plist written"
echo "$out" | grep -q "wrote $P" || fail "dry install names the sync plist"
plist_ok "$P" || fail "sync plist is not valid"
assert_contains "$P" "<string>ai.agent-hub.hub.sync</string>" "sync label"
assert_contains "$P" "<string>$HUB/bin/sync</string><string>--auto</string>" "sync job runs bin/sync --auto"
grep -q -- "--yes" "$P" && fail "sync job must never run --yes"
assert_contains "$P" "<integer>1800</integer>" "every 30 minutes"
assert_contains "$P" "$AGENT_STATE/logs/sync.log" "sync log in the state dir"
grep -q "{{" "$P" && fail "unfilled placeholder in the sync plist"
[ -d "$AGENT_STATE/logs" ] || fail "logs dir made"
M="$L/ai.agent-hub.hub.monitor.plist"; [ -f "$M" ] || fail "monitor plist written"
plist_ok "$M" || fail "monitor plist is not valid"
assert_contains "$M" "<string>ai.agent-hub.hub.monitor</string>" "monitor label"
assert_contains "$M" "<string>$HUB/bin/monitor</string>" "monitor job runs this hub's bin/monitor"
assert_contains "$M" "<integer>1800</integer>" "monitor every 30 minutes"
assert_contains "$M" "$AGENT_STATE/logs/monitor.log" "monitor log in the state dir"
assert_contains "$M" "$HOME/.local/bin" "monitor PATH has ~/.local/bin"
grep -q "{{" "$M" && fail "unfilled placeholder in the monitor plist"
# HUB_AUTO_SYNC=0 in hub.conf: no sync job (and an earlier one is removed); the other jobs stay
echo HUB_AUTO_SYNC=0 > hub.conf
out=$(AGENT_LAUNCHAGENTS="$L" SCHEDULE_DRY=1 bin/schedule install) || fail "schedule install, auto sync off"
[ -f "$P" ] && fail "auto sync off: sync plist kept"
echo "$out" | grep -q "removed ai.agent-hub.hub.sync" || fail "auto sync off: removal reported"
[ -f "$L/ai.agent-hub.hub.briefing.plist" ] || fail "auto sync off: briefing plist missing"
[ -f "$L/ai.agent-hub.hub.monitor.plist" ] || fail "auto sync off: monitor plist missing"
rm -f hub.conf
# story V7 AC7: on Linux, every unit's PATH starts with ~/.local/node/bin (the hub's node, 20 or newer); a dry install
# into a temp unit folder under a temp HOME, so no real unit is written and no systemctl runs
schedule_path_node() { local u h f n=0; u="$(mktemp -d)"; h="$(mktemp -d)"; echo HUB_CHAT=telegram > hub.conf
  HOME="$h" AGENT_PLATFORM=linux AGENT_SYSTEMD_USER_DIR="$u" SCHEDULE_DRY=1 bin/schedule install > /dev/null || fail "schedule install on Linux"
  for f in "$u"/*.service; do [ -f "$f" ] || continue; n=$((n + 1))
    grep -q "^Environment=\"PATH=$h/.local/node/bin:$h/.bun/bin:" "$f" || fail "$(basename "$f"): PATH starts with ~/.local/node/bin: $(grep PATH "$f")"; done
  assert_eq "$n" 4 "the briefing, monitor, sync and chat units: $(ls "$u")"
  rm -f hub.conf; rm -rf "$u" "$h"; }
schedule_path_node

# story CT2: only a person installs the jobs. Each variable of an agent session is enough; nothing is written or loaded
schedule_install_agent() { local v p l out rc; l="$(mktemp -d)"; printf '#!/bin/bash\necho "$*" >> "%s/calls"\n' "$l" > "$l/tool"; chmod +x "$l/tool"; mkdir "$l/bin"
  for v in launchctl systemctl loginctl; do ln -s "$l/tool" "$l/bin/$v"; done
  for p in macos linux; do for v in $(. bin/lib.sh; agent_session_vars); do
    out="$(env PATH="$l/bin:$PATH" HOME="$l/home" AGENT_STATE="$l/state" AGENT_PLATFORM="$p" AGENT_LAUNCHAGENTS="$l/jobs" AGENT_SYSTEMD_USER_DIR="$l/jobs" "$v=1" bin/schedule install 2>&1)"; rc=$?
    assert_eq "$rc" 2 "$p, $v: refused [$out]"; assert_eq "$out" "schedule: install starts unattended jobs on this machine: a person runs it in a terminal, never an agent session" "$p, $v: one line says why"
    [ ! -e "$l/jobs" ] && [ ! -e "$l/state" ] && [ ! -e "$l/calls" ] || fail "$p, $v: something was written or loaded: $(ls -R "$l")"; done; done
  AGENT_LAUNCHAGENTS="$l/jobs" SCHEDULE_DRY=1 CLAUDECODE=1 bin/schedule install > /dev/null 2>&1 && fail "a dry install writes the jobs launchd loads at login: refused too"
  [ ! -e "$l/jobs" ] || fail "the dry install wrote a job"
  out="$(PATH="$l/bin:$PATH" AGENT_LAUNCHAGENTS="$l/jobs" CLAUDECODE=1 bin/schedule status 2>&1)" || fail "status still answers an agent session: $out"; rm -rf "$l"; }
schedule_install_agent

# story CT1: an ADE Computer has no user service manager. install records the jobs, `bin/schedule run` runs them. Fakes
# only: systemctl (fails while $F/nobus exists), the marker, the runner's clock, the job scripts, claude, bun and the
# chat's sender. No systemd, no bot token, no Bot API. Every process a check starts holds a path under $R in its command
# line, so the trap finds and ends them all, however the test ends.
R="$(mktemp -d)"; F="$R/f"; U="$R/case/units"; RP=""; mkdir -p "$F/bin" "$F/clock.bin"; HUB0="$HUB"
left() { ps -A -ww -o pid= -o command= | grep -F -- "$R/" | grep -v 'grep -F' | awk '{print $1}'; }
end_runner() { local n=0; [ -n "$RP" ] || return 0; kill "$RP" 2>/dev/null
  while kill -0 "$RP" 2>/dev/null && [ "$n" -lt 150 ]; do /bin/sleep 0.1; n=$((n + 1)); done; kill -KILL "$RP" 2>/dev/null; wait "$RP" 2>/dev/null; RP=""; }
sched_cleanup() { local p; exec 2>/dev/null; rm -f "$F"/hold.* "$F/claude.live"; end_runner; for p in $(left); do kill -KILL "$p"; done; }
trap sched_cleanup EXIT

printf '#!/bin/bash\necho "$*" >> "%s/systemctl.argv"\n[ ! -e "%s/nobus" ]\n' "$F" "$F" > "$F/bin/systemctl"
printf '#!/bin/bash\necho Linger=yes\n' > "$F/bin/loginctl"
printf '#!/bin/bash\n[ -e "%s/root" ] && [ "$*" = -u ] && { echo 0; exit 0; }\nexec /usr/bin/id "$@"\n' "$F" > "$F/bin/id"
# the runner's clock: the time in $F/clock (epoch, UTC); a loop turn's `sleep 5` is noted and takes a moment
cat > "$F/clock.bin/date" <<STUB
#!/bin/bash
t="\$(cat "$F/clock")"; /bin/date -r "\$t" "\$@" 2>/dev/null || exec /bin/date -d "@\$t" "\$@"
STUB
printf '#!/bin/bash\n[ "$*" = 5 ] || exec /bin/sleep "$@"\necho 5 >> "%s/slept"; exec /bin/sleep 0.05\n' "$F" > "$F/clock.bin/sleep"
chmod +x "$F"/bin/* "$F"/clock.bin/*
at() { python3 -c 'import calendar, sys, time; print(calendar.timegm(time.strptime(sys.argv[1], "%Y-%m-%d %H:%M:%S")))' "$1" > "$F/clock.new"; mv "$F/clock.new" "$F/clock"; }
past() { [ "$(runs_of "$F/slept")" -ge "$1" ]; }
turns() { ade_wait past $(( $(runs_of "$F/slept") + $1 )) || fail "the runner's loop stopped [$(cat "$F/runner.log")]"; }   # <n> full turns of the loop

# a job script: notes its arguments, environment and folder; fails while $F/fail.<job> exists; while $F/hold.<job>
# exists it runs on, with a child of its own ($F/deaf.<job>: both ignore TERM)
job_stub() { cat > "$HUB/bin/$1" <<STUB
#!/bin/bash
[ ! -e "$F/deaf.$1" ] || trap '' TERM
env > "$F/env.$1"; pwd -P > "$F/cwd.$1"; echo "out of $1"; echo "$1\${*:+ }\$*" >> "$F/jobs"
[ ! -e "$F/own.$1" ] || python3 -c 'import os, sys, time
os.setpgid(0, 0); open(sys.argv[2], "w").close()
while os.path.exists(sys.argv[1]): time.sleep(0.1)' "$F/hold.$1" "$F/own.$1.up" &
if [ -e "$F/hold.$1" ]; then /bin/bash -c 'while [ -e "$F/hold.$1" ]; do /bin/sleep 0.1; done' & while [ -e "$F/hold.$1" ]; do /bin/sleep 0.1; done; fi
[ ! -e "$F/fail.$1" ]
STUB
}
ran() { grep -cx -- "$1" "$F/jobs" 2>/dev/null || true; }
ran_is() { [ "$(ran "$1")" = "$2" ]; }
want() { ade_wait ran_is "$1" "$2" || fail "$3: [$1] ran $(ran "$1") times, want $2 [$(cat "$F/runner.log")]"; }
# computer [hub.conf line...]: a fresh hub, home and state on a fake ADE Computer (no bus, the marker present)
computer() { local n=0; end_runner; cd "$HUB0"; rm -f "$F"/hold.* "$F/claude.live"
  while [ -n "$(left)" ] && [ "$n" -lt 150 ]; do /bin/sleep 0.1; n=$((n + 1)); done   # the last case's watchers
  rm -rf "$R/case" "$F"/hold.* "$F"/fail.* "$F"/deaf.* "$F"/own.* "$F"/env.* "$F"/jobs "$F"/slept "$F"/root "$F"/claude.* "$F"/sent "$F"/runner.log
  mkdir -p "$R/case/home" "$R/case/units" "$F"; cp -R "$HUB0" "$R/case/hub"; HUB="$R/case/hub"; cd "$HUB"; ST="$R/case/state"; U="$R/case/units"
  : > "$F/nobus"; : > "$F/marker"; : > "$F/slept"; : > "$F/jobs"
  export HUB HOME="$R/case/home" AGENT_STATE="$ST" AGENT_SYSTEMD_USER_DIR="$U" AGENT_PLATFORM=linux AGENT_COMPUTER_IMAGE="$F/marker" TZ=UTC PATH="$F/bin:$PATH0"
  if [ $# -gt 0 ]; then printf '%s\n' "$@" > hub.conf; else rm -f hub.conf; fi
  job_stub sync; job_stub monitor; job_stub briefing; at "2026-12-14 07:10:00"; }   # a Monday
PATH0="$PATH"; IMAGE="DISPLAY PLAYWRIGHT_BROWSERS_PATH DISABLE_AUTOUPDATER ADE_NO_AUTO_UPDATE ADE_NO_CLAUDE_UPDATE"   # set by the computer's image
for v in $IMAGE $(bash -c '. bin/lib.sh; agent_session_vars'); do unset "$v"; done   # the suite may itself run in an agent session
live() { [ -f "$ST/schedule/lock/pid" ] && [ "$(cat "$ST/schedule/lock/pid")" = "$RP" ]; }
gone() { ! kill -0 "$1" 2>/dev/null; }
# start_runner: bin/schedule run in the background, in its own process group (so it can be sent INT), on the fake clock
# (tests/run.sh starts this file with "&", so INT is ignored here and bash cannot trap it again: dfl gives it back)
dfl() { exec python3 -c 'import os, signal, sys
for s in (signal.SIGINT, signal.SIGHUP, signal.SIGQUIT, signal.SIGPIPE, signal.SIGXFSZ): signal.signal(s, signal.SIG_DFL)
os.execv(sys.argv[1], sys.argv[1:])' "$@"; }
start_runner() { set -m; ( cd / && LEAK=1 PATH="$F/clock.bin:$PATH" dfl "$BASH" "$HUB/bin/schedule" run ) </dev/null >>"$F/runner.log" 2>&1 & RP=$!; set +m
  ade_wait live || fail "the runner did not start [$(cat "$F/runner.log")]"; turns 2; }
runner_exit() { local s="$SECONDS" rc; ade_wait gone "$RP" || { [ "${2:-10}" -gt 10 ] && ade_wait gone "$RP"; } || fail "$1: the runner still runs"
  wait "$RP"; rc=$?; RP=""; TOOK=$((SECONDS - s)); assert_eq "$rc" 0 "$1: the runner's exit"; [ ! -e "$ST/schedule/lock" ] || fail "$1: the lock is left"; }
install() { bin/schedule install >/dev/null || fail "install on the ADE Computer"; }

sched_computer_install() {   # AC1
  computer HUB_CHAT=telegram; rm -f "$F/marker"
  out="$(bin/schedule install 2>&1)"; assert_eq "$?" 1 "no marker: install fails as before [$out]"
  assert_eq "$out" "schedule: systemctl --user failed (no user session bus? turn lingering on, then log in again)" "no marker: the same line"
  [ ! -e "$ST/schedule/run" ] || fail "no marker: nothing is recorded"
  # the marker's test path counts only with the test flag
  : > "$F/marker"; ( . bin/lib.sh; ade_computer ) || fail "the marker is seen"
  if [ ! -e /etc/ade-computer-image ]; then ( . bin/lib.sh; unset AGENT_PLATFORM_TEST; ade_computer ) && fail "a stray AGENT_COMPUTER_IMAGE counts without AGENT_PLATFORM_TEST=1"; fi
  mkdir -p "$ST/chat"; for f in service-starts service-quick gave-up; do echo 3 > "$ST/chat/$f"; done
  out="$(bin/schedule install 2>&1)"; assert_eq "$?" 0 "install on an ADE Computer [$out]"
  assert_eq "$(printf '%s\n' "$out" | head -1)" "schedule: the ADE Computer runs these jobs: briefing monitor sync chat (bin/schedule run)" "install's line"
  assert_eq "$(printf '%s\n' "$out" | tail -n +2 | cut -c1-31)" "schedule: no runner is on now: " "it says that nothing runs yet, and nothing of systemctl's [$out]"
  assert_eq "$(cat "$ST/schedule/run")" "$(printf 'briefing\nmonitor\nsync\nchat')" "one job per line"
  assert_eq "$(fmode "$ST/schedule/run")" 600 "schedule/run is private"
  assert_eq "$(ls "$U")" "" "no unit is left"
  for f in service-starts service-quick gave-up; do [ ! -e "$ST/chat/$f" ] || fail "install clears chat/$f"; done
  # no runner: every recorded job is absent
  assert_eq "$(bin/schedule status)" "$(printf 'absent  briefing\nabsent  monitor\nabsent  sync\nabsent  chat')" "status without a runner"
  # no systemctl at all, as in the image: nothing of the shell's own message
  mv "$F/bin/systemctl" "$F/systemctl.aside"; printf '#!/bin/bash\necho "systemctl: command not found" >&2; exit 127\n' > "$F/bin/systemctl"; chmod +x "$F/bin/systemctl"
  out="$(bin/schedule install 2>&1)"; assert_eq "$?" 0 "install without systemctl [$out]"; case "$out" in *"not found"*) fail "systemctl's error is shown [$out]" ;; esac; mv "$F/systemctl.aside" "$F/bin/systemctl"
  # a job turned on after the record was written is absent until the next install (bin/server reads it)
  printf 'briefing\nmonitor\n' > "$ST/schedule/run"; assert_eq "$(bin/schedule status)" "$(printf 'absent  briefing\nabsent  monitor\nabsent  sync')" "a job that is on but not recorded"
  # what is off is not recorded, whatever an earlier install recorded
  printf 'HUB_AUTO_SYNC=0\n' > hub.conf; install; assert_eq "$(cat "$ST/schedule/run")" "$(printf 'briefing\nmonitor')" "only the jobs that are on"
  # systemd came to this machine: units as before, the record goes
  rm -f "$F/nobus"; out="$(bin/schedule install 2>&1)"; assert_eq "$?" 0 "install with systemd [$out]"
  [ ! -e "$ST/schedule/run" ] || fail "systemd runs the jobs: schedule/run is removed"
  [ -f "$U/ade-hub-briefing.timer" ] && [ -f "$U/ade-hub-monitor.timer" ] || fail "units as before: $(ls "$U")"
  assert_eq "$(bin/schedule status)" "$(printf 'loaded  ade-hub-briefing.timer\nloaded  ade-hub-monitor.timer')" "status is systemd's again"
  : > "$F/nobus"; install; bin/schedule uninstall >/dev/null || fail "uninstall"; [ ! -e "$ST/schedule/run" ] || fail "uninstall removes the record"
  # a record that cannot be written or removed is said (a mv and an rm that fail, first on PATH)
  install; mkdir -p "$R/case/no"; printf '#!/bin/bash\nexit 1\n' > "$R/case/no/mv"; chmod +x "$R/case/no/mv"
  out="$(PATH="$R/case/no:$PATH" bin/schedule install 2>&1)"; assert_eq "$?" 1 "install: the record cannot be written [$out]"; case "$out" in *"cannot write $ST/schedule/run"*) ;; *) fail "install says why [$out]" ;; esac
  mv "$R/case/no/mv" "$R/case/no/rm"; out="$(PATH="$R/case/no:$PATH" bin/schedule uninstall 2>&1)"; assert_eq "$?" 1 "uninstall: the record cannot be removed [$out]"
  case "$out" in *"cannot remove $ST/schedule/run"*) ;; *) fail "uninstall says why [$out]" ;; esac
}

sched_computer_clash() {   # a second hub with this hub's name changes nothing of the first one's, and says why
  computer HUB_CHAT=telegram; install; start_runner; mkdir -p "$ST/chat"; : > "$ST/chat/gave-up"; cp -R "$HUB" "$R/case/twin"
  out="$(HUB="$R/case/twin" "$R/case/twin/bin/schedule" install 2>&1)"; assert_eq "$?" 2 "the same name: install refuses [$out]"; case "$out" in *"already used by the hub at"*) ;; *) fail "it says why [$out]" ;; esac
  [ -e "$ST/chat/gave-up" ] || fail "the first hub's crash-loop stop stays"
  out="$(HUB="$R/case/twin" "$R/case/twin/bin/schedule" uninstall 2>&1)"; assert_eq "$?" 2 "the same name: uninstall refuses [$out]"
  assert_eq "$(cat "$ST/schedule/run")" "$(printf 'briefing\nmonitor\nsync\nchat')" "the first hub's record stays"; turns 2; live || fail "its runner lives"; end_runner
}

sched_run_jobs() {   # AC2
  computer HUB_BRIEFING_HOUR=8 HUB_BRIEFING_MINUTE=5; install; start_runner; turns 3
  assert_eq "$(cat "$F/jobs")" "" "a first start waits for the next time"
  assert_eq "$(bin/schedule status)" "$(printf 'loaded  briefing\nloaded  monitor\nloaded  sync')" "status with a live runner"
  at "2026-12-14 07:30:02"; want "sync --auto" 1 "the half hour"; want monitor 1 "the half hour"; turns 3
  at "2026-12-14 07:59:59"; turns 3; want "sync --auto" 1 "once per half hour"; want monitor 1 "once per half hour"
  # the unit's command, folder, PATH and log; a clean environment
  SCHEDULE_DRY=1 AGENT_SYSTEMD_USER_DIR="$R/case/dry" bin/schedule install >/dev/null || fail "dry install"
  for j in sync monitor; do grep -qxF "Environment=\"$(grep '^PATH=' "$F/env.$j")\"" "$R/case/dry/ade-hub-$j.service" || fail "$j: the unit's PATH [$(grep '^PATH=' "$F/env.$j")]"
    assert_eq "$(cat "$F/cwd.$j")" "$(pwd -P)" "$j runs at the hub root"; assert_contains "$ST/logs/$j.log" "out of $j" "$j's log"
    assert_eq "$(sed 's/=.*//' "$F/env.$j" | grep -vxE 'HOME|PATH|LANG|LC_ALL|USER|LOGNAME|SHELL|TMPDIR|TZ|SSH_AUTH_SOCK|XDG_RUNTIME_DIR|DBUS_SESSION_BUS_ADDRESS|AGENT_STATE|PWD|OLDPWD|SHLVL|_')" "" "$j: a clean environment"
    assert_contains "$F/env.$j" "AGENT_STATE=$ST" "$j keeps AGENT_STATE"; done
  # a job that still runs is not started again, and its missed times are not made up; a failed one ends nothing
  : > "$F/hold.sync"; : > "$F/fail.monitor"; at "2026-12-14 08:00:00"; want "sync --auto" 2 "08:00"; want monitor 2 "08:00"; turns 3; want briefing 0 "before the set time"
  : > "$F/fail.briefing"; at "2026-12-14 08:05:00"; want briefing 1 "the set time"; turns 3
  at "2026-12-14 08:30:00"; want monitor 3 "after a failure"; turns 3; want "sync --auto" 2 "not while the last one runs"
  rm -f "$F/hold.sync"; turns 8; want "sync --auto" 2 "a time missed while running is not made up"
  at "2026-12-14 09:00:00"; want "sync --auto" 3 "09:00"; want monitor 4 "09:00"; turns 3; want briefing 1 "once a day, though it failed"
  kill "$RP"; runner_exit "TERM"
  # a restart the same day, then one the next morning, after times were missed (Persistent=true)
  start_runner; turns 3; want briefing 1 "once a day, after a restart too"; want "sync --auto" 3 "no second start in the half hour"
  kill "$RP"; runner_exit "TERM"; at "2026-12-15 07:40:00"; start_runner; want "sync --auto" 4 "a missed half hour runs once at the start"; want monitor 5 "the same"
  turns 3; want briefing 1 "not before its time"; at "2026-12-15 23:10:00"; want briefing 2 "Tuesday"
  # never at the weekend; Monday again
  at "2026-12-19 08:05:00"; want monitor 7 "Saturday"; turns 3; at "2026-12-20 12:00:00"; want monitor 8 "Sunday"; turns 3; want briefing 2 "no briefing at the weekend"
  # a new time in hub.conf counts from the next install, without a restart (8 and 09: not octal)
  printf 'HUB_BRIEFING_HOUR=09\nHUB_BRIEFING_MINUTE=08\n' > hub.conf; install; at "2026-12-21 09:07:00"; want monitor 9 "Monday"; turns 3; want briefing 2 "before the new time"
  at "2026-12-21 09:08:00"; want briefing 3 "the new time"
  # a clock that was far ahead does not stop the jobs until it is caught up
  at "2027-12-21 09:08:00"; want monitor 10 "a year ahead"; at "2026-12-21 10:01:00"; turns 3; at "2026-12-21 10:30:00"; want monitor 11 "the clock set back"
  # a first start after the set time waits for the next day
  end_runner; computer HUB_BRIEFING_HOUR=8; at "2026-12-14 10:00:00"; install; start_runner; turns 3; want briefing 0 "first start after the time"
  end_runner; start_runner; turns 2; want briefing 0 "and after a restart"; at "2026-12-15 08:00:00"; want briefing 1 "the next day"
  end_runner; computer HUB_BRIEFING_HOUR=8; install; start_runner; turns 2; end_runner; at "2026-12-14 08:20:00"; start_runner; want briefing 1 "a time missed after the first start"
  end_runner
}

# the real bin/chat with a fake claude (a session ends at once, or lives while $F/claude.live exists), bun and sender
chat_computer() { computer 'export HUB_CHAT=telegram AGENT_PLATFORM=linux AGENT_PLATFORM_TEST=1 AGENT_CHAT_FORWARD_EVERY=0 AGENT_TELEGRAM_API=http://127.0.0.1:9' \
    "export AGENT_CHAT_SEND='$F/bin/send' AGENT_SYSTEMD_USER_DIR='$U' CLAUDE_HOME='$CLAUDE_HOME'"
  mkdir -p "$HOME/.local/bin" "$HOME/.bun/bin" "$ST/channels/telegram"; cp "$F/bin/systemctl" "$HOME/.local/bin/"
  printf '#!/bin/bash\ncat >> "%s/sent"; echo >> "%s/sent"\n' "$F" "$F" > "$F/bin/send"; printf '#!/bin/bash\nexit 0\n' > "$HOME/.bun/bin/bun"
  cat > "$HOME/.local/bin/claude" <<STUB
#!/bin/bash
env > "$F/env.claude"; wc -l < "$F/slept" >> "$F/claude.log"; while [ -e "$F/claude.live" ]; do /bin/sleep 0.1; done
STUB
  chmod +x "$F/bin/send" "$HOME/.local/bin/claude" "$HOME/.bun/bin/bun"
  printf '{"dmPolicy": "allowlist", "allowFrom": ["99887766"], "groups": {}}\n' > "$ST/channels/telegram/access.json"
  printf '%s\n' "123456789:TEST-telegram-token-VALUE-abc" | bin/keys set telegram >/dev/null 2>&1 || fail "the test token is stored"; }
sessions() { runs_of "$F/claude.log"; }
sessions_is() { [ "$(sessions)" = "$1" ]; }
sessions_want() { ade_wait sessions_is "$1" || ade_wait sessions_is "$1" || fail "$2: $(sessions) sessions, want $1 [$(cat "$F/runner.log" "$ST/logs/chat.log")]"; }
told() { grep -c 'login expired' "$F/sent" 2>/dev/null || true; }
chat_pid() { awk '{print $1; exit}' "$ST/chat/chat.pid" 2>/dev/null; }
no_env() { [ ! -e "$ST/channels/telegram/.env" ]; }

sched_run_chat() {   # AC3
  chat_computer; install; start_runner; sessions_want 3 "started again after it ends"
  ade_wait test -e "$ST/chat/gave-up" || fail "it gives up after R1's limit"; ade_wait test -s "$F/sent" || fail "the owner is told"; turns 15
  assert_eq "$(sessions)" 3 "not started again"; assert_eq "$(told)" 1 "the owner is told once [$(cat "$F/sent")]"
  assert_eq "$(wc -l < "$ST/chat/service-starts" | tr -d ' ')" 3 "three service starts"
  # 6 turns of 5 s between two starts, at least
  awk 'NR>1 && $1 - p < 6 {bad=1} {p=$1} END{exit bad}' "$F/claude.log" || fail "30 s between two starts [$(cat "$F/claude.log")]"
  assert_contains "$F/env.claude" "AGENT_CHAT_SERVICE=1" "a service start"; assert_contains "$F/env.claude" "TERM=xterm-256color" "the unit's TERM"
  grep -q '^LEAK=' "$F/env.claude" && fail "the runner's variables reach the session"
  assert_eq "$(bin/schedule status)" "$(printf 'loaded  briefing\nloaded  monitor\nloaded  sync\nabsent  chat')" "chat is absent once it gave up"
  # install again: the running runner picks it up
  : > "$F/claude.live"; install; sessions_want 4 "install ends the stop"; assert_eq "$(told)" 1 "nothing new is sent"
  assert_eq "$(bin/schedule status | tail -1)" "loaded  chat" "chat is loaded again"
  # the runner ends the session by its pid: the watcher that deletes the token's .env outlives it
  ade_wait chat_pid >/dev/null; [ -f "$ST/channels/telegram/.env" ] || fail "the session's .env (the check below needs it)"
  p="$(chat_pid)"; kill "$RP"; runner_exit "TERM"; gone "$p" || fail "TERM ends the chat session"; ade_wait no_env || fail "the token's .env is left"
  # a person's own session: the runner waits, and counts no quick restart
  rm -f "$F/claude.live" "$ST"/chat/service-*; printf '#!/bin/bash\nwhile [ -e "%s/hold.person" ]; do /bin/sleep 0.1; done\n' "$F" > "$F/person"; : > "$F/hold.person"
  bash "$F/person" --channels x --remote-control hub </dev/null >/dev/null 2>&1 & p=$!; echo "$p now" > "$ST/chat/chat.pid"
  start_runner; turns 15; assert_eq "$(sessions)" 4 "not started while a person's session is on"; [ ! -e "$ST/chat/service-starts" ] || fail "no service start is counted"
  : > "$F/claude.live"; rm -f "$F/hold.person"; wait "$p"; sessions_want 5 "started once that session ended"; end_runner
  # a pid file left by an earlier container, its pid now another program's, holds nothing up
  /bin/sleep 300 & p=$!; echo "$p now" > "$ST/chat/chat.pid"; start_runner; ade_wait sessions_is 6; n="$(sessions)"; kill "$p"; wait "$p" 2>/dev/null; assert_eq "$n" 6 "a reused pid is no session"
  end_runner
  # nor does that pid when it is another hub's session now, in either file
  : > "$F/hold.person"; bash "$F/person" --channels x --remote-control otherhub </dev/null >/dev/null 2>&1 & p=$!
  echo "$p now" > "$ST/chat/chat.pid"; mkdir -p "$ST/chat/lock"; echo "$p" > "$ST/chat/lock/pid"; start_runner; ade_wait sessions_is 7; n="$(sessions)"; end_runner
  rm -f "$F/hold.person"; wait "$p"; assert_eq "$n" 7 "another hub's session holds nothing up"
  # a bin/chat that still starts (it has the lock, no session yet), by a relative path: the runner waits
  : > "$F/hold.person"; rm -rf "$ST/chat/lock" "$ST"/chat/service-* "$ST/chat/chat.pid"; mkdir -p "$ST/chat/lock" "$R/case/rel/bin"; cp "$F/person" "$R/case/rel/bin/chat"
  ( cd "$R/case/rel" && exec /bin/bash bin/chat start "$R/" ) </dev/null >/dev/null 2>&1 & p=$!; echo "$p" > "$ST/chat/lock/pid"
  start_runner; turns 10; assert_eq "$(sessions)" 7 "not started while another bin/chat holds the lock"; rm -f "$F/hold.person"; wait "$p"; end_runner
}

sched_run_left() {   # a runner killed outright leaves its chat session: the next runner, or uninstall, ends it
  chat_computer; : > "$F/claude.live"; install; start_runner; sessions_want 1 "the chat session"; ade_wait chat_pid >/dev/null; p="$(chat_pid)"
  kill -KILL "$RP"; wait "$RP" 2>/dev/null; RP=""; kill -0 "$p" 2>/dev/null || fail "the session is left (the check needs it)"
  start_runner; ade_wait gone "$p" || fail "the next runner ends the session an earlier one started"; sessions_want 2 "and starts its own"; ade_wait chat_pid >/dev/null; p="$(chat_pid)"
  kill -KILL "$RP"; wait "$RP" 2>/dev/null; RP=""; kill -0 "$p" 2>/dev/null || fail "the second session is left"
  bin/schedule uninstall >/dev/null || fail "uninstall without a runner"; gone "$p" || fail "uninstall ends the session too"; ade_wait no_env || fail "the token's .env is left"
  # the session and its watcher killed too: the .env they left goes with the next runner or uninstall, a live session's stays
  d="$ST/channels/telegram"; echo x > "$d/.env"; echo 999999 > "$d/env.owner"; install; bin/schedule uninstall >/dev/null; no_env || fail "uninstall: a dead session's .env is left"
  rm -f "$F/claude.live"; : > "$F/hold.person"; printf '#!/bin/bash\nwhile [ -e "%s/hold.person" ]; do /bin/sleep 0.1; done\n' "$F" > "$F/person"
  bash "$F/person" --channels x --remote-control hub </dev/null >/dev/null 2>&1 & p=$!; echo "$p now" > "$ST/chat/chat.pid"; echo x > "$d/.env"; echo "$p" > "$d/env.owner"
  install; start_runner; turns 2; end_runner; bin/schedule uninstall >/dev/null; kill -0 "$p" 2>/dev/null || fail "a person's session is ended"; [ -e "$d/.env" ] || fail "a live session keeps its .env"; rm -f "$F/hold.person" "$d/.env"; wait "$p"
}

sched_run_deaf_chat() {   # under util-linux script the session is a child in its own process group: KILL reaches it too
  chat_computer; : > "$F/claude.live"; printf '#!/bin/bash\ntrap "" TERM HUP\n' > "$F/claude.new"; tail -n +2 "$HOME/.local/bin/claude" >> "$F/claude.new"; cat "$F/claude.new" > "$HOME/.local/bin/claude"
  cat > "$HOME/.local/bin/script" <<'STUB'
#!/usr/bin/env python3
import os, signal, sys
if "--version" in sys.argv: print("script from util-linux 2.39"); sys.exit()
c = os.fork()
if c == 0: os.setsid(); os.execv("/bin/sh", ["sh", "-c", sys.argv[sys.argv.index("-c") + 1]])
signal.signal(signal.SIGTERM, lambda *a: (os.kill(c, signal.SIGTERM), sys.exit(143)))
os.waitpid(c, 0)
STUB
  chmod +x "$HOME/.local/bin/script"; install; start_runner; sessions_want 1 "a session under script"; ade_wait test -s "$ST/chat/lock/session.pid" || fail "its pid is kept"; p="$(cat "$ST/chat/lock/session.pid")"
  kill "$RP"; runner_exit "TERM, a session that ignores it" 20; ade_wait gone "$p" || fail "the session under script is left"; rm -f "$F/claude.live"
}

sched_run_one() {   # AC4
  computer; install; start_runner; p="$RP"
  out="$(bin/schedule run 2>&1)"; assert_eq "$?" 2 "a second runner refuses [$out]"
  assert_eq "$out" "schedule: a runner already runs this hub's jobs (pid $p)" "it says why"; live || fail "the first runner keeps its lock"; kill -0 "$p" || fail "the first runner lives"
  # killed outright, it leaves its lock: the next one takes it
  kill -KILL "$RP"; wait "$RP" 2>/dev/null; assert_eq "$(bin/schedule status | head -1)" "absent  briefing" "a dead runner's lock is no runner"; start_runner
  # the lock taken over by another runner (its start time no longer matched): this one ends, and leaves that lock alone
  : > "$F/hold.sync"; at "2026-12-14 07:30:00"; want "sync --auto" 1 "a running job"; echo $$ > "$ST/schedule/lock/pid"; ade_wait gone "$RP" || fail "two runners live on"; wait "$RP"; assert_eq "$?" 0 "it ends"; RP=""
  assert_eq "$(said "lost its lock")" 1 "it says why [$(cat "$F/runner.log")]"; assert_eq "$(left)" "" "with its jobs"; assert_eq "$(cat "$ST/schedule/lock/pid")" "$$" "the other runner's lock stays"; rm -rf "$ST/schedule/lock"
  # a state folder that cannot be written is not "already runs"
  chmod 500 "$ST/schedule"; out="$(bin/schedule run 2>&1)"; rc=$?; chmod 700 "$ST/schedule"; assert_eq "$rc" 1 "no lock can be made [$out]"; assert_eq "$out" "schedule: cannot write in $ST/schedule" "it says so"
  mv "$ST/logs" "$ST/logs.aside"; echo x > "$ST/logs"; out="$(bin/schedule run 2>&1)"; assert_eq "$?" 1 "no logs folder [$out]"; assert_eq "$out" "schedule: cannot write in $ST/logs" "it says so"; rm -f "$ST/logs"
}

sched_run_agent() {   # AC5, and the other refusals
  refuses() { local out rc; out="$("${@:3}" bin/schedule run 2>&1)"; rc=$?; assert_eq "$rc" 2 "$1: refused [$out]"; assert_eq "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 1 "$1: one line [$out]"
    case "$out" in "schedule: "*"$2"*) ;; *) fail "$1: says why [$out]" ;; esac; [ ! -e "$ST/schedule/lock" ] || fail "$1: no lock is taken"; assert_eq "$(cat "$F/jobs")" "" "$1: nothing starts"; }
  computer; refuses "nothing recorded" "bin/schedule install" env; install
  refuses "an agent session" "agent session" env CLAUDECODE=1; refuses "an agent session" "agent session" env CLAUDE_CODE_SESSION_ID=x
  : > "$F/root"; refuses root "never as root" env; rm -f "$F/root"
  refuses macOS "launchd" env AGENT_PLATFORM=macos
  o="$(cat "$ST/hub-path")"; mkdir -p "$R/case/other"; echo "$R/case/other" > "$ST/hub-path"; refuses "a claimed name" "$R/case/other" env; echo "$o" > "$ST/hub-path"
}

sched_run_wait() {   # AC3: the 30 s count from the session's end, and the runner ends chat alone, not its group
  computer 'export HUB_CHAT=telegram'
  cat > "$HUB/bin/chat" <<STUB
#!/bin/bash
echo "start \$(wc -l < "$F/slept")" >> "$F/turns"
if [ -e "$F/hold.chat" ]; then   # a watcher in the session's group, as the one that deletes the token's .env
  /bin/bash -c 'trap "echo x > \"$F/watcher.term\"; exit" TERM; : > "$F/watcher.on"; while kill -0 \$1 2>/dev/null; do /bin/sleep 0.1; done; : > "$F/watcher.done"' w \$\$ &
  while [ -e "$F/hold.chat" ]; do /bin/sleep 0.1; done; fi
echo "end \$(wc -l < "$F/slept")" >> "$F/turns"
STUB
  rm -f "$F/turns" "$F"/watcher.*; install; start_runner; third() { [ "$(grep -c start "$F/turns" 2>/dev/null)" -ge 3 ]; }; ade_wait third || fail "chat is started again"
  awk '$1=="end"{e=$2} $1=="start" && NR>1 && $2 - e < 6 {bad=1} END{exit bad}' "$F/turns" || fail "30 s (6 turns) from an end to the next start [$(cat "$F/turns")]"
  : > "$F/hold.chat"; ade_wait test -e "$F/watcher.on" || fail "the held session"; kill "$RP"; runner_exit "TERM, chat alone"
  ade_wait test -e "$F/watcher.done" || fail "the watcher outlives the session"; [ ! -e "$F/watcher.term" ] || fail "TERM reached the session's group"
}

sched_run_stop() {   # bin/chat stop and test, uninstall, TERM and INT with jobs running
  chat_computer; : > "$F/claude.live"; install; start_runner; sessions_want 1 "the chat session"; ade_wait chat_pid >/dev/null; p="$(chat_pid)"
  # between two sessions too: the runner would start the orchestrator at any moment
  mv "$ST/chat/chat.pid" "$ST/chat/pid.aside"; out="$(AGENT_CHAT_TEST_TIMEOUT=1 bin/chat test 2>&1)"; assert_eq "$?" 1 "chat test refuses [$out]"
  case "$out" in *"bin/chat stop, then bin/chat test telegram"*) ;; *) fail "chat test says what to do [$out]" ;; esac; mv "$ST/chat/pid.aside" "$ST/chat/chat.pid"
  # the record cannot be changed: the session ends all the same, and stop says the schedule will start it again
  mkdir -p "$R/case/no"; printf '#!/bin/bash\nexit 1\n' > "$R/case/no/mv"; chmod +x "$R/case/no/mv"; out="$(PATH="$R/case/no:$PATH" bin/chat stop 2>&1)"; assert_eq "$?" 1 "chat stop, the record stays [$out]"
  case "$out" in *"cannot change $ST/schedule/run"*) ;; *) fail "chat stop says what it could not do [$out]" ;; esac; gone "$p" || fail "chat stop ends the session first of all"; sessions_want 2 "the runner starts it again"; ade_wait chat_pid >/dev/null; p="$(chat_pid)"
  out="$(bin/chat stop 2>&1)"; assert_eq "$?" 0 "chat stop [$out]"; gone "$p" || fail "chat stop ends the session"
  case "$out" in *"bin/schedule install"*"stopped (pid $p)") ;; *) fail "chat stop says how to turn it on again [$out]" ;; esac
  assert_eq "$(cat "$ST/schedule/run")" "$(printf 'briefing\nmonitor\nsync')" "chat leaves the record, the rest stays"; assert_eq "$(fmode "$ST/schedule/run")" 600 "still private"
  turns 15; assert_eq "$(sessions)" 2 "chat stop stays stopped"; live || fail "the runner lives on"
  install; sessions_want 3 "install turns it on again"; ade_wait chat_pid >/dev/null; p="$(chat_pid)"
  # chat turned off in hub.conf: install ends the session, as systemd's does
  cp hub.conf "$R/case/conf"; echo 'export HUB_CHAT=' >> hub.conf; install; ade_wait gone "$p" || fail "install without chat ends the session"; turns 8; assert_eq "$(sessions)" 3 "and starts none"
  cp "$R/case/conf" hub.conf; install; sessions_want 4 "on again"; ade_wait chat_pid >/dev/null; p="$(chat_pid)"
  # uninstall: the runner ends its children, the job's own children too, and exits 0
  : > "$F/hold.sync"; at "2026-12-14 07:30:00"; want "sync --auto" 1 "a running job"; bin/schedule uninstall >/dev/null 2>&1 || fail "uninstall"; runner_exit uninstall
  [ ! -e "$ST/schedule/run" ] || fail "uninstall removes the record"; gone "$p" || fail "uninstall ends the session"; [ -z "$(left)" ] || /bin/sleep 11; assert_eq "$(left)" "" "no process is left after uninstall"
  # INT, then TERM with a job that ignores it: KILL after the wait
  install; start_runner; : > "$F/hold.monitor"; at "2026-12-14 08:00:00"; want monitor 2 "INT: a running job"; kill -INT "$RP"; runner_exit INT
  # a job's child in its own process group (timeout, in bin/monitor) ends with it; HUP and QUIT end the runner as TERM does
  start_runner; : > "$F/own.monitor"; at "2026-12-14 09:00:00"; want monitor 3 "HUP: a running job"; ade_wait test -e "$F/own.monitor.up" || fail "the child has its own group"; kill -HUP "$RP"; runner_exit HUP; ps -A -o command= | grep -F "$F/hold.monitor" | grep -vq 'grep -F' && fail "a job's child in its own group is left"
  rm -f "$F/own.monitor"; start_runner; kill -QUIT "$RP"; runner_exit QUIT
  rm -f "$F/claude.live"; : > "$F/deaf.monitor"; printf 'HUB_AUTO_SYNC=0\n' > hub.conf; install; start_runner; at "2026-12-14 09:30:00"; want monitor 4 "TERM: a running job"
  kill "$RP"; runner_exit "TERM, a job that ignores it" 20; [ "$TOOK" -le 14 ] || fail "about 10 s, then KILL (took $TOOK s)"; ps -A -o command= | grep -F "$F/hold.monitor" | grep -vq 'grep -F' && fail "the job that ignored TERM is left"
  return 0
}
said() { grep -c -- "$1" "$F/runner.log" 2>/dev/null || true; }
said_it() { [ "$(said "$1")" -gt 0 ]; }

sched_run_image_env() {   # what the image sets with ENV reaches the jobs (a child of the runner is no login shell)
  computer; install
  own="SSH_AUTH_SOCK XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS"; for v in $IMAGE $own; do export "$v=of-$v"; done; export LC_ALL=C; start_runner; for v in $IMAGE $own LC_ALL; do unset "$v"; done
  at "2026-12-14 07:30:00"; want monitor 1 "the half hour"; for v in $IMAGE $own; do assert_contains "$F/env.monitor" "$v=of-$v" "the image's $v"; done
  assert_contains "$F/env.monitor" "LC_ALL=C" "the locale"; assert_contains "$F/env.monitor" "TZ=UTC" "the time zone"; end_runner
  case "$(. bin/lib.sh; SSH_AUTH_SOCK=of-sock tmux_env)" in *"SSH_AUTH_SOCK="*of-sock*) ;; *) fail "tmux_env still passes the same names" ;; esac
  ( . bin/lib.sh; case " $(clean_env_names) " in *" DISPLAY "*) exit 1 ;; esac ) || fail "tmux_env's list stays as it is"
}

sched_run_unwritable() {   # a start that cannot be recorded or logged does not happen, and is said once
  computer; install; start_runner; turns 2
  chmod 500 "$ST/schedule"; at "2026-12-14 07:30:00"; turns 8; n="$(cat "$F/jobs")"; chmod 700 "$ST/schedule"
  assert_eq "$n" "" "nothing starts while its time cannot be kept"; assert_eq "$(said "cannot write")" 1 "one line, not one per turn [$(cat "$F/runner.log")]"
  want monitor 1 "once it can be kept"; want "sync --auto" 1 "once it can be kept"; turns 3; want monitor 1 "and only once"
  rm -rf "$ST/logs"; at "2026-12-14 08:00:00"; want monitor 2 "the logs folder is gone"; assert_contains "$ST/logs/monitor.log" "out of monitor" "it is made again"; assert_eq "$(fmode "$ST/logs")" 700 "and private"
  want "sync --auto" 2 "08:00"; turns 2; rm -rf "$ST/logs"; echo x > "$ST/logs"; at "2026-12-14 08:30:00"; turns 8; want monitor 2 "no log can be written"
  assert_eq "$(said "cannot write")" 2 "one more line [$(cat "$F/runner.log")]"; rm -f "$ST/logs"; want monitor 3 "the time was not taken as run"; end_runner
}

sched_computer_time() {   # a briefing time that never comes is refused on the computer
  for t in "HUB_BRIEFING_HOUR=25" "HUB_BRIEFING_HOUR=24" "HUB_BRIEFING_MINUTE=75" "HUB_BRIEFING_MINUTE=60"; do computer "$t"
    out="$(bin/schedule install 2>&1)"; assert_eq "$?" 2 "$t is refused [$out]"; assert_eq "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 1 "$t: one line [$out]"
    case "$out" in "schedule: "*HUB_BRIEFING_HOUR*HUB_BRIEFING_MINUTE*) ;; *) fail "$t: says what is wrong [$out]" ;; esac
    [ ! -e "$ST/schedule/run" ] && [ -z "$(ls "$U")" ] || fail "$t: nothing is recorded"; done
  rm -f "$F/nobus"; bin/schedule install >/dev/null 2>&1 || fail "with systemd, as before"; : > "$F/nobus"; rm -rf "$U"/*
  computer HUB_BRIEFING_HOUR=23 HUB_BRIEFING_MINUTE=59; install
  # a refused install leaves the crash-loop stop as it was
  mkdir -p "$ST/chat"; : > "$ST/chat/gave-up"; printf 'HUB_CHAT=telegram\nHUB_BRIEFING_HOUR=25\n' > hub.conf; bin/schedule install >/dev/null 2>&1; [ -e "$ST/chat/gave-up" ] || fail "a refused install cleared the crash-loop stop"
  # an hour that is no number: install refuses; run, status and uninstall still work
  echo HUB_BRIEFING_HOUR=8am > hub.conf; bin/schedule install >/dev/null 2>&1; assert_eq "$?" 2 "install refuses 8am"; out="$(bin/schedule status 2>&1)"; assert_eq "$? $out" "0 $(printf 'absent  briefing\nabsent  monitor\nabsent  sync')" "status with 8am"
  start_runner; turns 2; assert_eq "$(said "HUB_BRIEFING_HOUR")" 1 "the runner says it once"; bin/schedule uninstall >/dev/null 2>&1; assert_eq "$?" 0 "uninstall with 8am"; runner_exit "uninstall with 8am"; rm -f "$F/runner.log"; echo HUB_BRIEFING_HOUR=23 > hub.conf; install
  # hub.conf broken after install: said once, and the briefing is not lost
  echo HUB_BRIEFING_HOUR=25 > hub.conf; start_runner; turns 4; assert_eq "$(said "HUB_BRIEFING_HOUR")" 1 "the runner says it once [$(cat "$F/runner.log")]"
  at "2026-12-14 08:00:00"; want briefing 1 "8:00 without a time it can use"; end_runner
}

sched_run_pipe() {   # its output's reader is gone (bin/schedule run | head -1): it runs on, and TERM still ends it cleanly
  computer; install; : > "$F/fail.monitor"; ( cd / && LEAK=1 PATH="$F/clock.bin:$PATH" dfl "$BASH" "$HUB/bin/schedule" run </dev/null 2>&1 | head -1 > "$F/first" ) &
  on() { [ -s "$ST/schedule/lock/pid" ] && [ -s "$F/first" ]; }; ade_wait on || fail "the runner starts"; p="$(cat "$ST/schedule/lock/pid")"; turns 2
  at "2026-12-14 07:30:00"; want monitor 1 "a job that fails, which is said"; turns 3; at "2026-12-14 08:00:00"; want monitor 2 "it runs on"; turns 3
  kill "$p"; ade_wait gone "$p" || fail "TERM ends it"; [ ! -e "$ST/schedule/lock" ] || fail "the lock is left"; rm -f "$F/fail.monitor"
}

sched_run_unknown() {   # only the known names are jobs; a line is never a path
  computer; install; job_stub evil; job_stub recover; printf '\nsync\r\nevil\n../bin/evil\n%s/bin/evil\n*\nrecover\nmonitor' "$HUB" > "$ST/schedule/run"; start_runner; turns 2
  at "2026-12-14 08:00:00"; want monitor 1 "a known name, its line unended"; turns 3; assert_eq "$(cat "$F/jobs")" monitor "nothing else starts"
  assert_eq "$(bin/schedule status)" "$(printf 'absent  briefing\nloaded  monitor\nabsent  sync')" "status lists the known names, and what is on"; end_runner
}

sched_run_moved() {   # the hub's folder moved, or its name taken by another: the runner ends, the new one can run
  computer; install; start_runner; : > "$F/hold.sync"; at "2026-12-14 07:30:00"; want "sync --auto" 1 "a running job"
  # an update replaces the script: gone for a moment is not gone
  mv bin/schedule bin/aside; /bin/sleep 0.4; mv bin/aside bin/schedule; turns 3; live || fail "a script replaced by an update ends nothing"
  mv "$HUB" "$R/case/moved"; runner_exit "the folder moved"; assert_eq "$(said "moved or")" 1 "it says why [$(cat "$F/runner.log")]"; assert_eq "$(left)" "" "its children are ended"
  rm -f "$F/hold.sync"; HUB="$R/case/moved"; cd "$HUB"; install; start_runner; turns 2
  mkdir -p "$R/case/other/bin"; cp -R bin/. "$R/case/other/bin"; echo "$R/case/other" > "$ST/hub-path"; runner_exit "another hub has the name"; assert_eq "$(said "moved or")" 2 "it says why"
}

sched_run_again() {   # uninstall, then install while the runner still ends its children: it carries on
  computer; install; start_runner; : > "$F/hold.sync"; : > "$F/deaf.sync"; at "2026-12-14 07:30:00"; want "sync --auto" 1 "a job that ignores TERM"; p="$RP"
  s="$(runs_of "$F/slept")"; bin/schedule uninstall >/dev/null; /bin/sleep 2; assert_eq "$(runs_of "$F/slept")" "$(sleep 1; runs_of "$F/slept")" "the runner is ending its children"
  install; rm -f "$F/deaf.sync"; n=0; while ! past "$((s + 6))" && kill -0 "$p" 2>/dev/null && [ "$n" -lt 200 ]; do /bin/sleep 0.1; n=$((n + 1)); done
  live && kill -0 "$p" 2>/dev/null || fail "the runner left though the record is back"; rm -f "$F/hold.sync"; turns 2
  at "2026-12-14 08:00:00"; want "sync --auto" 2 "the next time"; want monitor 2 "the next time"; turns 2
  # TERM in that wait still ends it, with the job that ignores TERM
  : > "$F/hold.sync"; : > "$F/deaf.sync"; at "2026-12-14 08:30:00"; want "sync --auto" 3 "a job that ignores TERM"
  bin/schedule uninstall >/dev/null; /bin/sleep 2; kill "$RP"; install; runner_exit "TERM while uninstalled" 20; assert_eq "$(left)" "" "no job is left"
}
[ "$(id -u)" = 0 ] && { echo "skipped: the schedule runner's checks need a user other than root" >&2; echo ok; exit 0; }
if [ -n "${ONLY:-}" ]; then $ONLY; echo "ok $ONLY"; exit; fi
sched_computer_install; sched_computer_clash; sched_run_jobs; sched_run_chat; sched_run_left; sched_run_deaf_chat; sched_run_wait; sched_run_one; sched_run_agent; sched_run_stop
sched_run_image_env; sched_run_pipe; sched_run_unwritable; sched_computer_time; sched_run_unknown; sched_run_moved; sched_run_again
# nothing a check started outlives it (bin/chat's own watchers end within 10 s of their session)
n=0; while [ -n "$(left)" ] && [ "$n" -lt 150 ]; do /bin/sleep 0.1; n=$((n + 1)); done; assert_eq "$(left)" "" "a process is left"
echo ok
