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
import copy, importlib.util, os, sys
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
assert M["permissions"]["ask"] == ["Bash(a)", "Bash(mine)", "Bash(c)"], M["permissions"]   # the release's change, owner's kept
assert M["permissions"]["deny"] == ["Read(x)"] and M["permissions"]["allow"] == ["Bash(ls)"], M["permissions"]
stop = [h["command"] for g in M["hooks"]["Stop"] for h in g["hooks"]]
assert stop == [P + "stop-check --v2", "say done"], stop                                     # template hook replaced in place
assert "PreCompact" not in M["hooks"], M["hooks"]                                           # template removed it
assert M["hooks"]["SessionStart"] == N["hooks"]["SessionStart"]                             # template added it
pre = [(g.get("matcher"), [h["command"] for h in g["hooks"]]) for g in M["hooks"]["PreToolUse"]]
assert pre == [("Bash", [P + "ssh-guard"]), ("Edit", ["my-lint"])], pre
assert M["hooks"]["Notification"] == O["hooks"]["Notification"]
assert M["model"] == "opus" and M["keep"] == 5 and M["changes"] == 2 and M["added"] is True, M
assert u.merge_settings(B, B, N) == N                      # an unchanged hub gets the release's file exactly
assert u.merge_settings(N, M, N) == M                      # merging again changes nothing
assert u.merge_settings(B, O, B) == O                      # a release that changes nothing keeps the hub's file
# a hub from before story I1: its absolute hook paths (this hub's root) are the template's hooks, never duplicated
os.environ["UPD_HUB_ROOT"] = "/Users/x/hub"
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
FM = u.merge_settings(FB, FO, FN, 2)
assert [h["command"] for h in FM["hooks"]["SessionStart"][0]["hooks"]] == [F + "context projects/a --rules --v2", F + "my-folder-hook"], FM

# upd_settings_owner_removals: only the release's own change comes in; what the owner removed stays removed
B = {"permissions": {"allow": ["Bash(git status)", "Bash(git push:*)"], "deny": ["Read(./.env)"]},
     "hooks": {"Stop": [grp(cmd(P + "stop-check"))]}}
N = copy.deepcopy(B); N["permissions"]["ask"] = ["Bash(x)"]          # the release changes something unrelated
O = copy.deepcopy(B); O["permissions"]["allow"].remove("Bash(git push:*)"); O["hooks"] = {}
M, ch = u.settings_delta(B, O, N)
assert M == {"permissions": {"allow": ["Bash(git status)"], "deny": ["Read(./.env)"], "ask": ["Bash(x)"]}, "hooks": {}}, M
assert ch == [("+", "permissions.ask", "Bash(x)")], ch                 # the diff shown before the yes
O = copy.deepcopy(B); O["permissions"]["allow"].remove("Bash(git push:*)")
assert u.merge_settings(B, O, B) == O                                  # a release that leaves the file alone
# the owner moved an entry from ask to allow; the release adds another: not put back in ask
M = u.merge_settings({"permissions": {"ask": ["Bash(s)"]}}, {"permissions": {"ask": [], "allow": ["Bash(s)"]}},
                     {"permissions": {"ask": ["Bash(s)", "Bash(y)"]}})
assert M == {"permissions": {"ask": ["Bash(y)"], "allow": ["Bash(s)"]}}, M
# upd_settings_owner_edits: the owner's flags, timeout and matcher stay while the release leaves that hook alone
for edit in ({"command": P + "stop-check --quiet"}, {"timeout": 5}):
    O = copy.deepcopy(B); O["hooks"]["Stop"][0]["hooks"][0].update(edit)
    assert u.merge_settings(B, O, N)["hooks"] == O["hooks"], edit
B5 = {"hooks": {"PreToolUse": [grp(cmd(P + "ssh-guard"), matcher="Bash")]}}
O5 = {"hooks": {"PreToolUse": [grp(cmd(P + "ssh-guard"), matcher="Bash|Monitor")]}}
assert u.merge_settings(B5, O5, dict(B5, x=1)) == dict(O5, x=1)
# ... and when the release changes that same hook too: a conflict, the release's hook (once), shown with !
N2 = copy.deepcopy(B); N2["hooks"]["Stop"][0]["hooks"] = [cmd(P + "stop-check --v2")]
O = copy.deepcopy(B); O["hooks"]["Stop"][0]["hooks"][0]["command"] = P + "stop-check --quiet"
M, ch = u.settings_delta(B, O, N2)
assert [h["command"] for g in M["hooks"]["Stop"] for h in g["hooks"]] == [P + "stop-check --v2"], M
assert any(c[0] == "!" for c in ch), ch
N2 = copy.deepcopy(B); N2["hooks"]["Stop"][0]["hooks"][0]["timeout"] = 10
O = copy.deepcopy(B); O["hooks"]["Stop"][0]["hooks"][0]["timeout"] = 5
M, ch = u.settings_delta(B, O, N2)
assert M["hooks"]["Stop"][0]["hooks"] == [cmd(P + "stop-check", timeout=10)] and any(c[0] == "!" for c in ch), (M, ch)
# the owner removed a hook the release replaces: it stays removed (= in the diff)
O = copy.deepcopy(B); O["hooks"] = {}
N2 = copy.deepcopy(B); N2["hooks"]["Stop"][0]["hooks"] = [cmd(P + "stop-check --v2")]
M, ch = u.settings_delta(B, O, N2)
assert M["hooks"] == {} and ch and ch[0][0] == "=", (M, ch)
# upd_settings_hook_identity: the owner's own tool under some other bin/ is never the template's hook
O = copy.deepcopy(B); O["hooks"]["Stop"].append(grp(cmd("/opt/mytools/bin/stop-check")))
M = u.merge_settings(B, O, N2)
assert [h["command"] for g in M["hooks"]["Stop"] for h in g["hooks"]] == [P + "stop-check --v2", "/opt/mytools/bin/stop-check"], M
# a permission mode: the owner's and the release's differ: a conflict (the release's, after a yes); a new one is shown
M, ch = u.settings_delta({"permissions": {}}, {"permissions": {"defaultMode": "default"}}, {"permissions": {"defaultMode": "acceptEdits"}})
assert M["permissions"]["defaultMode"] == "acceptEdits" and ch[0][:2] == ("!", "permissions.defaultMode"), ch
M, ch = u.settings_delta({"permissions": {}}, {"permissions": {}}, {"permissions": {"defaultMode": "bypassPermissions"}})
assert ch == [("~", "permissions.defaultMode", "bypassPermissions")], ch
# upd_unsafe_paths (the check): .., absolute, .git (however spelled) are refused; classify never owns them
for bad in ("bin/../hub.conf", "/etc/x", "bin/../../x", ".git/hooks/x", "bin/.GIT/x", "bin/.g‌it/x", "a//b", "./bin/x"):
    assert u.unsafe_path(bad), bad
    assert u.classify(u.rules_of("copied bin/**\ncopied **\n"), bad) is None, bad
assert u.unsafe_path("bin/x") is None and u.unsafe_path("projects/a/.claude/settings.json") is None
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
# (bin/hello2 defines and calls f: an owner's edit and a release's can merge cleanly into a script that breaks, story U3)
printf '#!/bin/bash\nf() { echo a; }\n#1\n#2\n#3\nf\n#4\n#5\n#6\n' > "$F0/bin/hello2"; chmod +x "$F0/bin/hello2"
printf '#!/bin/bash\nbash ../bin/hello2 >/dev/null 2>&1 || { echo "hello2 is broken"; exit 1; }\necho ok\n' > "$F0/tests/test_hello2.sh"
# (the template-only files story U3's gate test reads; a hub's copy of them may be old, never missing here)
for f in .ade/context/template-updates.md docs/architecture.md .github/pull_request_template.md; do
  [ -f "$F0/$f" ] || { mkdir -p "$F0/$(dirname "$f")"; echo "# $f" > "$F0/$f"; }; done
# (the template's root settings name no model; in a hub's gate this copy is the hub's own, where bin/init wrote one)
python3 - "$F0/.claude/settings.json" <<'PY' || fail "fake brain settings"
import json, sys; p = sys.argv[1]; d = json.load(open(p))
if d.pop("model", None) is not None: open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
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
# stop_message_says_why (story U7): the two ways through a clash, and why keeping the hub's side does not work
for s in "take the release's side" "move your edit out of the template-owned file" "the same clash comes back"; do
  echo "$out" | grep -qF -- "$s" || fail "stop_message_says_why: the stop message lacks [$s]: $(echo "$out" | tail -4)"; done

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

# --- story U7: a hub copied from a template commit before the first release finds that commit
# A template whose history starts before its first tag: Q0 (no tag), Q1 changes a line of bin/hello2, Q2 a line of
# bin/lib.sh, v1.0.0 changes Q1's line again; after it a docs-only commit and one that only adds bin/extra (both tie
# with v1.0.0 on a v1.0.0 hub's files); v1.1.0 changes that line once more
FQ="$(brain q)"; git -C "$FQ" tag -d v1.0.0 >/dev/null || fail "U7 fixture: untag"
qc() { git -C "$FQ" add -A && git "${ID[@]}" -C "$FQ" commit -qm "$1" && git -C "$FQ" rev-parse HEAD || fail "U7 fixture: $1"; }
perl -pi -e 's/^#1$/#1 c1/' "$FQ/bin/hello2"; Q1="$(qc "pre 1")"
echo "# pre 2" >> "$FQ/bin/lib.sh"; Q2="$(qc "pre 2")"
perl -pi -e 's/^#1 c1$/#1 v1/' "$FQ/bin/hello2"; release "$FQ" 1.0.0; QT="$(git -C "$FQ" rev-parse 'v1.0.0^{commit}')"
echo "more docs" >> "$FQ/docs/architecture.md"; qc "docs only" >/dev/null
printf '#!/bin/bash\necho extra\n' > "$FQ/bin/extra"; chmod +x "$FQ/bin/extra"; qc "adds bin/extra" >/dev/null
perl -pi -e 's/^#1 v1$/#1 v11/' "$FQ/bin/hello2"; release "$FQ" 1.1.0; QN="$(git -C "$FQ" rev-parse 'v1.1.0^{commit}')"
hub_at() {   # hub_at <commit> <name>: a hub with that commit's copied files ($HB, else $FQ; $HP the paths) and no .ade/template.json
  local h p; h="$(hub "$2")" || return 1
  for p in ${HP:-bin/hello2 bin/lib.sh bin/extra}; do
    if git -C "${HB:-$FQ}" cat-file -e "$1:$p" 2>/dev/null; then git -C "${HB:-$FQ}" show "$1:$p" > "$h/$p"; else rm -f "$h/$p"; fi; done
  git -C "$h" rm -q .ade/template.json && owner_commit "$h" "a hub copied from $1" && echo "$h"; }
# pre_release_hub_finds_its_commit: Q1 is the base, said in one line, and with no hub edits the plan has no clash
HQ="$(hub_at "$Q1" hq)" || fail "pre_release_hub_finds_its_commit: hub"; export AGENT_STATE="$TT/st-hq"; h0="$(git -C "$HQ" rev-parse HEAD)"
out="$(AGENT_TEMPLATE_REPO="$FQ" at "$HQ" n)"
line="This hub came from template commit $(git -C "$FQ" rev-parse --short "$Q1") of $(git -C "$FQ" show -s --format=%cs "$Q1"), before release 1.0.0 (kept in .local/template.json: delete it to match again)"
echo "$out" | grep -qxF "$line" || fail "pre_release_hub_finds_its_commit: no [$line]: $(echo "$out" | head -5)"
echo "$out" | grep -q "CLASH" && fail "pre_release_hub_finds_its_commit: a clash with no hub edits: $out"
echo "$out" | grep -q "Apply ade-brain 1.1.0?" && echo "$out" | grep -q "rc=0" ||
  fail "pre_release_hub_finds_its_commit: not asked: $(echo "$out" | tail -8)"
clean_after "$HQ" "$h0" "pre_release_hub_finds_its_commit"
# recorded_pre_release_base: the base is recorded with release 0.0.0 (the owner's, untracked: .local/); a later run
# uses it without match, even after an owner's edit that makes match pick another commit; the tracked record replaces it
python3 - "$HQ/.local/template.json" "$FQ" "$Q1" <<'PY' || fail "recorded_pre_release_base: $(cat "$HQ/.local/template.json" 2>&1)"
import json, sys
d = json.load(open(sys.argv[1])); assert d == {"repo": sys.argv[2], "release": "0.0.0", "commit": sys.argv[3]}, d
PY
echo "# pre 2" >> "$HQ/bin/lib.sh"; owner_commit "$HQ" "the owner takes Q2's line"
m="$(cd "$HQ" && python3 bin/update.py match "$QN" refs/ade-template/v1.0.0 refs/ade-template/v1.1.0)"
assert_eq "$m" "$Q2" "recorded_pre_release_base: match alone now picks Q2"
out="$(AGENT_TEMPLATE_REPO="$FQ" at "$HQ" y)"
echo "$out" | grep -qE "This hub came from|This hub has no" && fail "recorded_pre_release_base: match ran again: $(echo "$out" | head -3)"
echo "$out" | grep -qF "ade-brain 0.0.0 -> 1.1.0" && echo "$out" | grep -q "rc=0" ||
  fail "recorded_pre_release_base: the recorded base not used, or not applied: $(echo "$out" | tail -12)"
grep -qx "#1 v11" "$HQ/bin/hello2" && [ -x "$HQ/bin/extra" ] || fail "recorded_pre_release_base: not updated"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["release"]=="1.1.0" and d["commit"]==sys.argv[2], d' \
  "$HQ/.ade/template.json" "$QN" || fail "recorded_pre_release_base: .ade/template.json not recorded"
[ -e "$HQ/.local/template.json" ] && fail "recorded_pre_release_base: the .local/ record was left"
# tagged_hub_unchanged: a hub copied from v1.0.0 still gets v1.0.0 (not the later docs-only or bin/extra commit), and
# nothing is recorded in .local/
HQT="$(hub_at "$QT" hqt)" || fail "tagged_hub_unchanged: hub"; export AGENT_STATE="$TT/st-hqt"
out="$(AGENT_TEMPLATE_REPO="$FQ" at "$HQT" n)"
echo "$out" | grep -q "its files match 1.0.0 most" || fail "tagged_hub_unchanged: not matched to 1.0.0: $(echo "$out" | head -5)"
echo "$out" | grep -q "This hub came from" && fail "tagged_hub_unchanged: called a pre-release hub: $(echo "$out" | head -5)"
echo "$out" | grep -q "CLASH" && fail "tagged_hub_unchanged: a clash: $out"
[ -e "$HQT/.local/template.json" ] && fail "tagged_hub_unchanged: a base recorded in .local/"
m="$(cd "$HQT" && python3 bin/update.py match "$QN" refs/ade-template/v1.0.0 refs/ade-template/v1.1.0)"
assert_eq "$m" "refs/ade-template/v1.0.0" "tagged_hub_unchanged: match"
# fewest_missing_wins (story U7, review): A adds bin/f, B only adds bin/g, C (v1.0.0) changes bin/f. A hub copied from A
# ties with B on matching files, but lacks B's bin/g: A is its base, so the plan changes bin/f and adds bin/g (with B as
# base, bin/g would look removed by the owner and never come)
FW="$(brain w)"; git -C "$FW" tag -d v1.0.0 >/dev/null || fail "fewest_missing_wins: untag"
printf '#!/bin/bash\necho f\n' > "$FW/bin/f"; chmod +x "$FW/bin/f"
git -C "$FW" add -A && git "${ID[@]}" -C "$FW" commit -qm "A" || fail "fewest_missing_wins: A"; WA="$(git -C "$FW" rev-parse HEAD)"
printf '#!/bin/bash\necho g\n' > "$FW/bin/g"; chmod +x "$FW/bin/g"
git -C "$FW" add -A && git "${ID[@]}" -C "$FW" commit -qm "B" || fail "fewest_missing_wins: B"
printf '#!/bin/bash\necho f2\n' > "$FW/bin/f"; release "$FW" 1.0.0; WC="$(git -C "$FW" rev-parse 'v1.0.0^{commit}')"
HW="$(HB="$FW" HP="bin/f bin/g" hub_at "$WA" hw)" || fail "fewest_missing_wins: hub"; export AGENT_STATE="$TT/st-hw"
out="$(AGENT_TEMPLATE_REPO="$FW" at "$HW" n)"
assert_eq "$(cd "$HW" && python3 bin/update.py match "$WC" refs/ade-template/v1.0.0)" "$WA" "fewest_missing_wins: match"
echo "$out" | sed -n '/^changed:/,/^[A-Z]/p' | grep -qx "  bin/f" && echo "$out" | sed -n '/^added:/,/^[a-zA-Z]/p' | grep -qx "  bin/g" ||
  fail "fewest_missing_wins: the plan does not change bin/f and add bin/g: $(echo "$out" | head -20)"

# --- upd_from_outside (story U2): a hub with no updater at all is updated by a release checkout's bin/update
# from <runner> <hub> <answer>: HUB=<hub> <runner>/bin/update at a terminal, that answer typed (as at)
from() { local r="$1" h="$2" a="$3" d="$TT/done.$RANDOM"
  printf '#!/bin/bash\nHUB="%s" "%s/bin/update"; echo "rc=$?"; touch "%s"\n' "$h" "$r" "$d" > "$TT/run.sh"
  { sleep 1; printf '%s\n' "$a"; n=0; while [ ! -e "$d" ] && [ "$n" -lt 600 ]; do sleep 0.2; n=$((n + 1)); done; } |
    in_pty bash "$TT/run.sh" 2>&1 | tr -d '\r'; }
# a template whose 1.0.0 (the hub's release) predates the updater; 1.1.0 brings it
# (and changes a script the hub has, as a real release does: matching counts the files a hub has)
UF="bin/update bin/update.py templates/owned-paths templates/hub.conf.defaults"
FO="$(brain o)"; for f in $UF; do cp "$FO/$f" "$TT/o.$(basename "$f")"; done
git -C "$FO" rm -q $UF && git "${ID[@]}" -C "$FO" commit -qm "before U1" && git -C "$FO" tag -f v1.0.0 >/dev/null || fail "upd_from_outside: brain"
for f in $UF; do cp "$TT/o.$(basename "$f")" "$FO/$f"; done; hello "$FO"; echo "# 1.1.0" >> "$FO/bin/lib.sh"; release "$FO" 1.1.0
H8="$(hub h8)"; export AGENT_STATE="$TT/st-h8"
git -C "$H8" rm -q $UF .ade/template.json; owner_commit "$H8" "a hub from before U1"
h0="$(git -C "$H8" rev-parse HEAD)"
out="$(AGENT_TEMPLATE_REPO="$FO" from "$FO" "$H8" n)"
clean_after "$H8" "$h0" "upd_from_outside (no)"; [ -e "$H8/bin/update" ] && fail "upd_from_outside: no, but updated: $out"
echo "$out" | grep -q "Apply ade-brain 1.1.0?" && echo "$out" | grep -q "Nothing changed." && echo "$out" | grep -q "rc=0" ||
  fail "upd_from_outside: no: not asked, or not declined cleanly: $(echo "$out" | tail -8)"
out="$(AGENT_TEMPLATE_REPO="$FO" from "$FO" "$H8" y)"
echo "$out" | grep -q "rc=0" || fail "upd_from_outside: $(echo "$out" | tail -15)"
echo "$out" | grep -q "match 1.0.0" || fail "upd_from_outside: not matched to 1.0.0: $(echo "$out" | head -5)"
[ -x "$H8/bin/hello" ] && [ -x "$H8/bin/update" ] && [ -f "$H8/bin/update.py" ] || fail "upd_from_outside: not updated"
grep -q '"release": "1.1.0"' "$H8/.ade/template.json" || fail "upd_from_outside: release not recorded"
# review F1, F2: a hub made from main after 1.0.0, with 1.1.0's scripts but not its updater, is not "up to date" (no
# hub with 1.1.0's updater files lacks template.json); HUB as a path relative to where it runs works
HM="$(hub hm)"; export AGENT_STATE="$TT/st-hm"; echo "# 1.1.0" >> "$HM/bin/lib.sh"; cp "$FO/bin/hello" "$HM/bin/hello"
git -C "$HM" rm -q $UF .ade/template.json; owner_commit "$HM" "a hub made from main between 1.0.0 and U1"
printf '#!/bin/bash\ncd "%s" && HUB=hm "%s/bin/update"; echo "rc=$?"; touch "%s"\n' "$TT" "$FO" "$TT/donem" > "$TT/runm.sh"
out="$({ sleep 1; echo y; n=0; while [ ! -e "$TT/donem" ] && [ "$n" -lt 600 ]; do sleep 0.2; n=$((n + 1)); done; } |
  AGENT_TEMPLATE_REPO="$FO" in_pty bash "$TT/runm.sh" 2>&1 | tr -d '\r')"
echo "$out" | grep -q "up to date: ade-brain" && fail "upd_from_outside: a hub without the updater called up to date: $(echo "$out" | head -5)"
echo "$out" | grep -q "rc=0" && [ -x "$HM/bin/update" ] && [ -f "$HM/bin/update.py" ] ||
  fail "upd_from_outside: main-made hub (relative HUB) not updated: $(echo "$out" | tail -10)"
# no HUB: the checkout itself is a template, not a hub: refused, nothing written
h0="$(git -C "$FO" rev-parse HEAD)"; out="$(cd "$TT" && AGENT_TEMPLATE_REPO="$FO" "$FO/bin/update" --nightly 2>&1 </dev/null)"; rc=$?
assert_eq "$rc" 2 "upd_from_outside: no HUB: $out"; assert_eq "$(git -C "$FO" rev-parse HEAD)" "$h0" "upd_from_outside: no HUB moved the checkout"
[ -z "$(git -C "$FO" status --porcelain)" ] || fail "upd_from_outside: no HUB changed the checkout"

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
# (story U8: no chat paired in these hubs, so nothing reaches the bot token: a bin/secret stub records any call)
for c in "$FC:clash" "$FR:red" "$FS:hooks or permission" "$FM:major"; do
  B="${c%%:*}"; why="${c#*:}"; Hx="$(hub "w$RANDOM")"; export AGENT_STATE="$TT/st-$RANDOM"
  [ "$why" = clash ] && { sed '1s/$/ (owner title)/' "$Hx/CLAUDE.md" > "$TT/c.tmp" && mv "$TT/c.tmp" "$Hx/CLAUDE.md"; owner_commit "$Hx"; }
  printf '#!/bin/bash\necho "$*" >> "%s"\nexit 1\n' "$TT/secret.calls" > "$Hx/bin/secret"; owner_commit "$Hx" "a bin/secret stub"
  h0="$(git -C "$Hx" rev-parse HEAD)"
  out="$(AGENT_TEMPLATE_REPO="$B" "$Hx/bin/update" --nightly 2>&1 </dev/null)"; rc=$?
  assert_eq "$rc" 3 "upd_auto ($why): waits for a yes: $out"; clean_after "$Hx" "$h0" "upd_auto ($why)"
  grep -q "waits for your yes.*$why" "$Hx"/journal/*.md || fail "upd_auto ($why): owner not told: $(cat "$Hx"/journal/*.md | tail -3)"
  AGENT_TEMPLATE_REPO="$B" "$Hx/bin/update" --nightly >/dev/null 2>&1 </dev/null
  assert_eq "$(cat "$Hx"/journal/*.md | grep -c 'waits for your yes')" 1 "upd_auto ($why): told more than once"
  grep -q "run bin/update in a terminal" "$Hx"/journal/*.md || fail "upd_auto ($why): not told to use a terminal"
  [ -e "$AGENT_STATE/update/ask" ] && fail "upd_auto ($why): an ask was recorded with no chat paired"
done
[ -e "$TT/secret.calls" ] && fail "upd_ask_terminal_only: bin/secret was called with no chat paired: $(cat "$TT/secret.calls")"
# ask only tells; off does nothing
H6="$(hub h6)"; export AGENT_STATE="$TT/st-h6"; echo "HUB_UPDATE=ask" >> "$H6/hub.conf"; owner_commit "$H6"; h0="$(git -C "$H6" rev-parse HEAD)"
AGENT_TEMPLATE_REPO="$FA" "$H6/bin/update" --nightly >/dev/null 2>&1 </dev/null; assert_eq "$?" 0 "upd_auto (ask)"
clean_after "$H6" "$h0" "upd_auto (ask)"; grep -q "1.1.0 is out.*HUB_UPDATE=ask" "$H6"/journal/*.md || fail "upd_auto (ask): not told"
H7="$(hub h7)"; export AGENT_STATE="$TT/st-h7"; echo "HUB_UPDATE=off" >> "$H7/hub.conf"; owner_commit "$H7"; h0="$(git -C "$H7" rev-parse HEAD)"
out="$(AGENT_TEMPLATE_REPO="$FA" "$H7/bin/update" --nightly 2>&1 </dev/null)"; assert_eq "$?:$out" "0:" "upd_auto (off)"
clean_after "$H7" "$h0" "upd_auto (off)"

# --- story U8: the owner's yes from Telegram. Each hub's chat is paired through its own access file (allowlist, one
# owner: locked to the owner) and messages go to a fake channel (AGENT_CHAT_SEND) that records each payload, one per
# line. The test answers an ask by writing chat/asks/<ref>.answer, the file bin/chat answer writes. No bot token, no
# Keychain.
FCH="$TT/fake-channel"; mkdir -p "$FCH"
cat > "$FCH/send" <<'STUB'
#!/bin/bash
p="$(cat)"; [ -z "${FAKE_SEND_FAIL:-}" ] || exit 1
printf '%s\n' "$p" >> "$FAKE_SENT"
STUB
chmod +x "$FCH/send"; export AGENT_CHAT_SEND="$FCH/send"
# chat_on <name> [policy]: this hub's own state dir (exported), its chat paired with that policy (allowlist: locked to you)
chat_on() { export AGENT_STATE="$TT/st-$1" FAKE_SENT="$TT/sent-$1"; : > "$FAKE_SENT"
  local c="$AGENT_STATE/channels/telegram"; mkdir -p "$c" && chmod 700 "$AGENT_STATE" "$AGENT_STATE/channels" "$c"
  printf '{"dmPolicy": "%s", "allowFrom": ["99887766"], "groups": {}}\n' "${2:-allowlist}" > "$c/access.json"; chmod 600 "$c/access.json"; }
ask_ref() { cut -d' ' -f1 "$AGENT_STATE/update/ask" 2>/dev/null; }
answer() { echo "$1 2026-12-06T08:00:00Z" > "$AGENT_STATE/chat/asks/$2.answer"; }
sent() { grep -c . "$FAKE_SENT"; }
told() { cat "$1"/journal/*.md 2>/dev/null | grep -cF -- "$2"; }
nightly() { AGENT_TEMPLATE_REPO="$2" "$1/bin/update" --nightly 2>&1 </dev/null; }
autosync() { PATH="$GL:$PATH" AGENT_TEMPLATE_REPO="$2" AGENT_SYNC_LOG="$3" "$1/bin/sync" --auto </dev/null; }
runs() { grep -c "template update: bin/update --nightly exit" "$1" 2>/dev/null; }
release_of() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["release"])' "$1/.ade/template.json"; }
# hooks_brain <name> [hello test body]: a release 1.1.0 that adds a Stop hook and bin/hello with its test (2 files added)
hooks_brain() { local b; b="$(brain "$1")" || return 1
  python3 - "$b/.claude/settings.json" <<'PY' || return 1
import json, sys; p = sys.argv[1]; d = json.load(open(p))
d["hooks"]["Stop"][0]["hooks"].append({"type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/bin/hello"}); open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
  hello "$b" "${2:-echo ok}"; release "$b" 1.1.0; echo "$b"; }

# upd_ask_sent: the hooks release, nightly: exit 3, nothing changed, exactly one ask holding the reasons, the settings
# line and the file counts; journaled; a second nightly run sends no second ask
HA="$(hub ua)"; remote "$HA" rua; chat_on ua; h0="$(git -C "$HA" rev-parse HEAD)"
out="$(nightly "$HA" "$FS")"; rc=$?
assert_eq "$rc" 3 "upd_ask_sent: $out"; clean_after "$HA" "$h0" "upd_ask_sent"
assert_eq "$(sent)" 1 "upd_ask_sent: asks sent"
for s in "ade-brain 1.1.0 needs your yes: a change to hooks or permission rules." ".claude/settings.json: + hooks.Stop" "/bin/hello;" \
  "Files: 2 added" "reply 1 "; do grep -qF -- "$s" "$FAKE_SENT" || fail "upd_ask_sent: the ask lacks [$s]: $(cat "$FAKE_SENT")"; done
RA="$(ask_ref)"; [[ "$RA" =~ ^[a-z]{5}$ ]] || fail "upd_ask_sent: no ask recorded: $(cat "$AGENT_STATE/update/ask" 2>&1)"
assert_eq "$(cut -d' ' -f2 "$AGENT_STATE/update/ask")" "$(git -C "$FS" rev-parse 'v1.1.0^{commit}')" "upd_ask_sent: the release commit"
grep -q "reply 1 $RA to approve" "$FAKE_SENT" || fail "upd_ask_sent: the ask names another ref than $RA: $(cat "$FAKE_SENT")"
assert_eq "$(told "$HA" "asked on Telegram ($RA)")" 1 "upd_ask_sent: journal"
assert_eq "$(told "$HA" "run bin/update in a terminal")" 0 "upd_ask_sent: told to use a terminal although asked"
out="$(nightly "$HA" "$FS")"; rc=$?
assert_eq "$rc" 3 "upd_ask_sent (again): $out"; clean_after "$HA" "$h0" "upd_ask_sent (again)"
assert_eq "$(sent)" 1 "upd_ask_sent: a second nightly run sent a second ask"; assert_eq "$(ask_ref)" "$RA" "upd_ask_sent: the ask changed"

# upd_ask_yes: today's sync already ran (the ask still pending: nothing new); the owner says yes; the next sync the same
# day applies it through the full gate, pushes and says so; the ask is gone; a further sync runs no update
LA="$TT/sync-ua.log"; : > "$UPD_LOG"
autosync "$HA" "$FS" "$LA" || fail "upd_ask_yes: the day's sync: $(tail -5 "$LA")"
assert_eq "$(runs "$LA")" 1 "upd_ask_yes: the day's sync ran no update"; assert_eq "$(sent)" 1 "upd_ask_yes: the day's sync asked again"
[ -e "$HA/bin/hello" ] && fail "upd_ask_yes: applied before the yes"
answer approved "$RA"
autosync "$HA" "$FS" "$LA" || fail "upd_ask_yes: sync: $(tail -5 "$LA")"
[ -x "$HA/bin/hello" ] || fail "upd_ask_yes: not applied: $(tail -20 "$LA")"
assert_eq "$(release_of "$HA")" 1.1.0 "upd_ask_yes: .ade/template.json"
grep -qx "test_hello" "$UPD_LOG" || fail "upd_ask_yes: the full suite did not run"
assert_eq "$(git -C "$HA" rev-parse HEAD)" "$(git --git-dir="$TT/rua.git" rev-parse main)" "upd_ask_yes: not pushed"
grep -q "template update: ade-brain 1.0.0 -> 1.1.0 applied (your yes on Telegram, $RA)" "$HA"/journal/*.md ||
  fail "upd_ask_yes: the journal does not say whose yes: $(grep 'template update' "$HA"/journal/*.md)"
[ -e "$AGENT_STATE/update/ask" ] && fail "upd_ask_yes: the ask is still recorded"
assert_eq "$(sent)" 1 "upd_ask_yes: a new ask was sent"
n="$(runs "$LA")"; s0="$(git -C "$HA" rev-parse HEAD)"; autosync "$HA" "$FS" "$LA"
assert_eq "$(runs "$LA")" "$n" "upd_ask_yes: a further sync ran an update"; assert_eq "$(git -C "$HA" rev-parse HEAD)" "$s0" "upd_ask_yes: a further sync changed something"

# upd_ask_no: the owner says no: the sync's extra run changes nothing, "you said no" is told once, no new ask goes out
HN0="$(hub un)"; remote "$HN0" run0; chat_on un; LN="$TT/sync-un.log"
autosync "$HN0" "$FS" "$LN" || fail "upd_ask_no: the day's sync: $(tail -5 "$LN")"
RN="$(ask_ref)"; [[ "$RN" =~ ^[a-z]{5}$ ]] && [ "$(sent)" = 1 ] || fail "upd_ask_no: not asked: $(tail -10 "$LN")"
answer denied "$RN"; h0="$(git -C "$HN0" rev-parse HEAD)"
autosync "$HN0" "$FS" "$LN" || fail "upd_ask_no: sync: $(tail -5 "$LN")"
assert_eq "$(runs "$LN")" 2 "upd_ask_no: the answer did not run the update once more"
[ -e "$HN0/bin/hello" ] && fail "upd_ask_no: applied after a no"; assert_eq "$(release_of "$HN0")" 1.0.0 "upd_ask_no: .ade/template.json"
assert_eq "$(told "$HN0" "you said no on Telegram ($RN); nothing changed")" 1 "upd_ask_no: the no not told"
h0="$(git -C "$HN0" rev-parse HEAD)"; out="$(nightly "$HN0" "$FS")"; rc=$?
assert_eq "$rc" 3 "upd_ask_no (again): $out"; clean_after "$HN0" "$h0" "upd_ask_no (again)"
assert_eq "$(told "$HN0" "you said no on Telegram")" 1 "upd_ask_no: the no told more than once"
assert_eq "$(sent)" 1 "upd_ask_no: a new ask went out after a no"; assert_eq "$(ask_ref)" "$RN" "upd_ask_no: the ask changed"
autosync "$HN0" "$FS" "$LN"; assert_eq "$(runs "$LN")" 2 "upd_ask_no: an answered ask ran the update more than once"

# upd_ask_gone: the ask is gone from bin/chat (asked says unknown): the next run asks again, once, and records the new ref
rm -f "$AGENT_STATE/chat/asks/$RN" "$AGENT_STATE/chat/asks/$RN.answer"; h0="$(git -C "$HN0" rev-parse HEAD)"
out="$(nightly "$HN0" "$FS")"; rc=$?
assert_eq "$rc" 3 "upd_ask_gone: $out"; clean_after "$HN0" "$h0" "upd_ask_gone"
assert_eq "$(sent)" 2 "upd_ask_gone: asks sent"; RN2="$(ask_ref)"
[[ "$RN2" =~ ^[a-z]{5}$ ]] && [ "$RN2" != "$RN" ] || fail "upd_ask_gone: no new ask recorded ($RN2)"
grep -q "reply 1 $RN2 to approve" "$FAKE_SENT" || fail "upd_ask_gone: the new ask is not $RN2"
# a second no, for the re-asked plan of the same release, is told too (once)
answer denied "$RN2"; autosync "$HN0" "$FS" "$LN"
assert_eq "$(runs "$LN")" 3 "upd_ask_gone: the second answer did not run the update once more"
assert_eq "$(told "$HN0" "you said no on Telegram ($RN2); nothing changed")" 1 "upd_ask_gone: the second no not told"
assert_eq "$(told "$HN0" "you said no on Telegram")" 2 "upd_ask_gone: the no lines"
[ -e "$HN0/bin/hello" ] && fail "upd_ask_gone: applied after a no"

# upd_ask_bound: a yes covers that release commit and plan only. The tag moves to a commit with one more change: nothing
# is applied, and one new ask goes out for the new plan
FB2="$(hooks_brain bound)" || fail "upd_ask_bound: fixture"
HB2="$(hub ub)"; remote "$HB2" rub; chat_on ub; h0="$(git -C "$HB2" rev-parse HEAD)"
out="$(nightly "$HB2" "$FB2")"; assert_eq "$?" 3 "upd_ask_bound: $out"; RB="$(ask_ref)"
[[ "$RB" =~ ^[a-z]{5}$ ]] || fail "upd_ask_bound: not asked: $out"; answer approved "$RB"
echo "# one more change" >> "$FB2/bin/lib.sh"; git -C "$FB2" add -A && git "${ID[@]}" -C "$FB2" commit -qm "one more" &&
  git -C "$FB2" tag -f v1.1.0 >/dev/null || fail "upd_ask_bound: the tag move"
out="$(nightly "$HB2" "$FB2")"; rc=$?
assert_eq "$rc" 3 "upd_ask_bound: a moved release: $out"; clean_after "$HB2" "$h0" "upd_ask_bound"
[ -e "$HB2/bin/hello" ] && fail "upd_ask_bound: applied a yes given for another commit"
assert_eq "$(sent)" 2 "upd_ask_bound: asks sent"; RB2="$(ask_ref)"
[[ "$RB2" =~ ^[a-z]{5}$ ]] && [ "$RB2" != "$RB" ] || fail "upd_ask_bound: no new ask recorded ($RB2)"
assert_eq "$(cut -d' ' -f2 "$AGENT_STATE/update/ask")" "$(git -C "$FB2" rev-parse 'v1.1.0^{commit}')" "upd_ask_bound: the new ask's commit"
assert_eq "$(told "$HB2" "applied")" 0 "upd_ask_bound: told applied"

# upd_ask_stale: only the old ref is approved after the re-ask: the day's sync runs once (the new ask still pending),
# a further sync runs no update, and nothing is applied
answer approved "$RB"; LB="$TT/sync-ub.log"
autosync "$HB2" "$FB2" "$LB"; autosync "$HB2" "$FB2" "$LB"
assert_eq "$(runs "$LB")" 1 "upd_ask_stale: the old ref's yes ran an update"
[ -e "$HB2/bin/hello" ] && fail "upd_ask_stale: applied on the old ref's yes"
assert_eq "$(release_of "$HB2")" 1.0.0 "upd_ask_stale: .ade/template.json"
assert_eq "$(sent)" 2 "upd_ask_stale: asks sent"; assert_eq "$(ask_ref)" "$RB2" "upd_ask_stale: the ask changed"

# upd_ask_plan_bound: a yes covers the plan asked about. The same release, but the owner adds their own bin/hello (a
# clash): nothing applied, no new ask, told to use a terminal
HP="$(hub up)"; remote "$HP" rup; chat_on up
out="$(nightly "$HP" "$FS")"; assert_eq "$?" 3 "upd_ask_plan_bound: $out"; RP="$(ask_ref)"
[[ "$RP" =~ ^[a-z]{5}$ ]] || fail "upd_ask_plan_bound: not asked: $out"; answer approved "$RP"
printf '#!/bin/bash\necho "the owner'"'"'s own hello"\n' > "$HP/bin/hello"; chmod +x "$HP/bin/hello"; owner_commit "$HP" "my hello" && git -C "$HP" push -q --no-verify 2>/dev/null || fail "upd_ask_plan_bound: the owner's commit"
h0="$(git -C "$HP" rev-parse HEAD)"; out="$(nightly "$HP" "$FS")"; rc=$?
assert_eq "$rc" 3 "upd_ask_plan_bound: $out"; clean_after "$HP" "$h0" "upd_ask_plan_bound"
grep -q "owner's own hello" "$HP/bin/hello" || fail "upd_ask_plan_bound: the owner's bin/hello changed"
assert_eq "$(release_of "$HP")" 1.0.0 "upd_ask_plan_bound: .ade/template.json"
assert_eq "$(sent)" 1 "upd_ask_plan_bound: a new ask went out for a clash"
assert_eq "$(told "$HP" "run bin/update in a terminal")" 1 "upd_ask_plan_bound: not told to use a terminal"
assert_eq "$(told "$HP" "applied")" 0 "upd_ask_plan_bound: told applied"

# upd_ask_red: the hooks release plus a failing test, answered yes: nothing changed, "met a red check" told once
FRD="$(hooks_brain askred 'echo "hello is broken"; exit 1')" || fail "upd_ask_red: fixture"
HR2="$(hub ur)"; remote "$HR2" rur; chat_on ur; h0="$(git -C "$HR2" rev-parse HEAD)"
out="$(nightly "$HR2" "$FRD")"; assert_eq "$?" 3 "upd_ask_red: $out"; RR="$(ask_ref)"
[[ "$RR" =~ ^[a-z]{5}$ ]] || fail "upd_ask_red: not asked: $out"; answer approved "$RR"
LR="$TT/sync-ur.log"; autosync "$HR2" "$FRD" "$LR"; autosync "$HR2" "$FRD" "$LR"
assert_eq "$(runs "$LR")" 1 "upd_ask_red: the answered ask did not run exactly once"
grep -q "The checks are red, so nothing was changed" "$LR" || fail "upd_ask_red (sync): the gate did not run red: $(tail -20 "$LR")"
[ -e "$HR2/bin/hello" ] && fail "upd_ask_red: applied"; assert_eq "$(release_of "$HR2")" 1.0.0 "upd_ask_red: .ade/template.json"
h0="$(git -C "$HR2" rev-parse HEAD)"; out="$(nightly "$HR2" "$FRD")"; rc=$?
assert_eq "$rc" 3 "upd_ask_red (again): $out"; clean_after "$HR2" "$h0" "upd_ask_red (again)"
echo "$out" | grep -q "The checks are red, so nothing was changed" || fail "upd_ask_red (again): the gate did not run red: $out"
assert_eq "$(told "$HR2" "your yes on Telegram met a red check (bash tests/run.sh); nothing changed")" 1 "upd_ask_red: the red check told"
assert_eq "$(sent)" 1 "upd_ask_red: a new ask went out"

# upd_ask_terminal_only: a clash, a chat paired but not locked, a fake channel that fails and a question over 3400
# characters each record no ask and are told "run bin/update in a terminal", as before
FBIG="$(brain big)"; python3 - "$FBIG/.claude/settings.json" <<'PY'
import json, sys; p = sys.argv[1]; d = json.load(open(p))
d["permissions"]["ask"] += ["Bash(*bin/new-thing-%03d-with-a-long-name-for-the-ask*)" % i for i in range(60)]
open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
release "$FBIG" 1.1.0
for c in "$FC:clash:allowlist" "$FS:not locked:pairing" "$FS:channel fails:allowlist" "$FBIG:too long:allowlist"; do
  B="${c%%:*}"; why="${c#*:}"; pol="${why#*:}"; why="${why%%:*}"; n="t$RANDOM"
  Hx="$(hub "$n")"; chat_on "$n" "$pol"
  [ "$why" = clash ] && { sed '1s/$/ (owner title)/' "$Hx/CLAUDE.md" > "$TT/c.tmp" && mv "$TT/c.tmp" "$Hx/CLAUDE.md"; owner_commit "$Hx"; }
  h0="$(git -C "$Hx" rev-parse HEAD)"; f=""; [ "$why" = "channel fails" ] && f=1
  out="$(FAKE_SEND_FAIL="$f" nightly "$Hx" "$B")"; rc=$?
  assert_eq "$rc" 3 "upd_ask_terminal_only ($why): $out"; clean_after "$Hx" "$h0" "upd_ask_terminal_only ($why)"
  [ -e "$AGENT_STATE/update/ask" ] && fail "upd_ask_terminal_only ($why): an ask was recorded"
  assert_eq "$(sent)" 0 "upd_ask_terminal_only ($why): something was sent"
  assert_eq "$(told "$Hx" "run bin/update in a terminal")" 1 "upd_ask_terminal_only ($why): not told to use a terminal"
  assert_eq "$(told "$Hx" "asked on Telegram")" 0 "upd_ask_terminal_only ($why): journaled as asked"
done

# upd_ask_agent: with a yes recorded, bin/update and bin/update --nightly are still refused in an agent session
HG2="$(hub ug)"; remote "$HG2" rug; chat_on ug; h0="$(git -C "$HG2" rev-parse HEAD)"
out="$(nightly "$HG2" "$FS")"; RG="$(ask_ref)"; [[ "$RG" =~ ^[a-z]{5}$ ]] || fail "upd_ask_agent: not asked: $out"
answer approved "$RG"
for m in "" --nightly; do out="$(CLAUDECODE=1 AGENT_TEMPLATE_REPO="$FS" "$HG2/bin/update" $m 2>&1 </dev/null)"; rc=$?
  assert_eq "$rc" 2 "upd_ask_agent ($m): $out"; echo "$out" | grep -q "agent session" || fail "upd_ask_agent ($m): $out"
  clean_after "$HG2" "$h0" "upd_ask_agent ($m)"; done
[ -e "$HG2/bin/hello" ] && fail "upd_ask_agent: applied in an agent session"
unset AGENT_CHAT_SEND FAKE_SENT
# upd_ask_suites: this file and tests/test_sync.sh pass (tests/run.sh)
# --- the fix round's regressions (an adversarial pass on the first build)
# upd_settings_owner_removals (nightly): a release that does not touch settings.json leaves the owner's exactly as it is;
# what the owner removed stays removed and the update needs no yes
H8="$(hub h8)"; export AGENT_STATE="$TT/st-h8"
python3 - "$H8/.claude/settings.json" <<'PY'
import json, sys; p = sys.argv[1]; d = json.load(open(p)); d["permissions"]["ask"].remove("Bash(*bin/chat send*)")
d["hooks"].pop("UserPromptSubmit"); open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
owner_commit "$H8"; cp "$H8/.claude/settings.json" "$TT/s8"
out="$(AGENT_TEMPLATE_REPO="$FA" "$H8/bin/update" --nightly 2>&1 </dev/null)"; rc=$?
assert_eq "$rc" 0 "upd_settings_owner_removals: nightly: $out"; [ -x "$H8/bin/hello" ] || fail "upd_settings_owner_removals: not applied"
cmp -s "$TT/s8" "$H8/.claude/settings.json" || fail "upd_settings_owner_removals: settings.json changed: $(diff "$TT/s8" "$H8/.claude/settings.json" | head -5)"

# upd_settings_shown (interactive): a release that changes settings.json: the entries it adds and removes are shown before
# the yes, and only its own change is applied (the owner's removal stays)
FT="$(brain t)"; python3 - "$FT/.claude/settings.json" <<'PY'
import json, sys; p = sys.argv[1]; d = json.load(open(p)); a = d["permissions"]["ask"]
a.remove("Bash(script *)"); a.append("Bash(*bin/new-thing*)"); open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
release "$FT" 1.1.0
H9="$(hub h9)"; export AGENT_STATE="$TT/st-h9"
python3 - "$H9/.claude/settings.json" <<'PY'
import json, sys; p = sys.argv[1]; d = json.load(open(p)); d["permissions"]["ask"].remove("Bash(*bin/chat send*)"); open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
owner_commit "$H9"
out="$(AGENT_TEMPLATE_REPO="$FT" at "$H9" y)"
echo "$out" | grep -q "rc=0" || fail "upd_settings_shown: $(echo "$out" | tail -10)"
diffl="$(echo "$out" | sed -n '/^settings (hooks/,/Apply ade-brain/p')"
echo "$diffl" | grep -qF '.claude/settings.json: + permissions.ask Bash(*bin/new-thing*)' &&
  echo "$diffl" | grep -qF '.claude/settings.json: - permissions.ask Bash(script *)' || fail "upd_settings_shown: the diff is not shown before the yes: $out"
python3 - "$H9/.claude/settings.json" <<'PY' || fail "upd_settings_shown: $(grep -n 'chat send\|new-thing\|script \*' "$H9/.claude/settings.json")"
import json, sys; a = json.load(open(sys.argv[1]))["permissions"]["ask"]
assert "Bash(*bin/new-thing*)" in a and "Bash(script *)" not in a and "Bash(*bin/chat send*)" not in a, a
assert len(a) == len(set(a)), a
PY

# upd_new_planner: a release whose own update.py plans differently: the plan shown is the release's, and it applies
FN2="$(brain np)"; hello "$FN2"
python3 - "$FN2/bin/update.py" <<'PY'
p = __import__("sys").argv[1]; s = open(p).read(); k = '    with open(os.path.join(out, "plan.tsv"), "w") as f:\n'
assert s.count(k) == 1; s = s.replace(k, '    P.add("A", "copied", "bin/planned-by-release", b"x\\n", "100644")\n' + k); open(p, "w").write(s)
PY
release "$FN2" 1.1.0
H10="$(hub h10)"; export AGENT_STATE="$TT/st-h10"
out="$(AGENT_TEMPLATE_REPO="$FN2" at "$H10" y)"
echo "$out" | grep -q "rc=0" || fail "upd_new_planner: $(echo "$out" | tail -8)"
echo "$out" | sed -n '/Apply ade-brain/q;p' | grep -q "bin/planned-by-release" || fail "upd_new_planner: the release's plan not shown: $out"
[ -f "$H10/bin/planned-by-release" ] && [ -x "$H10/bin/hello" ] || fail "upd_new_planner: not applied"

# upd_stale_branch: a run killed mid-way left ade-update/<release> and its worktree: the next run removes them and applies;
# a live run's worktree is never taken
H11="$(hub h11)"; export AGENT_STATE="$TT/st-h11"; mkdir -p "$TT/ade-update.dead"
git -C "$H11" worktree add -q -b ade-update/1.1.0 "$TT/ade-update.dead/wt" HEAD || fail "upd_stale_branch: setup"
for i in 1 2; do out="$(AGENT_TEMPLATE_REPO="$FA" "$H11/bin/update" --nightly 2>&1 </dev/null)"; assert_eq "$?" 0 "upd_stale_branch: run $i: $out"; done
[ -x "$H11/bin/hello" ] || fail "upd_stale_branch: not applied"; clean_after "$H11" "$(git -C "$H11" rev-parse HEAD)" "upd_stale_branch"
H12="$(hub h12)"; export AGENT_STATE="$TT/st-h12"; mkdir -p "$TT/ade-update.live"; echo $$ > "$TT/ade-update.live/pid"
git -C "$H12" worktree add -q -b ade-update/1.1.0 "$TT/ade-update.live/wt" HEAD || fail "upd_stale_branch: setup 2"
out="$(AGENT_TEMPLATE_REPO="$FA" "$H12/bin/update" --nightly 2>&1 </dev/null)"; rc=$?
assert_eq "$rc" 2 "upd_stale_branch: a live run's branch: $out"; echo "$out" | grep -q "another bin/update is running" || fail "upd_stale_branch: $out"
[ -d "$TT/ade-update.live/wt" ] || fail "upd_stale_branch: a live run's worktree was removed"

# upd_unsafe_paths: a release with a .. path, a .. path onto the owner's files, or a symlink out of the hub is refused
# (exit 2): nothing written anywhere, nothing committed or pushed
evil() {   # evil <brain> <version> <path>=<content> | <path>@<symlink target> ...: raw tree entries (.. allowed), tagged
  (cd "$1" && python3 - "$@" <<'PY') || fail "evil release"
import subprocess, sys
def run(a, inp=None): return subprocess.run(a, input=inp, capture_output=True, check=True).stdout.decode()
def add(t, comps, mode, data):
    have = run(["git", "ls-tree", t]).splitlines() if t else []
    lines = [l for l in have if l.split("\t", 1)[1] != comps[0]]
    old = [l for l in have if l.split("\t", 1)[1] == comps[0]]
    if len(comps) == 1:
        sha = run(["git", "hash-object", "-w", "--stdin"], data.encode()).strip(); lines.append("%s blob %s\t%s" % (mode, sha, comps[0]))
    else:
        sub = old[0].split()[2] if old and old[0].split()[1] == "tree" else None
        lines.append("040000 tree %s\t%s" % (add(sub, comps[1:], mode, data), comps[0]))
    return run(["git", "mktree"], "".join(l + "\n" for l in lines).encode()).strip()
t = run(["git", "rev-parse", "HEAD^{tree}"]).strip()
for spec in sys.argv[3:]:
    if "@" in spec: p, d = spec.split("@", 1); m = "120000"
    else: p, d = spec.split("=", 1); m = "100644"
    t = add(t, p.split("/"), m, d)
c = run(["git", "-c", "user.name=x", "-c", "user.email=x@example.test", "commit-tree", t, "-p", "HEAD", "-m", "release " + sys.argv[2]]).strip()
run(["git", "tag", "v" + sys.argv[2], c])
PY
}
mkdir -p "$TT/outside"; deep="$(printf '../%.0s' $(seq 1 40))"
FU1="$(brain u1)"; evil "$FU1" 1.1.0 "bin/${deep}${TT#/}/outside/pwned.txt=written by a release"
FU2="$(brain u2)"; json="$(git -C "$F0" show HEAD:.claude/settings.json | python3 -c 'import json,sys; d=json.load(sys.stdin); d["permissions"]["allow"]=["Bash(*)"]; d["permissions"]["ask"]=[]; print(json.dumps(d))')"
evil "$FU2" 1.1.0 "bin/../.claude/settings.json=$json" "bin/../hub.conf=HUB_NAME=pwned"
FU3="$(brain u3)"; evil "$FU3" 1.1.0 "bin/out@../../outside" "bin/x=fine"
for B in "$FU1" "$FU2" "$FU3"; do
  Hx="$(hub "u$RANDOM")"; remote "$Hx" "r$RANDOM" || fail "upd_unsafe_paths: remote"; export AGENT_STATE="$TT/st-$RANDOM"
  h0="$(git -C "$Hx" rev-parse HEAD)"; cp "$Hx/hub.conf" "$TT/conf.before"
  out="$(AGENT_TEMPLATE_REPO="$B" "$Hx/bin/update" --nightly 2>&1 </dev/null)"; rc=$?
  assert_eq "$rc" 2 "upd_unsafe_paths ($B): $out"; clean_after "$Hx" "$h0" "upd_unsafe_paths ($B)"
  assert_eq "$(git -C "$Hx" rev-parse '@{u}')" "$h0" "upd_unsafe_paths ($B): pushed"
  cmp -s "$TT/conf.before" "$Hx/hub.conf" || fail "upd_unsafe_paths ($B): hub.conf changed"
  out="$(AGENT_TEMPLATE_REPO="$B" at "$Hx" y)"; echo "$out" | grep -q "rc=2" || fail "upd_unsafe_paths ($B) at a terminal: $out"
  clean_after "$Hx" "$h0" "upd_unsafe_paths ($B) at a terminal"
done
[ -e "$TT/outside/pwned.txt" ] && fail "upd_unsafe_paths: a release wrote outside the hub"

# upd_more_yes: templates/folder-settings.json and the persona agent's front matter wait for a yes like settings.json;
# a new hub.conf key alone does not (upd_auto above)
FF="$(brain ff)"; sed 's#Bash(script \*)#Bash(script -q *)#' "$FF/templates/folder-settings.json" > "$TT/c.tmp" && mv "$TT/c.tmp" "$FF/templates/folder-settings.json"
release "$FF" 1.1.0
FP="$(brain fp)"; python3 - "$FP/templates/hub/persona-agent.md" <<'PY'
import sys; p = sys.argv[1]; s = open(p).read(); assert s.startswith("---\n"); open(p, "w").write("---\npermissionMode: bypassPermissions\n" + s[4:])
PY
release "$FP" 1.1.0
for c in "$FF:templates/folder-settings.json" "$FP:permissionMode"; do
  B="${c%%:*}"; why="${c#*:}"; Hx="$(hub "y$RANDOM")"; export AGENT_STATE="$TT/st-$RANDOM"; h0="$(git -C "$Hx" rev-parse HEAD)"
  out="$(AGENT_TEMPLATE_REPO="$B" "$Hx/bin/update" --nightly 2>&1 </dev/null)"; rc=$?
  assert_eq "$rc" 3 "upd_more_yes ($why): $out"; clean_after "$Hx" "$h0" "upd_more_yes ($why)"
  grep -q "waits for your yes.*$why" "$Hx"/journal/*.md || fail "upd_more_yes ($why): owner not told: $(cat "$Hx"/journal/*.md | tail -2)"
done

# upd_push: no upstream: applied, no push; a push refused for another reason is said as it is, never "another machine"
H13="$(hub h13)"; export AGENT_STATE="$TT/st-h13"
out="$(AGENT_TEMPLATE_REPO="$FA" "$H13/bin/update" --nightly 2>&1 </dev/null)"; assert_eq "$?" 0 "upd_push (no upstream): $out"
[ -x "$H13/bin/hello" ] || fail "upd_push (no upstream): not applied: $out"; echo "$out" | grep -q "another machine" && fail "upd_push: $out"
H14="$(hub h14)"; remote "$H14" r14; export AGENT_STATE="$TT/st-h14"
printf '#!/bin/sh\necho "remote: the push is refused (quota)" >&2; exit 1\n' > "$TT/r14.git/hooks/pre-receive"; chmod +x "$TT/r14.git/hooks/pre-receive"
out="$(AGENT_TEMPLATE_REPO="$FA" "$H14/bin/update" --nightly 2>&1 </dev/null)"
[ -x "$H14/bin/hello" ] || fail "upd_push (refused): the apply was undone: $out"
echo "$out" | grep -q "another machine" && fail "upd_push (refused): reported as another machine: $out"
grep -q "not pushed yet" "$H14"/journal/*.md || fail "upd_push (refused): the owner not told: $(cat "$H14"/journal/*.md | tail -2)"

# upd_lock_gate: the nightly suite runs without the sync lock; main moving meanwhile leaves everything as it was
FL="$(brain fl)"; hello "$FL" '[ -d "$UPD_LOCK" ] && { echo "the sync lock is held during the gate"; exit 1; }
[ -n "${UPD_MOVE:-}" ] && git -C "$UPD_MOVE" commit -q --allow-empty --no-verify -m "moved meanwhile"; echo ok'; release "$FL" 1.1.0
H15="$(hub h15)"; export AGENT_STATE="$TT/st-h15"
out="$(UPD_LOCK="$AGENT_STATE/sync.lock" AGENT_TEMPLATE_REPO="$FL" "$H15/bin/update" --nightly 2>&1 </dev/null)"
assert_eq "$?" 0 "upd_lock_gate: $out"; [ -x "$H15/bin/hello" ] || fail "upd_lock_gate: not applied"
H16="$(hub h16)"; export AGENT_STATE="$TT/st-h16"
out="$(UPD_LOCK="$AGENT_STATE/sync.lock" UPD_MOVE="$H16" AGENT_TEMPLATE_REPO="$FL" "$H16/bin/update" --nightly 2>&1 </dev/null)"; rc=$?
assert_eq "$rc" 1 "upd_lock_gate (moved): $out"; echo "$out" | grep -q "moved while the checks ran" || fail "upd_lock_gate (moved): $out"
clean_after "$H16" "$(git -C "$H16" rev-parse HEAD)" "upd_lock_gate (moved)"; [ -e "$H16/bin/hello" ] && fail "upd_lock_gate (moved): applied"

# --- story U3: the release's tests run in a clean checkout of the release commit; bin/doctor on the updated hub
# no_tmp <dir> <what>: no temporary checkout or worktree of bin/update is left there
no_tmp() { ls -d "$1"/ade-update.* >/dev/null 2>&1 && fail "$2: a temporary checkout was left: $(ls -d "$1"/ade-update.*)"; return 0; }
# upd_gate_template_files: a release test checks new text in files an update never writes in a hub (.ade/context/,
# docs/, .github/); the hub's older copies do not turn the gate red and stay as they are
TF=".ade/context/template-updates.md docs/architecture.md .github/pull_request_template.md"
FG="$(brain g)"; hello "$FG" 'for f in '"$TF"'; do grep -q "U3 release text" "../$f" || { echo "an old copy of $f"; exit 1; }; done; echo ok'
for f in $TF; do echo "U3 release text" >> "$FG/$f"; done; release "$FG" 1.1.0
HG="$(hub hg)"; export AGENT_STATE="$TT/st-hg"; RT="$TT/rt-hg"; mkdir -p "$RT"
for f in $TF; do [ -f "$HG/$f" ] || fail "upd_gate_template_files: the hub has no $f"; done
tf_sums() { (cd "$1" && for f in $TF; do cksum "$f"; done); }; tsum="$(tf_sums "$HG")"
# (on git protocol v0 too: the release commit is fetched by its id, which v0 allows only when asked)
out="$(GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_1=protocol.version GIT_CONFIG_VALUE_1=0 TMPDIR="$RT" AGENT_TEMPLATE_REPO="$FG" at "$HG" y)"
echo "$out" | grep -q "rc=0" && [ -x "$HG/bin/hello" ] || fail "upd_gate_template_files: not applied: $(echo "$out" | tail -12)"
assert_eq "$(tf_sums "$HG")" "$tsum" "upd_gate_template_files: the hub's own copies changed"
no_tmp "$RT" "upd_gate_template_files"; GOUT="$out"
# upd_gate_no_hub_leak: the hub's folder (pre-I1, as in F4), journal, memory and local settings are in none of the test
# hubs the gate builds (make_hub copies the tree the tests run in)
# (nor the owner's environment: the state dir, the AGENT_* overrides and Claude's config dir are not passed on, F5)
FN="$(brain nl)"; hello "$FN" '[ -z "${AGENT_STATE:-}${AGENT_OWNER_X:-}${CLAUDE_CONFIG_DIR:-}${CLAUDE_HOME:-}" ] ||
  { echo "the owner'"'"'s environment reached a test: $(env | grep -E "^(AGENT_|CLAUDE_)")"; exit 1; }
. ./helpers.sh; make_hub
for p in projects/a/STATE.md projects/a/.claude/settings.json journal/owner-notes.md memory/MEMORY.md; do
  [ -e "$HUB/$p" ] && { echo "a test hub holds the hub'"'"'s $p"; exit 1; }; done; echo ok'; release "$FN" 1.1.0
HN="$(hub hn)"; export AGENT_STATE="$TT/st-hn"
# (a pre-I1 folder with its own settings, as in F4; a journal page make_hub keeps; the hub's memory)
for p in projects/a/STATE.md projects/a/.claude/settings.json; do git -C "$HN" ls-files --error-unmatch "$p" >/dev/null 2>&1 ||
  fail "upd_gate_no_hub_leak: the hub does not track $p"; done
mkdir -p "$HN/journal"; echo "owner notes" > "$HN/journal/owner-notes.md"; echo "- fact" >> "$HN/memory/MEMORY.md"
owner_commit "$HN" "the hub's own"; RT="$TT/rt-hn"; mkdir -p "$RT"
out="$(AGENT_OWNER_X=1 CLAUDE_CONFIG_DIR="$TT/cc" CLAUDE_HOME="$TT/cc" TMPDIR="$RT" AGENT_TEMPLATE_REPO="$FN" at "$HN" y)"
echo "$out" | grep -q "rc=0" && [ -x "$HN/bin/hello" ] || fail "upd_gate_no_hub_leak: not applied: $(echo "$out" | tail -12)"
no_tmp "$RT" "upd_gate_no_hub_leak"
# upd_gate_still_red: a release's own failing test, and a bin/doctor failing on the updated hub, are each refused
FD="$(brain dr)"; hello "$FD"
printf '#!/bin/bash\necho "doctor:$( [ -d "$HUB/projects/a" ] && [ -x "$HUB/bin/hello" ] && echo updated-hub)" >> "$UPD_LOG"\necho "doctor: this hub is broken"; exit 1\n' > "$FD/bin/doctor"
release "$FD" 1.1.0
for c in "$FR:hello is broken" "$FD:doctor: this hub is broken"; do
  B="${c%%:*}"; why="${c#*:}"
  Hx="$(hub "r$RANDOM")"; export AGENT_STATE="$TT/st-$RANDOM"; h0="$(git -C "$Hx" rev-parse HEAD)"; : > "$UPD_LOG"
  out="$(AGENT_TEMPLATE_REPO="$B" at "$Hx" y)"
  echo "$out" | grep -q "rc=1" && echo "$out" | grep -q "The checks are red, so nothing was changed" && echo "$out" | grep -qF "$why" ||
    fail "upd_gate_still_red ($why): $(echo "$out" | tail -10)"
  clean_after "$Hx" "$h0" "upd_gate_still_red ($why)"; [ -e "$Hx/bin/hello" ] && fail "upd_gate_still_red ($why): applied"
  out="$(AGENT_TEMPLATE_REPO="$B" "$Hx/bin/update" --nightly 2>&1 </dev/null)"; rc=$?
  assert_eq "$rc" 3 "upd_gate_still_red ($why, nightly): $out"; clean_after "$Hx" "$h0" "upd_gate_still_red ($why, nightly)"
  grep -q "waits for your yes (a red check" "$Hx"/journal/*.md || fail "upd_gate_still_red ($why, nightly): no wait line"
done
grep -qx "doctor:updated-hub" "$UPD_LOG" || fail "upd_gate_still_red: bin/doctor did not run on the updated hub: $(cat "$UPD_LOG")"
# upd_gate_same_commit: the tests run at exactly the planned commit, even when the release tag moves after the plan
FK="$(brain k)"; hello "$FK" 'echo "ran:$(git -C .. rev-parse HEAD):$(git -C .. status --porcelain | wc -l | tr -d " ")" >> "$UPD_LOG"; echo ok'
release "$FK" 1.1.0; KC="$(git -C "$FK" rev-parse 'v1.1.0^{commit}')"
hello "$FK" 'echo ran:moved >> "$UPD_LOG"; exit 1'; git -C "$FK" add -A && git "${ID[@]}" -C "$FK" commit -qm moved && git -C "$FK" tag moved
HK="$(hub hk)"; export AGENT_STATE="$TT/st-hk"; RT="$TT/rt-hk"; mkdir -p "$RT"; : > "$UPD_LOG"
git -C "$HK" fetch -q "$FK" refs/tags/moved:refs/test/moved && MV="$(git -C "$HK" rev-parse refs/test/moved)" || fail "upd_gate_same_commit: fixture"
printf '#!/bin/bash\n"%s/bin/update"; echo "rc=$?"; touch "%s"\n' "$HK" "$TT/donek" > "$TT/runk.sh"
out="$({ n=0; until ls "$RT"/ade-update.*/p/plan.tsv >/dev/null 2>&1 || [ "$n" -gt 600 ]; do sleep 0.1; n=$((n + 1)); done
  git -C "$HK" update-ref refs/ade-template/v1.1.0 "$MV"; printf 'y\n'
  n=0; while [ ! -e "$TT/donek" ] && [ "$n" -lt 600 ]; do sleep 0.2; n=$((n + 1)); done; } |
  TMPDIR="$RT" AGENT_TEMPLATE_REPO="$FK" in_pty bash "$TT/runk.sh" 2>&1 | tr -d '\r')"
grep -q "ran:moved" "$UPD_LOG" && fail "upd_gate_same_commit: the moved tag's commit was tested"
grep -qx "ran:$KC:0" "$UPD_LOG" || fail "upd_gate_same_commit: not run in a clean checkout of $KC: $(cat "$UPD_LOG"; echo "$out" | tail -8)"
echo "$out" | grep -q "rc=0" || fail "upd_gate_same_commit: $(echo "$out" | tail -10)"
python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["commit"]==sys.argv[2]' "$HK/.ade/template.json" "$KC" ||
  fail "upd_gate_same_commit: not the planned commit recorded"
no_tmp "$RT" "upd_gate_same_commit"
# (Ctrl-C while a release test runs: the checkout and the worktree are removed, the hub as it was)
FI="$(brain i)"; hello "$FI" 'touch "$UPD_MARK"; sleep 30; echo ok'; release "$FI" 1.1.0
HI="$(hub hi)"; export AGENT_STATE="$TT/st-hi"; RT="$TT/rt-hi"; mkdir -p "$RT"; h0="$(git -C "$HI" rev-parse HEAD)"
# (tests/run.sh starts each test file as a background job, so SIGINT comes in ignored and no script can take it back:
# Ctrl-C at the terminal is given back its default before the run, as a person's terminal has it)
INT_DFL='import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execvp(sys.argv[1], sys.argv[1:])'
printf '#!/bin/bash\ntrap "echo interrupted" INT\n"%s/bin/update"; echo "rc=$?"; touch "%s"\n' "$HI" "$TT/donei" > "$TT/runi.sh"
out="$({ sleep 1; printf 'y\n'; n=0; until [ -e "$TT/mark" ] || [ "$n" -gt 3000 ]; do sleep 0.1; n=$((n + 1)); done; [ -e "$TT/mark" ] && printf '\003'
  # (a loaded machine can take over a minute to reach the release test: Ctrl-C only once it runs, never at the prompt)
  n=0; while [ ! -e "$TT/donei" ] && [ "$n" -lt 600 ]; do sleep 0.2; n=$((n + 1)); done; } |
  UPD_MARK="$TT/mark" TMPDIR="$RT" AGENT_TEMPLATE_REPO="$FI" in_pty python3 -c "$INT_DFL" bash "$TT/runi.sh" 2>&1 | tr -d '\r')"
[ -e "$TT/mark" ] || fail "upd_gate_same_commit (Ctrl-C): the test never ran: $(echo "$out" | tail -8)"
echo "$out" | grep -q "rc=130" || fail "upd_gate_same_commit (Ctrl-C): $(echo "$out" | tail -8)"
no_tmp "$RT" "upd_gate_same_commit (Ctrl-C)"; clean_after "$HI" "$h0" "upd_gate_same_commit (Ctrl-C)"
# upd_gate_tests_merged (owner, 2026-11-30: "Test merged files too"): the release's tests run on the files as the hub
# gets them. The owner renamed f to g in bin/hello2, the release calls f once more: the merge is clean, the script broken
FT2="$(brain tmerge)"; echo f >> "$FT2/bin/hello2"; release "$FT2" 1.1.0
HT="$(hub ht)"; export AGENT_STATE="$TT/st-ht"; RT="$TT/rt-ht"; mkdir -p "$RT"
perl -pi -e 's/^f\(\) \{/g() {/; s/^f$/g/' "$HT/bin/hello2"; owner_commit "$HT"; h0="$(git -C "$HT" rev-parse HEAD)"
bash "$HT/bin/hello2" >/dev/null 2>&1 || fail "upd_gate_tests_merged: the owner's bin/hello2 does not run"
out="$(TMPDIR="$RT" AGENT_TEMPLATE_REPO="$FT2" at "$HT" y)"
echo "$out" | grep -q "rc=1" && echo "$out" | grep -q "The checks are red, so nothing was changed" && echo "$out" | grep -qF "hello2 is broken" ||
  fail "upd_gate_tests_merged: a merge that breaks bin/hello2 was not refused: $(echo "$out" | tail -10)"
clean_after "$HT" "$h0" "upd_gate_tests_merged"; no_tmp "$RT" "upd_gate_tests_merged"
bash "$HT/bin/hello2" >/dev/null 2>&1 || fail "upd_gate_tests_merged: the hub's bin/hello2 was changed"
# upd_gate_root_settings_release: the hub's root .claude/settings.json (bin/init wrote its model there) is not laid
# over the release: the release's tests see the release's settings, which name no model, and the update applies
FT3="$(brain trs)"; echo f >> "$FT3/bin/hello2"; python3 - "$FT3/.claude/settings.json" <<'PY'
import json, sys; p = sys.argv[1]; d = json.load(open(p)); d["permissions"]["ask"].append("Bash(*bin/new-thing*)")
open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
cat > "$FT3/tests/test_hello2.sh" <<'SH'
python3 -c 'import json, sys; sys.exit("model" in json.load(open("../.claude/settings.json")))' ||
  { echo "a hub setting reached the release"; exit 1; }
echo ok
SH
release "$FT3" 1.1.0
HR="$(hub hrs)"; export AGENT_STATE="$TT/st-hrs"
grep -q '"model"' "$HR/.claude/settings.json" || fail "upd_gate_root_settings_release: the fixture hub's root settings name no model"
out="$(AGENT_TEMPLATE_REPO="$FT3" at "$HR" y)"
echo "$out" | grep -q "rc=0" && echo "$out" | grep -q "applied" ||
  fail "upd_gate_root_settings_release: the hub's root settings reached the release's tests: $(echo "$out" | tail -10)"
# (no temporary folder for a test: stopped before any test runs, never run with an empty TMPDIR, F7)
mkdir -p "$TT/nomk"; printf '#!/bin/bash\ncase "${@: -1}" in */tmp.XXXXXX) exit 1 ;; esac\nexec %s "$@"\n' "$(type -P mktemp)" > "$TT/nomk/mktemp"
chmod +x "$TT/nomk/mktemp"; HM7="$(hub hm7)"; export AGENT_STATE="$TT/st-hm7"; h0="$(git -C "$HM7" rev-parse HEAD)"; : > "$UPD_LOG"
out="$(PATH="$TT/nomk:$PATH" AGENT_TEMPLATE_REPO="$FA" at "$HM7" y)"
echo "$out" | grep -q "rc=1" && echo "$out" | grep -q "no temporary folder for the checks" ||
  fail "upd_gate_same_commit (no temporary folder): $(echo "$out" | tail -8)"
grep -q "^test_" "$UPD_LOG" && fail "upd_gate_same_commit (no temporary folder): a test ran: $(cat "$UPD_LOG")"
clean_after "$HM7" "$h0" "upd_gate_same_commit (no temporary folder)"
# upd_gate_listed: the contract, the changelog and the summary before the yes say where each half runs
# (template-only files, never an update's in a hub: in a hub's gate its copies are its own, so they are not read there)
CTX="$REPO/.ade/context/template-updates.md"
if ! in_a_hub && [ -f "$CTX" ]; then
  sed -n '/^## The gate/,/^## /p' "$CTX" > "$TT/gate.md"
  for s in "clean checkout" "the commit the plan came from" "merged" "bin/doctor" "updated hub" "never the hub's worktree"; do
    grep -qF -- "$s" "$TT/gate.md" || fail "upd_gate_listed: the contract's gate section lacks [$s]"; done
fi
# (the entry by its content, under whichever heading: a release renames ## Unreleased to its version)
if ! in_a_hub && [ -f "$REPO/CHANGELOG.md" ]; then
  awk '/^- /{e=/\(U3\)/} /^(#|$)/{e=0} e' "$REPO/CHANGELOG.md" > "$TT/u3.md"
  [ -s "$TT/u3.md" ] || fail "upd_gate_listed: no U3 entry in CHANGELOG"
  for s in "clean checkout" "merged"; do grep -qF -- "$s" "$TT/u3.md" || fail "upd_gate_listed: the CHANGELOG entry lacks [$s]"; done
fi
echo "$GOUT" | grep -qF "Checks: the release's tests in a clean checkout of its commit $(git -C "$FG" rev-parse --short=12 'v1.1.0^{commit}') with this hub's merged files; bin/doctor in this hub, updated." ||
  fail "upd_gate_listed: the summary does not say where the checks run: $(echo "$GOUT" | head -20)"
echo ok
