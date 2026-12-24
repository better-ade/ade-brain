#!/bin/bash
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
for s in "## Shared rules" "## Coordination" "Approvals come through the main session" "Check what {{OWNER}} already sent" "A task card gets a picture" "Client contact data stays out of the hub repo" "Decide routine choices yourself" "## The main agent" "## Git boundaries" "## Token budget" "@memory/MEMORY.md" "{{PERSONA}}" "{{OWNER}}"; do assert_contains templates/hub/CLAUDE.md "$s" "hub CLAUDE.md template"; done
python3 -c "import json; d=json.load(open('.claude/settings.json')); assert 'bin/context' in d['hooks']['SessionStart'][0]['hooks'][0]['command']" || fail "root SessionStart hook"
grep -rqiE "(api[_-]?key|token|password)\s*[:=]\s*[A-Za-z0-9_-]{16,}" templates personas CLAUDE.md README.md && fail "something secret-looking in the template"
grep -rqi "orillia\|arjuns57\|jared" bin templates personas docs README.md CLAUDE.md && fail "a client-specific name is left in the template"
# bin/init copies the whole template into each hub: hub agents are rendered by bin/init, never shipped pre-made
# (an initialized hub, one with hub.conf, has its own: bin/update runs this test in a hub, story U1)
[ -f "$REPO/hub.conf" ] || [ -z "$(ls -A .claude/agents 2>/dev/null)" ] || fail "the template ships agents in .claude/agents (bin/init renders a hub's agents)"
# every relative link in an llms.txt index points at a file the hub actually has
[ ! -f llms.txt ] || for l in $(grep -oE '\]\([^)]+\)' llms.txt | sed -E 's/^\]\(//; s/\)$//' | grep -v '://'); do [ -e "$l" ] || fail "llms.txt links to missing $l"; done
# .ade/rules.md "Commit as the user": every hub turns Claude Code's AI attribution off, in commits and in PRs
python3 -c "import json; d=json.load(open('.claude/settings.json')); assert d.get('attribution')=={'commit':'','pr':''} and 'includeCoAuthoredBy' not in d" || fail "the template leaves AI attribution on for every hub"
grep -rni "alvin" templates && fail "a person's name is hard-coded in templates/ (use {{OWNER}})"
grep -rniI --exclude-dir=__pycache__ "alvin" bin tests | grep -v "^tests/test_root.sh:" && fail "a person's name in bin/ or tests/ (test fixtures say Owner)"
grep -rnE "[A-Z]{4,}_STATE=" tests | grep -vqE "(AGENT|HUB)_STATE=" && fail "a test sets another hub's state variable (only AGENT_STATE)"
grep -rni "alvin" _bmad/custom && fail "a person's name in _bmad/custom/ (every hub copies it; say 'owner')"
# every user-facing bin/work flag and the session list are documented
for d in README.md docs/index.html templates/hub/README.md; do
  grep -q "bin/sessions" "$d" || fail "$d does not mention bin/sessions"; grep -q -- "--force" "$d" || fail "$d does not mention bin/work --force"; done
n=$(ls personas/*.md | wc -l | tr -d ' '); [ "$n" -ge 10 ] || fail "persona library has $n personas"
for p in personas/*.md; do for k in title folders briefing_focus; do grep -q "^$k: ." "$p" || fail "$p has no $k"; done
  grep -q "{{CLIENT}}" "$p" && grep -q "{{OWNER}}" "$p" || fail "$p does not name the client and owner"; done
# Docker is documented as recommended, with the macOS install line (story V4)
# (in an initialized hub README.md is the hub's own, rendered from templates/hub/README.md: story U1)
R=README.md; [ ! -f "$REPO/hub.conf" ] || R=""
for d in $R docs/index.html .ade/context/server.md; do
  grep -qi "docker.*recommended\|recommended.*docker" "$d" && grep -q "colima docker docker-compose" "$d" || fail "$d does not name Docker as recommended"; done
# the ADE rules are ade-method's own (story C1): test_method.sh keeps .ade/rules.md equal to the pinned ref
# story BX10 AC4 (contract_states_policy): the contract says the guard is policy, not a boundary, and where ask-first holds
contract_states_policy() {
  local c; c="$(tr '\n' ' ' < .ade/context/browser-extension.md | tr -s ' ')"
  for s in "this is policy, not a Unix boundary" "the agent runs as the person" "Ask-first holds only on the MCP path" \
    "a Bash call to the socket is caught by the ask rule" "showing a code (BX3)" "and by Stop"; do
    printf '%s' "$c" | grep -qiF -- "$s" || fail "contract_states_policy: .ade/context/browser-extension.md does not say [$s]"; done
}
NAMES=(orillia arjuns57 jared alvin)   # no client, person or host in a shipped file
# story BX10 AC5 (client_neutral): BX10's rules, contract, note and tests name no client, person or host; its rules name
# no one's home or machine, only paths any hub has
client_neutral() {
  local f r n; r="$(grep -hoE '"(Edit|Write|Bash)\([^"]*(browser-extension-ids|browser-host|browser_host|browser_mcp|NativeMessagingHosts|Local Extension Settings|browser extension|browser\.sock|\.ade-run|/tmp/ade-)[^"]*\)"' .claude/settings.json templates/folder-settings.json)"
  [ "$(printf '%s\n' "$r" | grep -c .)" -ge 38 ] || fail "client_neutral: BX10's rules are not in both settings files: [$r]"
  printf '%s\n' "$r" | grep -E '/Users/|/home/|~[A-Za-z]|Library/Application Support|\.config/' && fail "client_neutral: a rule names someone's home"
  # this machine's user and host: in the rules only (a short or common one, such as root, can be a word in the prose)
  for n in "$(id -un)" "$(hostname -s 2>/dev/null)"; do [ "${#n}" -ge 4 ] || continue
    printf '%s\n' "$r" | grep -qiF -- "$n" && fail "client_neutral: a rule names this machine's [$n]"; done
  for n in "${NAMES[@]}"; do printf '%s\n' "$r" | grep -qiF -- "$n" && fail "client_neutral: a rule names [$n]"
    for f in .ade/context/browser-extension.md docs/notes/BX10.md tests/test_new.sh tests/test_doctor.sh; do
      [ -f "$f" ] || fail "client_neutral: no $f"; grep -qiF -- "$n" "$f" && fail "client_neutral: $f names [$n]"; done; done; return 0
}
contract_states_policy; client_neutral
# story BX7 AC8: the rules and the contract say when; AC10: they name no client, person or host
rules_and_contract_say_when() {
  local f c s
  for f in templates/hub/CLAUDE.md .ade/context/browser.md; do c="$(tr '\n' ' ' < "$f" | tr -s ' ')"
    for s in "on their screen\|on their own screen" "5 minutes" "lock" "page change" "data" "can't share"; do
      printf '%s' "$c" | grep -qi -- "$s" || fail "$f does not say [$s]"; done
    printf '%s' "$c" | grep -qi "never from Telegram alone" && fail "$f claims what nothing enforces"
    for s in "${NAMES[@]}"; do grep -qi -- "$s" "$f" && fail "$f names [$s]"; done; done; return 0
}
rules_and_contract_say_when

echo ok
