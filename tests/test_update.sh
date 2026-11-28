#!/bin/bash
# Story U1 (ADR 0008, .ade/context/template-updates.md): a hub takes ade-brain's releases with bin/update. Every
# release comes from a local fake template repo with v-tags (never the network); HOME, the state dir and the ade-cli
# cache are this test's own. The fake template's tests and bin/doctor are stubs that log each run to $UPD_LOG.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
SESSION_VARS="$(bash -c ". bin/lib.sh; agent_session_vars")"; [ -n "$SESSION_VARS" ] || fail "agent_session_vars is empty"
for v in $SESSION_VARS; do unset "$v"; done   # this test may itself run in an agent session
unset HUB HUB_UPDATE
TT="$(mktemp -d)"; trap 'rm -rf "$TT"' EXIT
export HOME="$TT/home" AGENT_STATE="$TT/state" AGENT_ADE_LATEST="$TT/no-ade-cache" UPD_LOG="$TT/calls"; mkdir -p "$HOME"
unset AGENT_TEMPLATE_REPO
ID=(-c user.name=Owner -c user.email=owner@example.test)

# --- the settings merge (bin/update.py merge_settings): the riskiest code, tested on its own first
python3 - "$REPO/bin/update.py" <<'PY' || fail "settings merge"
import copy, importlib.util, sys
spec = importlib.util.spec_from_file_location("upd", sys.argv[1]); u = importlib.util.module_from_spec(spec); spec.loader.exec_module(u)
def cmd(c, **k): return dict({"type": "command", "command": c}, **k)
def grp(*h, matcher=None):
    g = {"hooks": list(h)}
    if matcher: g["matcher"] = matcher
    return g
P = '"$CLAUDE_PROJECT_DIR"/bin/'
B = {"attribution": {"commit": "", "pr": ""}, "keep": 1, "changes": 1,
     "permissions": {"ask": ["Bash(a)", "Bash(b)"], "deny": ["Read(x)"]},
     "hooks": {"Stop": [grp(cmd(P + "stop-check"))], "PreCompact": [grp(cmd(P + "journal hub x"))],
               "PreToolUse": [grp(cmd(P + "ssh-guard"), matcher="Bash")]}}
N = {"attribution": {"commit": "", "pr": ""}, "keep": 1, "changes": 2, "added": True,
     "permissions": {"ask": ["Bash(a)", "Bash(c)"], "deny": ["Read(x)"]},
     "hooks": {"Stop": [grp(cmd(P + "stop-check --v2"))],
               "PreToolUse": [grp(cmd(P + "ssh-guard"), matcher="Bash")], "SessionStart": [grp(cmd(P + "context"))]}}
O = copy.deepcopy(B)
O["model"] = "opus"; O["keep"] = 5                       # the owner's own key, and a key the owner changed
O["permissions"]["ask"].append("Bash(mine)"); O["permissions"]["allow"] = ["Bash(ls)"]
O["hooks"]["Stop"][0]["hooks"].append(cmd("say done"))   # an owner hook inside a template group
O["hooks"]["PreToolUse"].append(grp(cmd("my-lint"), matcher="Edit"))
O["hooks"]["Notification"] = [grp(cmd("my-notify"))]     # an owner-only event
M = u.merge_settings(B, O, N)
assert M["permissions"]["ask"] == ["Bash(a)", "Bash(c)", "Bash(mine)"], M["permissions"]   # template's replaced, owner's kept
assert M["permissions"]["deny"] == ["Read(x)"] and M["permissions"]["allow"] == ["Bash(ls)"], M["permissions"]
stop = [h["command"] for g in M["hooks"]["Stop"] for h in g["hooks"]]
assert stop == [P + "stop-check --v2", "say done"], stop                                     # template hook replaced
assert "PreCompact" not in M["hooks"], M["hooks"]                                           # template removed it
assert M["hooks"]["SessionStart"] == N["hooks"]["SessionStart"]                             # template added it
pre = [(g.get("matcher"), [h["command"] for h in g["hooks"]]) for g in M["hooks"]["PreToolUse"]]
assert pre == [("Bash", [P + "ssh-guard"]), ("Edit", ["my-lint"])], pre
assert M["hooks"]["Notification"] == O["hooks"]["Notification"]
assert M["model"] == "opus" and M["keep"] == 5 and M["changes"] == 2 and M["added"] is True, M
assert u.merge_settings(B, B, N) == N                      # an unchanged hub gets the release's file exactly
assert u.merge_settings(N, M, N) == M                      # merging again changes nothing
assert u.merge_settings(B, O, B) == O                      # a release that changes nothing keeps the hub's file
# a hub from before story I1: absolute hook paths are the same template hooks, never duplicated
A = copy.deepcopy(B); A["hooks"]["Stop"] = [grp(cmd("/Users/x/hub/bin/stop-check"))]
M2 = u.merge_settings(B, A, N)
assert [h["command"] for g in M2["hooks"]["Stop"] for h in g["hooks"]] == [P + "stop-check --v2"], M2["hooks"]["Stop"]
# no base (a folder file the old release never wrote): entries equal to the release's are not doubled
M3 = u.merge_settings({}, N, N); assert M3 == N, M3
# a folder's settings: the release's folder template, the folder name filled in the same way bin/new does
F = '"$CLAUDE_PROJECT_DIR"/../../bin/'
FB = {"hooks": {"SessionStart": [grp(cmd(F + "context projects/a --rules"))]}}
FN = {"hooks": {"SessionStart": [grp(cmd(F + "context projects/a --rules --v2"))]}}
FO = copy.deepcopy(FB); FO["hooks"]["SessionStart"][0]["hooks"].append(cmd(F + "my-folder-hook"))
FM = u.merge_settings(FB, FO, FN)
assert [h["command"] for h in FM["hooks"]["SessionStart"][0]["hooks"]] == [F + "context projects/a --rules --v2", F + "my-folder-hook"], FM
PY

# --- every tracked template file is listed in templates/owned-paths or explicitly excluded (ADR 0008 consequence)
[ -f "$REPO/templates/owned-paths" ] || fail "no templates/owned-paths"
# (in an initialized hub, bin/update's gate, the tracked files are the hub's: only the template is checked)
[ -f "$REPO/hub.conf" ] || miss="$(cd "$REPO" && git ls-files -co --exclude-standard | python3 bin/update.py uncovered templates/owned-paths)" || fail "uncovered failed"
[ -z "${miss:-}" ] || fail "tracked template files neither listed nor excluded in templates/owned-paths: $(echo "$miss" | head -5)"
# the owner's files are never the template's, whatever the list says
deny="$(printf '%s\n' hub.conf .local/hub.conf journal/2026-01-01.md memory/MEMORY.md projects/a/STATE.md projects/a/memory/x.md |
  (cd "$REPO" && python3 bin/update.py owned templates/owned-paths))"
[ -z "$deny" ] || fail "owner files counted as the template's: $deny"

# --- a fake ade-brain: this template's files (its tests replaced by logging stubs), tagged v1.0.0
F0="$TT/brain"; mkdir -p "$F0"
# (the files git sees here; in an initialized hub, bin/update's gate, the owner's own are left out too)
(cd "$REPO" && git ls-files -co --exclude-standard | grep -vE '^(tests|journal|projects|ops|memory|repos|\.local|\.claude/skills|_bmad-output)/|^hub\.conf$|^\.ade/template\.json$|__pycache__' |
  while IFS= read -r f; do [ -f "$f" ] && echo "$f"; done | tar cf - -T -) | (cd "$F0" && tar xf -) || fail "fake brain copy"
mkdir -p "$F0/tests" "$F0/journal"; cp "$REPO/tests/helpers.sh" "$REPO/tests/run.sh" "$F0/tests/"; echo "# Journal" > "$F0/journal/README.md"
stub() { printf '#!/bin/bash\necho %s >> "${UPD_LOG:-/dev/null}"\n%s\n' "$2" "${3:-echo ok}" > "$1"; chmod +x "$1"; }
stub "$F0/tests/test_root.sh" test_root; stub "$F0/tests/test_update.sh" test_update; stub "$F0/bin/doctor" doctor "exit 0"
echo 1.0.0 > "$F0/VERSION"
git -C "$F0" init -q && git -C "$F0" add -A && git "${ID[@]}" -C "$F0" commit -qm "release 1.0.0" && git -C "$F0" tag v1.0.0 || fail "fake brain"
# release <brain> <version> [highlights]: the release notes in CHANGELOG, VERSION, a commit and the tag
release() {
  echo "$2" > "$1/VERSION"
  python3 - "$1/CHANGELOG.md" "$2" "${3:-a release}" <<'PY'
import re, sys
p, v, h = sys.argv[1:]; s = open(p).read(); m = re.search(r"(?m)^## \d", s)
s = s[:m.start()] + "## %s\n- %s\n\n" % (v, h) + s[m.start():]; open(p, "w").write(s)
PY
  git -C "$1" add -A && git "${ID[@]}" -C "$1" commit -qm "release $2" || fail "release $2"
  if [ -n "${3:-}" ]; then git "${ID[@]}" -C "$1" tag -a "v$2" -m "$3"; else git -C "$1" tag "v$2"; fi
}
brain() { git clone -q "$F0" "$TT/$1" && echo "$TT/$1"; }
hello() {   # hello <brain> [test body]: a new bin/hello script and its test
  printf '#!/bin/bash\necho hello\n' > "$1/bin/hello"; chmod +x "$1/bin/hello"; stub "$1/tests/test_hello.sh" test_hello "${2:-echo ok}"; }

# --- upd_records_release: bin/init writes .ade/template.json with the release and commit
G="$TT/golden"
(cd "$F0" && AGENT_TEMPLATE_REPO="$F0" bin/init --persona staff-software-engineer --client "Acme" --owner "Owner" \
  --dest "$G" --folders "projects/a" >/dev/null 2>"$TT/init.err") || fail "init: $(cat "$TT/init.err")"
python3 - "$G/.ade/template.json" "$F0" "$(git -C "$F0" rev-parse 'v1.0.0^{commit}')" <<'PY' || fail "upd_records_release: $(cat "$G/.ade/template.json")"
import json, sys
d = json.load(open(sys.argv[1])); assert d == {"repo": sys.argv[2], "release": "1.0.0", "commit": sys.argv[3]}, d
PY
grep -q '^HUB_UPDATE=auto$' "$G/hub.conf" || fail "upd_records_release: hub.conf has no HUB_UPDATE=auto"
git -C "$G" add -A && git "${ID[@]}" -C "$G" commit -qm "hub" --no-verify || fail "golden hub commit"
git -C "$G" config user.name Owner; git -C "$G" config user.email owner@example.test
hub() { cp -R "$G" "$TT/$1" && echo "$TT/$1"; }
owner_commit() { git -C "$1" add -A && git -C "$1" commit -qm "${2:-owner}" --no-verify; }
# at <hub> <answer> <args...>: bin/update at a terminal (a pty) with that answer typed; prints its output and rc=<exit>
at() { local h="$1" a="$2" d="$TT/done.$RANDOM"; shift 2
  printf '#!/bin/bash\n"%s/bin/update" "$@"; echo "rc=$?"; touch "%s"\n' "$h" "$d" > "$TT/run.sh"
  { sleep 1; printf '%s\n' "$a"; n=0; while [ ! -e "$d" ] && [ "$n" -lt 600 ]; do sleep 0.2; n=$((n + 1)); done; } |
    in_pty bash "$TT/run.sh" "$@" 2>&1 | tr -d '\r'; }
clean_after() {   # clean_after <hub> <old HEAD> <what>: the hub exactly as it was
  assert_eq "$(git -C "$1" rev-parse HEAD)" "$2" "$3: HEAD moved"
  # (the journal is where a nightly run tells the owner; every other file stays as it was)
  [ -z "$(git -C "$1" status --porcelain -- . ':!journal')" ] || fail "$3: files changed: $(git -C "$1" status --porcelain | head -3)"
  git -C "$1" show-ref | grep -q 'refs/heads/ade-update/' && fail "$3: the ade-update branch was left"
  assert_eq "$(git -C "$1" worktree list | wc -l | tr -d ' ')" 1 "$3: a worktree was left"; }

# a green release with a new script, a template change at the end of CLAUDE.md, a removed file, a new hub.conf key
FA="$(brain a)"; hello "$FA"
printf '\n- **Release 1.1.0 rule.** Keep replies short.\n' >> "$FA/templates/hub/CLAUDE.md"
git -C "$FA" rm -q templates/proposal.md
printf '# a key the release added (test)\nHUB_NEWKEY=on\n' >> "$FA/templates/hub.conf.defaults"
release "$FA" 1.1.0 "Telegram chat, scheduled tasks"

# --- upd_notices: the hook and the briefing say it once a day; nothing when up to date, offline or off
N1="$(hub n1)"; export AGENT_STATE="$TT/st-n1"
head_of() { echo "$1" | sed '/: every folder (/q'; }   # the hook's lines before the summary (the journal below may quote one)
out="$(AGENT_TEMPLATE_REPO="$FA" "$N1/bin/context" 2>&1)"
echo "$out" | grep -qF 'This hub is on 1.0.0; 1.1.0 is out (Telegram chat, scheduled tasks). Run `bin/update` (or `ade hub update`).' ||
  echo "$out" | grep -qF 'This hub is on 1.0.0; 1.1.0 is out' || fail "upd_notices: the hook says nothing: $(echo "$out" | head -5)"
out="$(AGENT_TEMPLATE_REPO="$FA" "$N1/bin/context" 2>&1)"; head_of "$out" | grep -q "This hub is on" && fail "upd_notices: twice a day"
S="$TT/stubs"; mkdir -p "$S"; printf '#!/bin/bash\necho "- all quiet"\n' > "$S/claude"; chmod +x "$S/claude"
AGENT_TEMPLATE_REPO="$FA" AGENT_CLAUDE="$S/claude" MONITOR_QUIET=1 "$N1/bin/briefing" || fail "upd_notices: briefing failed"
grep -q "This hub is on 1.0.0; 1.1.0 is out" "$N1"/journal/*.md || fail "upd_notices: not in the briefing"
AGENT_TEMPLATE_REPO="$FA" AGENT_CLAUDE="$S/claude" MONITOR_QUIET=1 "$N1/bin/briefing" >/dev/null
assert_eq "$(cat "$N1"/journal/*.md | grep -c '1.1.0 is out')" 1 "upd_notices: the briefing says it once a day"
export AGENT_STATE="$TT/st-n2"   # up to date: the newest release is the hub's own
out="$(AGENT_TEMPLATE_REPO="$F0" "$N1/bin/context" 2>&1)"; head_of "$out" | grep -q "This hub is on" && fail "upd_notices: up to date but told"
export AGENT_STATE="$TT/st-n3"   # offline: no line, no error, no wait
out="$(AGENT_TEMPLATE_REPO="$TT/nowhere" "$N1/bin/update" --notice hook 2>&1)"; rc=$?
assert_eq "$rc:$out" "0:" "upd_notices: offline"
export AGENT_STATE="$TT/st-n4"   # ade-cli's fresh daily cache is read instead of the network
echo v1.2.0 > "$TT/ade-latest"; out="$(AGENT_ADE_LATEST="$TT/ade-latest" AGENT_TEMPLATE_REPO="$TT/nowhere" "$N1/bin/update" --notice hook)"
echo "$out" | grep -q "This hub is on 1.0.0; 1.2.0 is out" || fail "upd_notices: ade-cli cache not read: $out"
export AGENT_STATE="$TT/st-n5"; echo "HUB_UPDATE=off" >> "$N1/hub.conf"
out="$(AGENT_TEMPLATE_REPO="$FA" "$N1/bin/update" --notice hook; AGENT_TEMPLATE_REPO="$FA" "$N1/bin/update" --notice briefing)"
assert_eq "$out" "" "upd_notices: HUB_UPDATE=off"

# --- upd_not_agent: refused in an agent session and in a scheduled job (no terminal); --nightly only unattended
NA="$(hub na)"; h0="$(git -C "$NA" rev-parse HEAD)"; export AGENT_STATE="$TT/st-na"
for v in CLAUDECODE CLAUDE_CODE_ENTRYPOINT; do for m in "" --full --nightly; do
  out="$(env "$v=1" AGENT_TEMPLATE_REPO="$FA" "$NA/bin/update" $m 2>&1 </dev/null)"; rc=$?
  assert_eq "$rc" 2 "upd_not_agent: $v $m"; echo "$out" | grep -q "agent session" || fail "upd_not_agent: $v $m says: $out"; done; done
out="$(AGENT_TEMPLATE_REPO="$FA" "$NA/bin/update" 2>&1 </dev/null)"; rc=$?
assert_eq "$rc" 2 "upd_not_agent: a scheduled job"; echo "$out" | grep -q "only bin/update --nightly" || fail "upd_not_agent: $out"
clean_after "$NA" "$h0" "upd_not_agent"

# --- upd_applies + upd_keeps_owner + upd_merges_edits (no clash): one yes brings the release, owner's lines kept
H1="$(hub h1)"; export AGENT_STATE="$TT/st-h1"
python3 - "$H1/CLAUDE.md" <<'PY'
import sys; p = sys.argv[1]; l = open(p).read().split("\n"); l.insert(1, "\nOwner rule: answer in haiku."); open(p, "w").write("\n".join(l))
PY
echo "owner state" >> "$H1/projects/a/STATE.md"; echo "- owner fact" >> "$H1/memory/MEMORY.md"
mkdir -p "$H1/journal"; echo "owner day" > "$H1/journal/2026-01-01.md"; echo "HUB_OWNER_EXTRA=1" >> "$H1/.local/hub.conf"
owner_commit "$H1"
sums() { (cd "$1" && find projects ops journal memory .local -type f | LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done); }
cp "$H1/hub.conf" "$TT/hub.conf.before"; before="$(sums "$H1")"; h0="$(git -C "$H1" rev-parse HEAD)"; : > "$UPD_LOG"
out="$(AGENT_TEMPLATE_REPO="$FA" at "$H1" y)"
echo "$out" | grep -q "rc=0" || fail "upd_applies: $(echo "$out" | tail -15)"
for s in "1.0.0 -> 1.1.0" "Telegram chat, scheduled tasks" "bin/hello" "templates/proposal.md" "Apply"; do
  echo "$out" | grep -qF -- "$s" || fail "upd_applies: the summary lacks [$s]: $(echo "$out" | head -20)"; done
[ -x "$H1/bin/hello" ] || fail "upd_applies: bin/hello not added (or not executable)"
[ -e "$H1/templates/proposal.md" ] && fail "upd_applies: a file the release removed is still there"
assert_eq "$(git -C "$H1" rev-list --count "$h0..HEAD")" 1 "upd_applies: one commit"
msg="$(git -C "$H1" log -1 --pretty=%B)"
for s in "Overview:" "Implementation:" "Verification:" "Done:" "- [x]" "Related:" "ADR 0008" "1.1.0"; do
  echo "$msg" | grep -qF -- "$s" || fail "upd_applies: commit message lacks [$s]: $msg"; done
echo "$msg" | grep -qiE "co-authored-by|claude\.ai|generated with|noreply@anthropic" && fail "upd_applies: AI attribution in the commit"
assert_eq "$(git -C "$H1" log -1 --pretty='%an <%ae>')" "Owner <owner@example.test>" "upd_applies: committed as the owner"
for c in doctor test_hello test_root; do grep -qx "$c" "$UPD_LOG" || fail "upd_applies: the gate did not run $c"; done
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["release"]=="1.1.0" and d["commit"]==sys.argv[2], d' \
  "$H1/.ade/template.json" "$(git -C "$FA" rev-parse 'v1.1.0^{commit}')" || fail "upd_applies: .ade/template.json not moved on"
clean_after "$H1" "$(git -C "$H1" rev-parse HEAD)" "upd_applies"
grep -q "Release 1.1.0 rule" "$H1/CLAUDE.md" && grep -q "Owner rule: answer in haiku." "$H1/CLAUDE.md" ||
  fail "upd_merges_edits: the owner's line and the release's change are not both in CLAUDE.md"
# upd_keeps_owner: the owner's files byte for byte; hub.conf keeps every line and gains the new key with its default
after="$(sums "$H1")"; assert_eq "$after" "$before" "upd_keeps_owner: owner files changed"
python3 - "$TT/hub.conf.before" "$H1/hub.conf" <<'PY' || fail "upd_keeps_owner: hub.conf: $(diff "$TT/hub.conf.before" "$H1/hub.conf")"
import sys; a = open(sys.argv[1]).read(); b = open(sys.argv[2]).read()
assert b.startswith(a) and b[len(a):] == "# a key the release added (test)\nHUB_NEWKEY=on\n", b[len(a):]
PY
out="$(AGENT_TEMPLATE_REPO="$FA" at "$H1" y)"; echo "$out" | grep -q "up to date" || fail "upd_applies: second run: $out"

# --- upd_merges_edits (clash): the owner and the release change the same line: stop, both sides shown, nothing changed
FC="$(brain c)"; sed 's/^# {{NAME}}: the {{TITLE}}$/# {{NAME}}: the {{TITLE}} (release 1.1.0)/' "$FC/templates/hub/CLAUDE.md" > "$TT/c.tmp" &&
  mv "$TT/c.tmp" "$FC/templates/hub/CLAUDE.md"; release "$FC" 1.1.0
H2="$(hub h2)"; export AGENT_STATE="$TT/st-h2"
sed '1s/$/ (owner title)/' "$H2/CLAUDE.md" > "$TT/c.tmp" && mv "$TT/c.tmp" "$H2/CLAUDE.md"; owner_commit "$H2"; h0="$(git -C "$H2" rev-parse HEAD)"
out="$(AGENT_TEMPLATE_REPO="$FC" at "$H2" y)"
echo "$out" | grep -q "rc=1" || fail "upd_merges_edits: a clash did not stop: $(echo "$out" | tail -10)"
echo "$out" | grep -q "(owner title)" && echo "$out" | grep -q "(release 1.1.0)" || fail "upd_merges_edits: both sides not shown: $out"
clean_after "$H2" "$h0" "upd_merges_edits"

# --- upd_red_rolls_back: a release whose tests fail leaves the hub exactly as it was and prints the failing lines
FR="$(brain r)"; hello "$FR" 'echo "hello is broken: expected 2, got 3"; exit 1'; release "$FR" 1.1.0
H3="$(hub h3)"; export AGENT_STATE="$TT/st-h3"; h0="$(git -C "$H3" rev-parse HEAD)"
out="$(AGENT_TEMPLATE_REPO="$FR" at "$H3" y)"
echo "$out" | grep -q "rc=1" || fail "upd_red_rolls_back: exit: $(echo "$out" | tail -10)"
echo "$out" | grep -q "hello is broken: expected 2, got 3" || fail "upd_red_rolls_back: the failing lines not shown: $out"
clean_after "$H3" "$h0" "upd_red_rolls_back"; [ -e "$H3/bin/hello" ] && fail "upd_red_rolls_back: bin/hello kept"

# --- upd_old_hub: a hub from before U1 (no .ade/template.json) is matched to its release and updates
H4="$(hub h4)"; export AGENT_STATE="$TT/st-h4"; git -C "$H4" rm -q .ade/template.json; owner_commit "$H4"
out="$(AGENT_TEMPLATE_REPO="$FA" at "$H4" y)"
echo "$out" | grep -q "rc=0" || fail "upd_old_hub: $(echo "$out" | tail -15)"
echo "$out" | grep -q "match 1.0.0" || fail "upd_old_hub: not matched to 1.0.0: $(echo "$out" | head -5)"
[ -x "$H4/bin/hello" ] || fail "upd_old_hub: not updated"
grep -q '"release": "1.1.0"' "$H4/.ade/template.json" || fail "upd_old_hub: release not recorded"

# --- upd_auto: by default the nightly sync applies a clash-free green update, pushes it and tells the owner
GL="$TT/gl"; mkdir -p "$GL"; printf '#!/bin/bash\n[ "$1" = detect ] && exit 0\nexit 0\n' > "$GL/gitleaks"; chmod +x "$GL/gitleaks"
remote() { git init -q --bare "$TT/$2.git" && git -C "$1" remote add origin "$TT/$2.git" && git -C "$1" push -q -u origin main 2>/dev/null; }
H5="$(hub h5)"; remote "$H5" r5; export AGENT_STATE="$TT/st-h5"; : > "$UPD_LOG"
echo "- note" >> "$H5/memory/MEMORY.md"
PATH="$GL:$PATH" AGENT_TEMPLATE_REPO="$FA" AGENT_SYNC_LOG="$TT/sync5.log" "$H5/bin/sync" --auto </dev/null || fail "upd_auto: sync: $(tail -5 "$TT/sync5.log")"
[ -x "$H5/bin/hello" ] || fail "upd_auto: not applied: $(tail -15 "$TT/sync5.log")"
assert_eq "$(git -C "$H5" rev-parse HEAD)" "$(git --git-dir="$TT/r5.git" rev-parse main)" "upd_auto: not pushed"
grep -qx "test_hello" "$UPD_LOG" || fail "upd_auto: the full suite did not run"
grep -q "template update: ade-brain 1.0.0 -> 1.1.0 applied" "$H5"/journal/*.md || fail "upd_auto: owner not told in the journal"
grep -q "1.1.0 applied" "$AGENT_STATE/events.jsonl" || fail "upd_auto: no note to main (Telegram forward)"
grep -q "memory/MEMORY.md" <(git -C "$H5" log --name-only --pretty= ) || fail "upd_auto: the sync itself did not run"
s0="$(git -C "$H5" rev-parse HEAD)"; PATH="$GL:$PATH" AGENT_TEMPLATE_REPO="$FA" AGENT_SYNC_LOG="$TT/sync5.log" "$H5/bin/sync" --auto </dev/null
assert_eq "$(git -C "$H5" rev-parse HEAD)" "$s0" "upd_auto: a second sync the same day changed something"
# waits for a yes (exit 3, told once, nothing changed): a clash, a red check, a hook change, a major release
FS="$(brain s)"; python3 - "$FS/.claude/settings.json" <<'PY'
import json, sys; p = sys.argv[1]; d = json.load(open(p))
d["hooks"]["Stop"][0]["hooks"].append({"type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/bin/hello"}); open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
hello "$FS"; release "$FS" 1.1.0
FM="$(brain m)"; hello "$FM"; release "$FM" 2.0.0
for c in "$FC:clash" "$FR:red" "$FS:hooks or permission" "$FM:major"; do
  B="${c%%:*}"; why="${c#*:}"; Hx="$(hub "w$RANDOM")"; export AGENT_STATE="$TT/st-$RANDOM"
  [ "$why" = clash ] && { sed '1s/$/ (owner title)/' "$Hx/CLAUDE.md" > "$TT/c.tmp" && mv "$TT/c.tmp" "$Hx/CLAUDE.md"; owner_commit "$Hx"; }
  h0="$(git -C "$Hx" rev-parse HEAD)"
  out="$(AGENT_TEMPLATE_REPO="$B" "$Hx/bin/update" --nightly 2>&1 </dev/null)"; rc=$?
  assert_eq "$rc" 3 "upd_auto ($why): waits for a yes: $out"; clean_after "$Hx" "$h0" "upd_auto ($why)"
  grep -q "waits for your yes.*$why" "$Hx"/journal/*.md || fail "upd_auto ($why): owner not told: $(cat "$Hx"/journal/*.md | tail -3)"
  AGENT_TEMPLATE_REPO="$B" "$Hx/bin/update" --nightly >/dev/null 2>&1 </dev/null
  assert_eq "$(cat "$Hx"/journal/*.md | grep -c 'waits for your yes')" 1 "upd_auto ($why): told more than once"
done
# ask only tells; off does nothing
H6="$(hub h6)"; export AGENT_STATE="$TT/st-h6"; echo "HUB_UPDATE=ask" >> "$H6/hub.conf"; owner_commit "$H6"; h0="$(git -C "$H6" rev-parse HEAD)"
AGENT_TEMPLATE_REPO="$FA" "$H6/bin/update" --nightly >/dev/null 2>&1 </dev/null; assert_eq "$?" 0 "upd_auto (ask)"
clean_after "$H6" "$h0" "upd_auto (ask)"; grep -q "1.1.0 is out.*HUB_UPDATE=ask" "$H6"/journal/*.md || fail "upd_auto (ask): not told"
H7="$(hub h7)"; export AGENT_STATE="$TT/st-h7"; echo "HUB_UPDATE=off" >> "$H7/hub.conf"; owner_commit "$H7"; h0="$(git -C "$H7" rev-parse HEAD)"
out="$(AGENT_TEMPLATE_REPO="$FA" "$H7/bin/update" --nightly 2>&1 </dev/null)"; assert_eq "$?:$out" "0:" "upd_auto (off)"
clean_after "$H7" "$h0" "upd_auto (off)"
echo ok
