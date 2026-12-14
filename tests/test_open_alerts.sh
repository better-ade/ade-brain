#!/bin/bash
# An ALERT stays open until a later CLEARED line for the same text; bin/context lists only the open ones.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"; export MONITOR_QUIET=1 AGENT_STATE="$(mktemp -d)"
STUB="$(mktemp -d)"; export PATH="$STUB:$PATH"; printf '#!/bin/bash\nexit 0\n' > "$STUB/osascript"; chmod +x "$STUB/osascript"
mkdir -p ops/demo/monitors.d; M=ops/demo/monitors.d/a.sh; J="journal/$(date -u +%Y-%m-%d).md"
mon() { printf '#!/bin/bash\necho "Sat 23:59 UTC | ci"\n'"$1" > $M; chmod +x $M; bin/monitor; }
# still alerting: journaled once, listed once
mon 'echo "ALERT build failing: app main (nightly)"\n'; mon 'echo "ALERT build failing: app main (nightly)"\n'
assert_eq "$(grep -c '^ALERT build failing: app main (nightly)' "$J")" "1" "a standing ALERT is journaled once"
assert_eq "$(bin/open-alerts | grep -c nightly)" "1" "listed once"
bin/context | sed -n '/^## Open alerts/,/^## Recent/p' | grep -q nightly || fail "context lists the open alert"
# a second ALERT line while the first stands is journaled too
mon 'echo "ALERT build failing: app main (nightly)"\necho "ALERT build failing: app main (docs)"\n'
assert_eq "$(grep -c '^ALERT build failing: app main (docs)' "$J")" "1" "a new ALERT line beside a standing one is journaled"
# the monitor reports the first one green: CLEARED once, and it drops out; the other one is not closed
mon 'echo "CLEARED build failing: app main (nightly)"\necho "ALERT build failing: app main (docs)"\n'
assert_eq "$(grep -c '^CLEARED build failing: app main (nightly)' "$J")" "1" "CLEARED is journaled"
assert_eq "$(bin/open-alerts | grep -c nightly)" "0" "cleared alert is not listed"
assert_eq "$(bin/open-alerts | grep -c docs)" "1" "a different alert is not cleared by mistake"
bin/context | sed -n '/^## Open alerts/,/^## Recent/p' | grep -q nightly && fail "context lists a cleared alert"
# cleared, then it returns: alerts and lists again
n=$(grep -c '^ALERT build failing: app main (nightly)' "$J")
mon 'echo "ALERT build failing: app main (nightly)"\n'
assert_eq "$(grep -c '^ALERT build failing: app main (nightly)' "$J")" "$((n+1))" "alert again after CLEARED"
assert_eq "$(bin/open-alerts | grep -c nightly)" "1" "listed again"
assert_eq "$(bin/open-alerts ops/demo | grep -c nightly)" "1" "folder filter"
assert_eq "$(bin/open-alerts ops/other | wc -l | tr -d ' ')" "0" "folder filter excludes other folders"
# old journals (ALERT lines only) still list; the briefing prompt points at the Open alerts section
rm -f journal/*.md; printf '# Journal\n\n## 2026-01-02 10:00 UTC · ops/demo\nALERT disk 96%%\n' > journal/2026-01-02.md
bin/open-alerts | grep -q "^ALERT disk 96% (since 2026-01-02)$" || fail "old journal ALERT not listed"
grep -q "Open alerts" bin/briefing || fail "briefing reads the Open alerts section"
echo ok
