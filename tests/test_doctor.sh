#!/bin/bash
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
out=$(PATH=/usr/bin:/bin AGENT_REMOTE_KEY=/nonexistent DOCTOR_OFFLINE=1 bin/doctor); rc=$?
assert_eq "$rc" "0" "doctor always exits 0"
echo "$out" | grep -qE "^MISSING +gitleaks" || fail "missing gitleaks reported"
echo "$out" | grep -qE "^MISSING +remote ssh key +/nonexistent" || fail "missing ssh key reported"
out=$(PATH=/usr/bin:/bin DOCTOR_OFFLINE=1 bin/doctor); echo "$out" | grep -q "remote ssh key" && fail "no key configured, nothing to report"
echo "$out" | grep -qE "^MISSING +brain index +none yet" || fail "no index reported"
bin/brain index >/dev/null 2>&1; out=$(DOCTOR_OFFLINE=1 bin/doctor); echo "$out" | grep -qE "^OK +brain index" || fail "fresh index OK"
echo "- new" >> memory/MEMORY.md; out=$(DOCTOR_OFFLINE=1 bin/doctor); echo "$out" | grep -qE "^MISSING +brain index +1 file" || fail "stale index reported"
# a folder made before a hook was added to the template: doctor warns; bin/new --settings re-renders only that file
bin/new projects/old >/dev/null 2>&1; S=projects/old/.claude/settings.json
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); del d["hooks"]["PostToolUse"]; json.dump(d, open(sys.argv[1],"w"))' "$S"
echo "keep me" > projects/old/STATE.md
# checkouts: a Code row with a path is OK when the folder is a git checkout, MISSING (with the command that clones it) when not;
# a row with no path (checkout owned elsewhere) and a repo with no row are not reported
CO="$(mktemp -d)/real-code"; mkdir -p "$CO" && git -C "$CO" init -q
awk '{print} /^\|---/ && !d {print "| real-code | " co " | main | Owner | none |"; print "| lost-code | /nonexistent/lost-code | main | Owner | none |"; print "| owned-code |  | main | Owner | checkout owned by projects/x |"; d=1}' co="$CO" projects/old/ACCESS.md > a.tmp && mv a.tmp projects/old/ACCESS.md
out=$(DOCTOR_OFFLINE=1 bin/doctor)
echo "$out" | grep -qE "^OK +checkout +real-code" || fail "an existing checkout is OK: [$out]"
echo "$out" | grep -qE "^MISSING +checkout +lost-code.*bin/work projects/old lost-code" || fail "a missing checkout names the command that clones it"
echo "$out" | grep -q "owned-code" && fail "a row owned elsewhere is not reported"
out=$(DOCTOR_OFFLINE=1 bin/doctor); echo "$out" | grep -qE "^WARN +settings projects/old +.*PostToolUse.*bin/new --settings projects/old" || fail "no warning for old settings: [$out]"
echo "$out" | grep -qE "settings projects/[^o]" && fail "a current folder warned"
bin/new --settings projects/old >/dev/null || fail "bin/new --settings failed"
[ -f "$S.bak" ] && ! grep -q PostToolUse "$S.bak" || fail "no .bak copy of the old settings"
grep -q '"PostToolUse"' "$S" && grep -q "bin/inbox projects/old" "$S" || fail "settings not re-rendered: $(cat "$S")"
assert_eq "$(cat projects/old/STATE.md)" "keep me" "--settings touches only the settings files"
DOCTOR_OFFLINE=1 bin/doctor | grep -q "settings projects/old" && fail "still warned after the re-render"
# story I1: a settings.json that names a hub path (a folder from before I1) is flagged for bin/setup, which fixes it
sed -i.x "s#\"\\\\\"\$CLAUDE_PROJECT_DIR\\\\\"/../../bin/inbox#\"\\\\\"$HUB\\\\\"/bin/inbox#" "$S"; rm -f "$S.x"
grep -qF "\\\"$HUB\\\"/bin/inbox" "$S" || fail "test setup: no hub path in $S"
out=$(DOCTOR_OFFLINE=1 bin/doctor); echo "$out" | grep -qE "^WARN +settings projects/old +.*names a hub path.*bin/setup" || fail "no warning for a hub path: [$out]"
bin/setup >/dev/null 2>&1; DOCTOR_OFFLINE=1 bin/doctor | grep -q "settings projects/old" && fail "still flagged after bin/setup"
# no local settings at all (a fresh clone before bin/setup): MISSING, and bin/setup writes them
L=projects/old/.claude/settings.local.json
rm "$L"; out=$(DOCTOR_OFFLINE=1 bin/doctor); echo "$out" | grep -qE "^MISSING +settings projects/old .*bin/setup" || fail "no MISSING for absent local settings: [$out]"
bin/setup >/dev/null 2>&1; DOCTOR_OFFLINE=1 bin/doctor | grep -q "settings projects/old" && fail "still flagged after bin/setup"
bin/new --settings projects/none >/dev/null 2>&1; assert_eq "$?" "2" "--settings on a missing folder exits 2"
# story V4: Docker is recommended, never needed. OK when `docker info` works; WARN (never MISSING) with this platform's
# install line, the group command, or how to start the engine; the exit code stays 0. A PATH of the system tools without
# any real docker, colima or brew (a Linux runner has /usr/bin/docker); the fakes log every call, so nothing is installed.
D="$(mktemp -d)"; mkdir -p "$D/sys" "$D/fake"
for f in /usr/bin/* /bin/*; do n="${f##*/}"; case "$n" in docker|docker-compose|colima|brew) continue ;; esac; [ -e "$D/sys/$n" ] || ln -s "$f" "$D/sys/$n"; done
for c in brew colima apt-get; do printf '#!/bin/bash\necho "%s $*" >> "%s/calls"\n' "$c" "$D" > "$D/fake/$c"; chmod +x "$D/fake/$c"; done
docker_fake() {   # <ok|denied|stopped|hung>: what `docker info` does (hung: exits 124, as timeout does when it kills it)
  printf '#!/bin/bash\necho "docker $*" >> "%s/calls"\ncase "$1" in --version) echo "Docker version 27.3.1, build ce12230" ;;\n  info) case %s in ok) echo "Server Version: 27.3.1" ;;\n    hung) exit 124 ;;\n    denied) echo "permission denied while trying to connect to the Docker daemon socket at unix:///var/run/docker.sock" >&2; exit 1 ;;\n    *) echo "Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?" >&2; exit 1 ;; esac ;; esac\n' "$D" "$1" > "$D/fake/docker"; chmod +x "$D/fake/docker"; }
doc() { out=$(PATH="$D/fake:$D/sys" AGENT_PLATFORM="$1" DOCTOR_OFFLINE=1 bin/doctor 2>&1); rc=$?; dl="$(echo "$out" | grep -E '^[A-Z]+ +docker ')"; }
for p in macos linux; do
  rm -f "$D/fake/docker"; doc "$p"; assert_eq "$rc" 0 "doctor exits 0 without docker ($p)"
  # AC4: the Homebrew step names colima docker docker-compose (macOS); nothing is installed when docker works (below)
  if [ "$p" = macos ]; then il="brew install colima docker docker-compose"; else il="sudo apt-get install docker.io docker-compose-v2"; fi
  echo "$dl" | grep -qE "^WARN +docker .*not installed.*$il" || fail "docker missing on $p: WARN with the install line: [$dl]"
  echo "$out" | grep -qE '^MISSING +docker ' && fail "docker is never MISSING ($p)"
  docker_fake ok; doc "$p"; assert_eq "$rc" 0 "doctor exits 0 with docker ($p)"
  echo "$dl" | grep -qE '^OK +docker +Docker version 27.3.1' || fail "docker info works on $p: OK with the version: [$dl]"
  echo "$dl" | grep -q 'install' && fail "nothing to install when docker works ($p): [$dl]"   # AC4
  docker_fake denied; doc "$p"; assert_eq "$rc" 0 "doctor exits 0 when the daemon refuses this user ($p)"
  echo "$dl" | grep -qE "^WARN +docker .*refuses" || fail "the daemon refuses this user on $p: WARN: [$dl]"
  if [ "$p" = linux ]; then echo "$dl" | grep -qF "sudo usermod -aG docker $(printf %q "$(id -un)")" || fail "the group command on linux: [$dl]"
  else echo "$dl" | grep -q usermod && fail "no usermod on macOS: [$dl]"; fi
  docker_fake stopped; doc "$p"; assert_eq "$rc" 0 "doctor exits 0 when the engine is not running ($p)"
  if [ "$p" = macos ]; then st="colima start"; else st="sudo systemctl enable --now docker"; fi
  echo "$dl" | grep -qE "^WARN +docker .*not running.*$st" || fail "the engine is not running on $p: WARN with how to start it: [$dl]"
  docker_fake hung; doc "$p"; assert_eq "$rc" 0 "doctor exits 0 when docker info hangs ($p)"
  echo "$dl" | grep -qE "^WARN +docker .*did not answer in 15 s" || fail "a hung engine on $p: [$dl]"
  echo "$dl" | grep -q 'not running' && fail "a hung engine is not called stopped ($p): [$dl]"
done
grep -qE '^(brew|colima|apt-get) ' "$D/calls" 2>/dev/null && fail "doctor installed or started something: $(cat "$D/calls")"   # AC4
grep -qvE '^docker (--version|info)$' "$D/calls" && fail "doctor only asks docker --version and info: $(cat "$D/calls")"
rm -rf "$D"
# story HS3a-2 (hs3a2_auto_off): with auto sync off, linked hubs are not refreshed; doctor says so, only when there is a link
cd "$HUB" || exit 1; rm -f hub.conf
out=$(DOCTOR_OFFLINE=1 bin/doctor); echo "$out" | grep -q 'linked hubs' && fail "a linked-hubs row with no link: [$out]"
mkdir -p hubs/ana; printf 'repo: https://h.invalid/x\n' > hubs/ana/LINK.md
out=$(DOCTOR_OFFLINE=1 bin/doctor); echo "$out" | grep -q 'linked hubs' && fail "a linked-hubs row with auto sync on: [$out]"
echo HUB_AUTO_SYNC=0 > hub.conf
out=$(DOCTOR_OFFLINE=1 bin/doctor); assert_eq "$?" 0 "doctor exits 0 with auto sync off"
echo "$out" | grep -qE '^WARN +linked hubs +links are not refreshed: auto sync is off .*bin/link --refresh' || fail "auto sync off: [$out]"
rm -rf hubs hub.conf
# story BX10 AC3 (doctor_warns_on_changed_files): the pinned extension id and the three host files against the last
# commit. A change nobody committed is a WARN naming the files (never MISSING, exit 0); clean, no commit yet, or no git: no row
doctor_warns_on_changed_files() {
  local B="bin/browser-extension-ids bin/browser-host bin/browser_host.py bin/browser_mcp.py" f bl out rc
  bx() { out=$(PATH=/usr/bin:/bin DOCTOR_OFFLINE=1 bin/doctor 2>&1); rc=$?; assert_eq "$rc" 0 "doctor_warns_on_changed_files: exit 0 ($1)"
    bl="$(echo "$out" | grep -E '^[A-Z]+ +browser extension ')"; }
  warns() { echo "$bl" | grep -qE '^WARN +browser extension +the browser extension files changed since the last commit: ' || fail "doctor_warns_on_changed_files: no WARN ($1): [$out]"
    local n; for n in "${@:2}"; do echo " ${bl##*: } " | grep -qF " $n " || fail "doctor_warns_on_changed_files: $n not named ($1): [$bl]"; done; }
  names() { echo "$bl" | grep -oE 'bin/browser[-_a-z.]*' | LC_ALL=C sort | tr '\n' ' '; }
  for f in $B; do [ -f "$f" ] || fail "doctor_warns_on_changed_files: test setup: no $f in the hub"; done
  # the fixture hub already has a commit, so "no commit yet" is set up with a fresh repo in its place
  mv .git "$TMPDIR/hub.git" && git init -q
  bx "no commit yet"; assert_eq "$bl" "" "doctor_warns_on_changed_files: no commit to compare with, no row"
  mv .git "$TMPDIR/empty.git" && mv "$TMPDIR/hub.git" .git
  git add -- $B && git commit -qm "browser files" -- $B || fail "doctor_warns_on_changed_files: commit the browser files"
  bx clean; assert_eq "$bl" "" "doctor_warns_on_changed_files: clean, no row"
  echo "# changed" >> bin/browser-extension-ids; bx "the id file edited"; warns "the id file edited" bin/browser-extension-ids
  assert_eq "$(names)" "bin/browser-extension-ids " "doctor_warns_on_changed_files: only the edited file is named"
  git add bin/browser-extension-ids; bx "staged, not committed"; warns "staged, not committed" bin/browser-extension-ids
  git reset -q -- bin/browser-extension-ids && git checkout -q -- bin/browser-extension-ids; bx restored; assert_eq "$bl" "" "doctor_warns_on_changed_files: restored, no row"
  for f in bin/browser-host bin/browser_host.py bin/browser_mcp.py; do echo "# changed" >> "$f"; done
  bx "the host files edited"; warns "the host files edited" bin/browser-host bin/browser_host.py bin/browser_mcp.py
  assert_eq "$(names)" "bin/browser-host bin/browser_host.py bin/browser_mcp.py " "doctor_warns_on_changed_files: the three host files, not the id file"
  git checkout -q -- $B; bx restored; assert_eq "$bl" "" "doctor_warns_on_changed_files: restored, no row"
  rm bin/browser_mcp.py; bx "a host file removed"; warns "a host file removed" bin/browser_mcp.py; git checkout -q -- bin/browser_mcp.py
  # a link to the same bytes is still a change: what it points at can change later
  mv bin/browser-host "$TMPDIR/host.real" && ln -s "$TMPDIR/host.real" bin/browser-host; bx "a link in place of the host"
  warns "a link in place of the host" bin/browser-host; rm bin/browser-host; git checkout -q -- bin/browser-host
  bx restored; assert_eq "$bl" "" "doctor_warns_on_changed_files: restored, no row"
  # a file never committed: absent too, nothing to say; present, it is new since the last commit
  git rm -q --cached bin/browser_mcp.py && git commit -qm "no mcp" && mv bin/browser_mcp.py "$TMPDIR/mcp.keep"
  bx "not committed, not there"; assert_eq "$bl" "" "doctor_warns_on_changed_files: a file in neither, no row"
  mv "$TMPDIR/mcp.keep" bin/browser_mcp.py; bx "there, never committed"; warns "there, never committed" bin/browser_mcp.py
  mv .git "$TMPDIR/hub.git"; bx "not a git repo"; assert_eq "$bl" "" "doctor_warns_on_changed_files: not a git repo, no row"
  mv "$TMPDIR/hub.git" .git
}
doctor_warns_on_changed_files
# story BX7 doctor_names_real_browser
doctor_names_real_browser() {
  local EH; EH="$(mktemp -d)"; mkdir -p "$EH/.config/google-chrome"; bin/new projects/own >/dev/null 2>&1
  row() { HOME="$EH" XDG_CONFIG_HOME="$EH/.config" AGENT_PLATFORM=linux AGENT_PLATFORM_TEST=1 DISPLAY="${1-:0}" WAYLAND_DISPLAY= DOCTOR_OFFLINE=1 bin/doctor | grep -E '^[A-Z]+ +own browser '; }
  assert_eq "$(row)" "" "no switch, no row"
  echo 'HUB_BROWSER_REAL_PROJECTS_OWN=chrome' >> hub.conf
  row | grep -q '^WARN.*projects/own: chrome.*no host manifest.*bin/new --settings projects/own' || fail "warns: $(row)"
  HOME="$EH" XDG_CONFIG_HOME="$EH/.config" python3 -I bin/browser_host.py --extension install --platform linux >/dev/null || fail "install"
  bin/new --settings projects/own >/dev/null
  row | grep -qE '^OK +own browser +projects/own: chrome$' || fail "OK: $(row)"
  row "" | grep -q 'no screen' || fail "no screen"
  cp bin/browser-extension-ids "$EH/ids"; echo bad >> bin/browser-extension-ids; row | grep -q 'malformed' || fail "bad ids"; cp "$EH/ids" bin/browser-extension-ids
  sed -i.b "s|\"path\": *\"[^\"]*\"|\"path\": \"/elsewhere/bin/browser-host\"|" "$EH/.config/google-chrome/NativeMessagingHosts/dev.ade.browser.json"
  row | grep -q 'no host manifest for this hub' || fail "another hub"; rm -rf "$EH"
}
doctor_names_real_browser

# story BX20: settings that allow browser_auto without the person's hub.conf line are reported, and so is a folder
# from before the ask rule
doctor_names_automation_allow() {
  local S=projects/auto/.claude/settings.json L=projects/auto/.claude/settings.local.json
  row() { DOCTOR_OFFLINE=1 bin/doctor | grep -E "projects/auto" | grep -E "browser_auto"; }
  bin/new projects/auto >/dev/null 2>&1; bin/setup >/dev/null 2>&1
  row && fail "a new folder warned"
  cp hub.conf hub.conf.keep 2>/dev/null; echo 'HUB_BROWSER_AUTO_PROJECTS_AUTO=1' >> hub.conf
  bin/new --settings projects/auto >/dev/null || fail "opt in failed"
  row && fail "an opted-in folder warned"
  if [ -f hub.conf.keep ]; then mv hub.conf.keep hub.conf; else rm hub.conf; fi
  row | grep -q '^WARN.*still allow.*bin/new --settings projects/auto' || fail "opted out, still allowed: [$(row)]"
  bin/new --settings projects/auto >/dev/null || fail "opt out failed"
  row && fail "still warned after --settings"
  printf '%s\n' '{"permissions":{"allow":["mcp__playwright__browser_auto"]}}' > "$L.tmp"
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d.update(json.load(open(sys.argv[2]))); json.dump(d, open(sys.argv[1],"w"))' "$L" "$L.tmp"; rm "$L.tmp"
  row | grep -q '^WARN.*settings.local.json still allows' || fail "allowed in settings.local.json: [$(row)]"
  bin/setup >/dev/null 2>&1
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["permissions"]["ask"].remove("mcp__playwright__browser_auto"); json.dump(d, open(sys.argv[1],"w"))' "$S"
  DOCTOR_OFFLINE=1 bin/doctor | grep -qE "^WARN +settings projects/auto +.*mcp__playwright__browser_auto.*bin/new --settings" || fail "no warning for a missing ask"
}
doctor_names_automation_allow

echo ok
