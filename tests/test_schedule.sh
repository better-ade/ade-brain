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
echo ok
