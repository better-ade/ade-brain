#!/bin/bash
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
bin/new projects/demo >/dev/null || fail "bin/new failed"
for f in projects/demo/CLAUDE.md projects/demo/ACCESS.md projects/demo/STATE.md projects/demo/memory/MEMORY.md \
         projects/demo/.claude/settings.json .claude/agents/demo.md; do [ -f "$f" ] || fail "missing $f"; done
assert_contains .claude/agents/demo.md "projects/demo/STATE.md" "the agent reads its STATE.md"
assert_contains projects/demo/STATE.md "## Live" "STATE sections"
echo "custom" > projects/demo/STATE.md
bin/new projects/demo | grep -q "kept projects/demo/STATE.md" || fail "did not report kept"
assert_eq "$(cat projects/demo/STATE.md)" "custom" "never overwrites"
# no AI attribution (.ade/rules.md "Commit as the user"): the hub root, a new folder, and a folder re-rendered by --settings
attr_off() { python3 -c 'import json,sys; a=json.load(open(sys.argv[1])).get("attribution",{}); sys.exit(0 if a.get("commit")=="" and a.get("pr")=="" else 1)' "$1"; }
attr_off .claude/settings.json || fail "the hub root settings do not turn attribution off"
attr_off projects/demo/.claude/settings.json || fail "a new folder's settings do not turn attribution off"
bin/new --settings projects/demo >/dev/null || fail "bin/new --settings failed"
attr_off projects/demo/.claude/settings.json || fail "bin/new --settings drops attribution off"
bin/new ops/backups >/dev/null && [ -f .claude/agents/ops-backups.md ] || fail "ops agent name"
bin/new projects/Bad_Name >/dev/null 2>&1; assert_eq "$?" "2" "bad name exits 2"
assert_contains projects/demo/CLAUDE.md "@memory/MEMORY.md" "new folder CLAUDE.md imports its memory"

# story BX10: the hub asks before an agent edits the browser extension's files or reaches its host or socket from Bash
# bx10_rules check|subjects <root|folder> <settings.json>: check: every BX10 rule, in the file's style, is in ask and
# none of their subjects is in allow or deny; subjects: prints the file's BX10 ask rules as tool|subject, style dropped
bx10_rules() { python3 - "$@" <<'PY'
import json, sys
what, style, f = sys.argv[1:4]
p = json.load(open(f))["permissions"]
HUB = ["bin/browser-extension-ids", "bin/browser-host", "bin/browser_host.py", "bin/browser_mcp.py"]
ANY = ["NativeMessagingHosts/**", "Local Extension Settings/**"]
BASH = ["bin/browser extension", "NativeMessagingHosts", "browser_mcp", "browser_host", "browser.sock", ".ade-run", "/tmp/ade-"]
WORDS = ["browser-extension-ids", "browser-host", "browser_host", "browser_mcp", "NativeMessagingHosts", "Local Extension Settings",
         "browser extension", "browser.sock", ".ade-run", "/tmp/ade-"]
def subject(rule):   # tool|subject for an Edit, Write or Bash rule on a BX10 word, else None
    if "(" not in rule or not rule.endswith(")") or not any(w in rule for w in WORDS): return None
    tool, arg = rule[:-1].split("(", 1)
    if tool == "Bash": return "Bash|" + arg.strip("*")
    if tool in ("Edit", "Write"):
        for pre in ("//**/", "/"):
            if arg.startswith(pre): return tool + "|" + arg[len(pre):]
        return tool + "|" + arg
    return None
want = ["Bash(*%s*)" % b for b in BASH]
for t in ("Edit", "Write"):
    want += ["%s(%s%s)" % (t, "/" if style == "root" else "//**/", h) for h in HUB] + ["%s(//**/%s)" % (t, a) for a in ANY]
if what == "check":
    ask = p.get("ask", [])
    miss = [r for r in want if ask.count(r) != 1]
    assert not miss, "not in ask once: %s" % miss
    wanted = {subject(r) for r in want}
    bad = [r for k in ("allow", "deny") for r in p.get(k, []) if r in want or subject(r) in wanted]
    assert not bad, "in allow or deny: %s" % bad
    hub_rules = [r for r in ask if subject(r) and subject(r).split("|", 1)[1] in HUB]
    own = [r for r in hub_rules if (r.split("(", 1)[1].startswith("/bin/") if style == "root" else r.split("(", 1)[1].startswith("//**/bin/"))]
    assert own == hub_rules, "a hub file's rule in another file's style: %s" % sorted(set(hub_rules) - set(own))
else:
    for s in sorted({subject(r) for r in p.get("ask", []) if subject(r)}): print(s)
PY
}
ask_rules_present() {   # BX10 AC1: both settings files (and a folder bin/new renders) hold every rule in ask, none in allow or deny
  bx10_rules check root .claude/settings.json || fail "ask_rules_present: .claude/settings.json"
  bx10_rules check folder templates/folder-settings.json || fail "ask_rules_present: templates/folder-settings.json"
  bx10_rules check folder projects/demo/.claude/settings.json || fail "ask_rules_present: a folder bin/new renders"
}
both_files_agree() {   # BX10 AC2: the same subjects (paths and Bash fragments) in both files, each in its own style
  local r f; r="$(bx10_rules subjects root .claude/settings.json)" || fail "both_files_agree: read .claude/settings.json"
  f="$(bx10_rules subjects folder templates/folder-settings.json)" || fail "both_files_agree: read templates/folder-settings.json"
  [ -n "$r" ] || fail "both_files_agree: no BX10 rule in either file"
  assert_eq "$r" "$f" "both_files_agree: the root and the folder template cover the same subjects"
}
ask_rules_present; both_files_agree

# story BX20: only a folder the person opted in (HUB_BROWSER_AUTO_<FOLDER>=1 in the committed hub.conf) allows the
# automation mode tool; the templates, other folders, the environment and .local/hub.conf never add it
auto_allows() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["permissions"].get("allow",[]).count("mcp__playwright__browser_auto"))' "$1"; }
auto_asks() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["permissions"]["ask"].count("mcp__playwright__browser_auto"))' "$1"; }
S=projects/demo/.claude/settings.json
[ "$(auto_allows "$S")" = 0 ] || fail "auto_off_by_default: a new folder"
[ "$(auto_asks "$S")" = 1 ] || fail "auto_off_asks: a new folder must ask (focus sessions run in auto mode)"
HUB_BROWSER_AUTO_PROJECTS_DEMO=1 bin/new --settings projects/demo >/dev/null || fail "auto_env_ignored: bin/new --settings failed"
[ "$(auto_allows "$S")" = 0 ] || fail "auto_env_ignored: the environment added it"
mkdir -p .local; [ -f .local/hub.conf ] && cp .local/hub.conf .local/hub.conf.keep
echo "HUB_BROWSER_AUTO_PROJECTS_DEMO=1" >> .local/hub.conf
bin/new --settings projects/demo >/dev/null || fail "auto_local_ignored: bin/new --settings failed"
[ "$(auto_allows "$S")" = 0 ] || fail "auto_local_ignored: .local/hub.conf added it"
if [ -f .local/hub.conf.keep ]; then mv .local/hub.conf.keep .local/hub.conf; else rm .local/hub.conf; fi
[ -f hub.conf ] && cp hub.conf hub.conf.keep
echo "HUB_BROWSER_AUTO_PROJECTS_DEMO=1" >> hub.conf
bin/new --settings projects/demo >/dev/null || fail "auto_opted_in: bin/new --settings failed"
[ "$(auto_allows "$S")" = 1 ] || fail "auto_opted_in: the opted-in folder"
[ "$(auto_asks "$S")" = 0 ] || fail "auto_opted_in: an ask rule would still win over the allow"
bin/new projects/demo >/dev/null || fail "auto_opted_in: bin/new on the folder failed"
[ "$(auto_allows "$S")" = 1 ] || fail "auto_opted_in: added once"
bin/new projects/other >/dev/null || fail "auto_per_folder: bin/new failed"
[ "$(auto_allows projects/other/.claude/settings.json)" = 0 ] || fail "auto_per_folder: another folder has it"
[ "$(auto_allows templates/folder-settings.json)" = 0 ] || fail "auto_off_by_default: the shared template"
if [ -f hub.conf.keep ]; then mv hub.conf.keep hub.conf; else rm hub.conf; fi
bin/new --settings projects/demo >/dev/null || fail "auto_opted_out: bin/new --settings failed"
[ "$(auto_allows "$S")" = 0 ] || fail "auto_opted_out: still allowed"
[ "$(auto_asks "$S")" = 1 ] || fail "auto_opted_out: does not ask again"
# the opt-in line, the settings files that hold the allow, and the browser's own copy of the popup switch
for f in templates/folder-settings.json .claude/settings.json "$S"; do
  h='Edit(//**/hub.conf)'; [ "$f" != .claude/settings.json ] || h='Edit(/hub.conf)'   # the root's own spelling
  for r in "$h" 'Bash(*hub.conf*)' 'Edit(//**/.claude/settings.json)' 'Write(//**/.claude/settings.json)' \
    'Edit(//**/.claude/settings.local.json)' 'Write(//**/.claude/settings.local.json)' 'Bash(*.claude*settings*)' 'Bash(*Local*Extension*Settings*)'; do
    python3 -I -c 'import json,sys; sys.exit(sys.argv[2] not in json.load(open(sys.argv[1]))["permissions"]["ask"])' "$f" "$r" || fail "auto_switch_guarded: $f lacks $r"
  done
done

# story P1: --repo fills the folder's Code table from the repo itself; the checkout is only read
P="$(mktemp -d)"; export AGENT_STATE="$P/state"
printf '%s\n' "HUB_NAME=p1-hub" "HUB_OWNER='Sam Lee'" "HUB_REPOS=acme/infra" > hub.conf
gitc() { git -C "$1" -c user.name=t -c user.email=t@t "${@:2}"; }
mkrepo() { git init -q -b "$2" "$1" && echo x > "$1/README" && gitc "$1" add -A && gitc "$1" commit -qm init; }
origin_head() { git -C "$1" update-ref "refs/remotes/origin/$2" HEAD && git -C "$1" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/origin/$2"; }
# code_row <ACCESS.md> <repo> [<checkout>]: the Code table row(s) for that repo cell (and checkout cell, when given)
code_row() { awk -F'|' -v r=" $2 " -v k=" ${3:-} " -v n="$#" '/^## Code/{c=1; next} /^## /{c=0} c && $2 == r && (n < 3 || $3 == k)' "$1"; }
snap() { git -C "$1" status --porcelain; (cd "$1" && find . | sort); }
mkrepo "$P/api" feature; git -C "$P/api" remote add origin git@github.com:acme/api.git; origin_head "$P/api" master
mkrepo "$P/web" feature; git -C "$P/web" remote add origin https://github.com/acme/web.git; origin_head "$P/web" trunk
mkrepo "$P/tool" dev
mkrepo "$P/ci" main; mkdir -p "$P/ci/.github/workflows"; echo "on: push" > "$P/ci/.github/workflows/ci.yml"
mkrepo "$P/cy" main; mkdir -p "$P/cy/.github/workflows"; echo "on: push" > "$P/cy/.github/workflows/build.yaml"
API_BEFORE="$(snap "$P/api")"; WEB_BEFORE="$(snap "$P/web")"
# AC1: a GitHub origin (ssh and https): owner/name, the absolute checkout, origin/HEAD's branch (not the current one)
out=$(bin/new projects/shop --repo "$P/api" --repo "$P/web") || fail "bin/new --repo with local checkouts"
A=projects/shop/ACCESS.md
assert_eq "$(code_row "$A" acme/api)" "| acme/api | $P/api | master | Sam Lee | (fill in) |" "ssh origin, master default"
assert_eq "$(code_row "$A" acme/web)" "| acme/web | $P/web | trunk | Sam Lee | (fill in) |" "https origin"
(cd "$P" && "$HUB/bin/new" projects/rel --repo ./ci >/dev/null) || fail "a relative checkout"
assert_eq "$(code_row projects/rel/ACCESS.md "(no remote)")" "| (no remote) | $P/ci | main | Sam Lee | GitHub Actions |" "a relative checkout made absolute"
# AC7: each new owner/name joins HUB_REPOS once, with one line saying to commit hub.conf
assert_eq "$(. ./hub.conf; echo "$HUB_REPOS")" "acme/infra acme/api acme/web" "HUB_REPOS gains the new repos"
assert_eq "$(printf '%s\n' "$out" | grep -c 'hub.conf')" "1" "one line names hub.conf"
printf '%s\n' "$out" | grep 'hub.conf' | grep -qi commit || fail "the line says to commit hub.conf: $out"
assert_contains hub.conf "HUB_NAME=p1-hub" "hub.conf keeps its other lines"
out=$(bin/new projects/other --repo acme/api) || fail "the same repo in a second folder"
assert_eq "$(. ./hub.conf; echo "$HUB_REPOS")" "acme/infra acme/api acme/web" "no duplicate in HUB_REPOS"
printf '%s\n' "$out" | grep -q 'hub.conf' && fail "no hub.conf line when nothing was added"
# AC4: owner/name alone: an empty checkout (bin/work clones it); owner/name=~/x is stored as ~/x (story I1: no machine path)
assert_eq "$(code_row projects/other/ACCESS.md acme/api)" "| acme/api |  | main | Sam Lee | (fill in) |" "owner/name alone"
mkdir -p "$P/h/x"; HOME="$P/h" bin/new projects/home --repo 'acme/home=~/x' >/dev/null || fail "owner/name=~/x"
assert_eq "$(code_row projects/home/ACCESS.md acme/home)" "| acme/home | ~/x | main | Sam Lee | (fill in) |" "stored under ~"
# AC5: an existing folder gains the row and keeps every other file byte for byte
echo "my notes" > projects/shop/notes.md; echo "custom" > projects/shop/STATE.md
sums() { (cd projects/shop && find . -type f ! -name ACCESS.md -exec shasum {} \; | sort); }
S_BEFORE="$(sums)"; cp "$A" "$P/access.before"
# AC2: no remote: (no remote) and the absolute checkout (as ade project add writes it), its current branch, (fill in) CI
bin/new projects/shop --repo "$P/tool" >/dev/null || fail "--repo on an existing folder"
assert_eq "$(code_row "$A" "(no remote)")" "| (no remote) | $P/tool | dev | Sam Lee | (fill in) |" "no remote"
assert_eq "$(sums)" "$S_BEFORE" "every other file kept byte for byte"
assert_eq "$(grep -vxF "| (no remote) | $P/tool | dev | Sam Lee | (fill in) |" "$A")" "$(cat "$P/access.before")" "ACCESS.md only gains the row"
awk '/^## Code/{c=1; next} /^## /{c=0} c' "$A" | grep -qF "| (no remote) | $P/tool |" || fail "the row is inside the Code table"
assert_eq "$(. ./hub.conf; echo "$HUB_REPOS")" "acme/infra acme/api acme/web acme/home" "(no remote) never joins HUB_REPOS"
# AC3: .github/workflows/*.yml or *.yaml: GitHub Actions. cy has no remote either: a second (no remote) row in the
# same folder is not a duplicate, since (no remote) rows are told apart by their checkout
bin/new projects/shop --repo "$P/cy" >/dev/null || fail "a second no-remote checkout refused as a duplicate"
assert_eq "$(code_row "$A" "(no remote)" "$P/cy")" "| (no remote) | $P/cy | main | Sam Lee | GitHub Actions |" "a .yaml workflow"
assert_eq "$(code_row "$A" "(no remote)" | wc -l | tr -d ' ')" "2" "two (no remote) rows, one per checkout"
assert_eq "$(. ./hub.conf; echo "$HUB_REPOS")" "acme/infra acme/api acme/web acme/home" "HUB_REPOS still without (no remote)"
mkrepo "$P/n1" main; mkrepo "$P/n2" main
bin/new projects/pair --repo "$P/n1" --repo "$P/n2" >/dev/null || fail "two no-remote checkouts in one call"
assert_eq "$(code_row projects/pair/ACCESS.md "(no remote)" | wc -l | tr -d ' ')" "2" "both no-remote rows written in one call"
# AC5: refusals (exit 2, a message, nothing written): a repo already in the table, a checkout that is not a directory
cp "$A" "$P/access.before"
for r in "$P/api" acme/api "acme/api=$P/web" "$P/tool" "$P/cy"; do
  err=$(bin/new projects/shop --repo "$r" 2>&1 >/dev/null); assert_eq "$?" "2" "a repo already in the table ($r)"
  [ -n "$err" ] || fail "the refusal says why ($r)"; done
# a (no remote) row as ade project add writes it: the checkout under ~, appended after the table; the same checkout again is refused
mkrepo "$P/h/lc" main; printf '| (no remote) | ~/lc | main | (owner) | none found |\n' >> "$A"; cp "$A" "$P/access.before"
err=$(HOME="$P/h" bin/new projects/shop --repo "$P/h/lc" 2>&1 >/dev/null); assert_eq "$?" "2" "a (no remote) checkout already in the file under ~"
[ -n "$err" ] || fail "the refusal says why ($P/h/lc)"
for r in "$P/nope" "acme/nope=$P/nope" "$P/ci/README"; do
  err=$(bin/new projects/shop --repo "$r" 2>&1 >/dev/null); assert_eq "$?" "2" "a checkout that is not a directory ($r)"
  [ -n "$err" ] || fail "the refusal says why ($r)"; done
assert_eq "$(cat "$A")" "$(cat "$P/access.before")" "a refusal writes nothing"
bin/new projects/fresh --repo "$P/nope" >/dev/null 2>&1; assert_eq "$?" "2" "refused before the folder is made"
[ -e projects/fresh ] && fail "a refused --repo made the folder"
bin/new projects/twice --repo "$P/tool" --repo "$P/tool" >/dev/null 2>&1; assert_eq "$?" "2" "the same repo twice in one call"
bin/new projects/x --repo >/dev/null 2>&1; assert_eq "$?" "2" "--repo needs a value"
# AC6: the checkouts are only read
assert_eq "$(snap "$P/api")" "$API_BEFORE" "the api checkout unchanged"
assert_eq "$(snap "$P/web")" "$WEB_BEFORE" "the web checkout unchanged"
# story BX7: a new folder on the person's own browser is born with the navigate rules
echo 'HUB_BROWSER_REAL_PROJECTS_OWN=chrome' >> hub.conf
bin/new projects/own >/dev/null || fail "bin/new with the switch"
assert_contains projects/own/.claude/settings.json '"mcp__playwright__browser_navigate"' "born asking"
(unset DISPLAY WAYLAND_DISPLAY; AGENT_PLATFORM=linux AGENT_PLATFORM_TEST=1 bin/browser mcp projects/own >/dev/null 2>&1); assert_eq "$?" 1 "no screen"

rm -f hub.conf
echo ok
