#!/bin/bash
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"; git config core.hooksPath .githooks; git add -A >/dev/null 2>&1; git commit -q --no-verify -m base >/dev/null 2>&1
echo "x" >> memory/MEMORY.md; mkdir -p repos/y && echo c > repos/y/z.py
bin/sync | grep -q "memory/MEMORY.md" || fail "review lists the change"
[ -z "$(git diff --cached --name-only)" ] || fail "review mode left things staged"
bin/sync --yes >/dev/null || fail "sync --yes failed"
git log -1 --name-only --pretty=format: | grep -q "^repos/" && fail "repos/ committed"
git log -1 --pretty=%s | grep -q "^sync " || fail "commit message"
# review mode lists untracked paths under .claude/ so they are not swept in unseen
mkdir -p .claude/skills/zz && echo s > .claude/skills/zz/SKILL.md; echo q >> memory/MEMORY.md
out=$(bin/sync); echo "$out" | tail -1 | grep -q "untracked under .claude/.*skills/zz" || fail "review does not note untracked .claude paths"
bin/sync --yes >/dev/null || fail "sync --yes failed"
# files staged by someone else outside the hub paths: never committed, never unstaged
echo "y" >> memory/MEMORY.md; echo s > scratch.txt; echo more >> other.txt; git add scratch.txt other.txt
bin/sync | grep -q "memory/MEMORY.md" || fail "review lists the pending hub change while others are staged"
git diff --cached --name-only | grep -qx scratch.txt || fail "review altered the index"
bin/sync --yes >/dev/null || fail "sync --yes with other staged files failed"
git show --name-only --pretty=format: HEAD | grep -qx memory/MEMORY.md || fail "hub change not committed"
git show --name-only --pretty=format: HEAD | grep -qE "^(scratch|other)\.txt$" && fail "non-hub staged file committed"
git diff --cached --name-only | grep -qx scratch.txt || fail "scratch.txt lost its staging"
git diff --cached --name-only | grep -qx other.txt || fail "other.txt lost its staging"
# a user's local Claude settings stay on this Mac (the hub's own .gitignore, not this Mac's global one)
git config core.excludesFile /dev/null
echo '{"permissions":{}}' > .claude/settings.local.json; echo w >> memory/MEMORY.md
bin/sync --yes >/dev/null 2>&1
git ls-files --error-unmatch .claude/settings.local.json >/dev/null 2>&1 && fail "settings.local.json committed"
# agents' worktrees under .claude/ (whole copies of the hub) and rendered BMAD workflows are never synced
mkdir -p .claude/worktrees/w1/bin _bmad/render/x; echo copy > .claude/worktrees/w1/bin/work; echo r > _bmad/render/x/workflow.md
echo v >> memory/MEMORY.md; bin/sync --yes >/dev/null 2>&1
git ls-files | grep -q '^\.claude/worktrees/' && fail "a worktree under .claude/worktrees was committed"
git ls-files | grep -q '^_bmad/render/' && fail "_bmad/render was committed"
bin/sync 2>/dev/null | grep -q 'worktrees' && fail "the review lists .claude/worktrees as something --yes would include"
# unreachable remote: the commit stays, the failure is reported with exit 1
echo "z" >> memory/MEMORY.md; git remote add origin /nonexistent; git config push.default current
out=$(bin/sync --yes 2>&1); rc=$?
[ "$rc" = 1 ] || fail "unreachable remote: want exit 1, got $rc"
echo "$out" | grep -q "push failed" || fail "push failure not reported"
echo "$out" | grep -q "does not appear to be a git repository" || fail "push did not fail on the unreachable remote"
echo "$out" | grep -q "synced:" && fail "reported synced after a failed push"
git log -1 --pretty=%s | grep -q "^sync " || fail "commit missing after push failure"
# --auto: unattended sync for the 30-minute job and focus session ends
S="$(mktemp -d)"; printf '#!/bin/bash\n[ "$1" = detect ] && exit ${DETECT_RC:-0}\nexit 0\n' > "$S/gitleaks"; chmod +x "$S/gitleaks"; P0="$PATH"; export PATH="$S:/usr/bin:/bin"
B="$(mktemp -d)/hub.git"; git init -q --bare "$B"; git remote set-url origin "$B"; git push -q -u origin HEAD 2>/dev/null || fail "seed push"
L="$AGENT_SYNC_LOG"; K="$AGENT_SYNC_LOCK"
echo a1 >> memory/MEMORY.md; bin/sync --auto; assert_eq "$?" "0" "auto sync exit 0"
assert_eq "$(git rev-parse HEAD)" "$(git --git-dir="$B" rev-parse HEAD)" "auto sync pushed"
git log -1 --pretty=%s | grep -q "^sync " || fail "auto commit message"
grep -q "synced: .*(1 file(s))" "$L" || fail "auto sync logged"
git diff --cached --name-only | grep -qx scratch.txt || fail "auto sync unstaged someone else's file"
h=$(git rev-parse HEAD); out=$(bin/sync --auto); assert_eq "$?" "0" "nothing to sync exit 0"
assert_eq "$out" "" "auto mode is quiet"; assert_eq "$(git rev-parse HEAD)" "$h" "nothing to sync, no commit"
assert_eq "$(tail -1 "$L" | cut -d' ' -f2-)" "nothing to sync" "an idle run still logs a line"
# hooks not wired (bin/setup never ran): refused, nothing committed
git config --unset core.hooksPath; echo h1 >> memory/MEMORY.md; bin/sync --auto; assert_eq "$?" "1" "no hooksPath: exit 1"
assert_eq "$(git rev-parse HEAD)" "$h" "no hooksPath: no commit"; grep -q "refused: core.hooksPath" "$L" || fail "hooksPath refusal logged"
git config core.hooksPath .githooks; bin/sync --auto >/dev/null
# a commit made but not pushed earlier (push failed) goes out on the next run
echo a2 >> memory/MEMORY.md; git commit -q --no-verify -m local -- memory/MEMORY.md; bin/sync --auto
assert_eq "$(git --git-dir="$B" rev-parse HEAD)" "$(git rev-parse HEAD)" "earlier unpushed commit pushed"
# lock held by another run: skipped, nothing committed
# an earlier commit with a secret (made with --no-verify) is scanned before the push and never pushed
echo s1 >> memory/MEMORY.md; git commit -q --no-verify -m leak -- memory/MEMORY.md; r=$(git --git-dir="$B" rev-parse HEAD)
DETECT_RC=1 bin/sync --auto; assert_eq "$?" "1" "secret in commits to push: exit 1"
assert_eq "$(git --git-dir="$B" rev-parse HEAD)" "$r" "secret commit not pushed"; grep -q "refused: gitleaks found a secret in the commits to push" "$L" || fail "push scan refusal logged"
bin/sync --auto >/dev/null
mkdir "$K"; echo a3 >> memory/MEMORY.md; h=$(git rev-parse HEAD); bin/sync --auto; assert_eq "$?" "0" "locked: exit 0"
assert_eq "$(git rev-parse HEAD)" "$h" "locked: no commit"; grep -q "skipped: another sync is running" "$L" || fail "lock skip logged"
[ -d "$K" ] || fail "skipped run removed someone else's lock"
# stale lock (no pid file, older than the 10 s grace: a run killed before it wrote one) is removed and the run goes on
touch -t 202001010000 "$K"; bin/sync --auto; [ -d "$K" ] && fail "lock left behind"
grep -q "removed stale lock" "$L" || fail "stale lock not logged"; assert_eq "$(git --git-dir="$B" rev-parse HEAD)" "$(git rev-parse HEAD)" "synced after stale lock"
# lock whose owner is gone (dead pid) is removed; a live owner's lock is kept
mkdir "$K"; sh -c 'echo $$ > '"$K"'/pid'; echo a4 >> memory/MEMORY.md; bin/sync --auto; [ -d "$K" ] && fail "dead owner's lock kept"
mkdir "$K"; sleep 30 & sp=$!; echo $sp > "$K/pid"; echo a5 >> memory/MEMORY.md; h=$(git rev-parse HEAD); bin/sync --auto
assert_eq "$(git rev-parse HEAD)" "$h" "live owner: skipped"; [ -d "$K" ] || fail "live owner's lock removed"; kill $sp; wait $sp 2>/dev/null; rm -rf "$K"
# git busy: index.lock, rebase, merge -> skipped
for busy in index.lock rebase-merge MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
  case $busy in rebase-merge) mkdir .git/$busy ;; *) touch .git/$busy ;; esac
  echo "b $busy" >> memory/MEMORY.md; h=$(git rev-parse HEAD); bin/sync --auto; assert_eq "$?" "0" "busy $busy: exit 0"
  assert_eq "$(git rev-parse HEAD)" "$h" "busy $busy: no commit"; rm -rf .git/$busy
done
grep -q "skipped: git is busy" "$L" || fail "busy skip logged"
bin/sync --auto >/dev/null
# no gitleaks: refused, nothing committed, exit 1
rm "$S/gitleaks"; echo c1 >> memory/MEMORY.md; h=$(git rev-parse HEAD); bin/sync --auto; assert_eq "$?" "1" "no gitleaks: exit 1"
assert_eq "$(git rev-parse HEAD)" "$h" "no gitleaks: no commit"; grep -q "refused: gitleaks not installed" "$L" || fail "gitleaks refusal logged"
# gitleaks finds a secret (pre-commit refuses): exit 1, nothing committed, the files are not left staged
printf '#!/bin/bash\nexit 1\n' > "$S/gitleaks"; chmod +x "$S/gitleaks"; bin/sync --auto; assert_eq "$?" "1" "secret found: exit 1"
assert_eq "$(git rev-parse HEAD)" "$h" "secret found: no commit"; grep -q "failed: commit refused" "$L" || fail "refused commit logged"
git diff --cached --name-only | grep -qx memory/MEMORY.md && fail "refused files left staged"
printf '#!/bin/bash\nexit 0\n' > "$S/gitleaks"; bin/sync --auto >/dev/null
# the remote moved on: rebased once and pushed, both commits on the remote, never forced
C="$(mktemp -d)/c"; git clone -q "$B" "$C"; git -C "$C" config user.name t; git -C "$C" config user.email t@t
echo other > "$C/docs/from-elsewhere.md"; git -C "$C" add docs/from-elsewhere.md; git -C "$C" commit -qm elsewhere; git -C "$C" push -q
# behind with other files staged: no rebase (autostash would unstage them), staging kept, commit kept, exit 1
echo d0 >> memory/MEMORY.md; bin/sync --auto; assert_eq "$?" "1" "behind + other staged: exit 1"
grep -q "other files are staged, so no rebase" "$L" || fail "staged-files rebase skip logged"
git diff --cached --name-only | grep -qx other.txt || fail "other.txt lost its staging"
git --git-dir="$B" log --pretty=%s | grep -qx elsewhere || fail "remote commit lost"
git reset -q -- scratch.txt other.txt
echo d1 >> memory/MEMORY.md; bin/sync --auto; assert_eq "$?" "0" "behind: exit 0"
git --git-dir="$B" log --pretty=%s | grep -qx elsewhere || fail "remote commit lost"
assert_eq "$(git --git-dir="$B" rev-parse HEAD)" "$(git rev-parse HEAD)" "behind: pushed after rebase"
[ -f docs/from-elsewhere.md ] || fail "remote change not pulled"; grep -q "synced after rebase" "$L" || fail "rebase logged"
CHECK=hs3a_deleted_docs_not_committed
# story HS3a, a regression guard: a deleted docs/ is never committed (only hubs/ is added with -A)
rm -rf docs; echo g1 >> memory/MEMORY.md; bin/sync --auto; assert_eq "$?" 0 "$CHECK: exit"
[ -n "$(git ls-files docs)" ] || fail "$CHECK: docs/ left the index"
git show --name-only --pretty=format: HEAD | grep -qx memory/MEMORY.md || fail "$CHECK: the rest not synced"
[ -z "$(git log --diff-filter=D --name-only --pretty=format: -- docs)" ] || fail "$CHECK: a commit deletes docs/"
git checkout -q -- docs
# unreachable remote: exit 1, commit kept, logged
git remote set-url origin /nonexistent; echo e1 >> memory/MEMORY.md; bin/sync --auto; assert_eq "$?" "1" "unreachable: exit 1"
git log -1 --pretty=%s | grep -q "^sync " || fail "unreachable: commit not kept"; grep -q "failed: push failed" "$L" || fail "push failure logged"
[ -d .git/rebase-merge ] || [ -d .git/rebase-apply ] && fail "rebase left in progress"
[ -d "$K" ] && fail "lock left after a failed run"
# HUB_AUTO_SYNC=0 in hub.conf: an installed job (or a session end) does nothing, exit 0
echo HUB_AUTO_SYNC=0 > hub.conf; echo f1 >> memory/MEMORY.md; h=$(git rev-parse HEAD); bin/sync --auto; assert_eq "$?" "0" "auto sync off: exit 0"
assert_eq "$(git rev-parse HEAD)" "$h" "auto sync off: no commit"; grep -q "skipped: auto sync is off" "$L" || fail "auto sync off logged"
rm -f hub.conf
export PATH="$P0"
# --yes takes the same lock as --auto and waits for it (AGENT_LOCK_WAIT); review mode takes no lock
make_hub; cd "$HUB"; git add -A >/dev/null 2>&1; git commit -q --no-verify -m base >/dev/null 2>&1
export AGENT_LOCK_WAIT=3; K="$AGENT_SYNC_LOCK"; sleep 30 & sp=$!; trap 'kill $sp 2>/dev/null' EXIT
CHECK=sync_yes_waits_for_lock
mkdir "$K"; echo $sp > "$K/pid"; (sleep 1; date +%s > "$K.released"; rm -rf "$K") & r=$!
echo y1 >> memory/MEMORY.md; AGENT_LOCK_WAIT=5 bin/sync --yes >/dev/null; rc=$?; wait $r
assert_eq "$rc" 0 "$CHECK: exit"; git log -1 --pretty=%s | grep -q "^sync " || fail "$CHECK: not committed"
[ "$(git log -1 --format=%ct)" -ge "$(cat "$K.released")" ] || fail "$CHECK: committed before the lock was released"
[ -d "$K" ] && fail "$CHECK: lock left behind"
CHECK=sync_yes_busy_fails
mkdir "$K"; echo $sp > "$K/pid"; echo y2 >> memory/MEMORY.md; h=$(git rev-parse HEAD)
bin/sync --yes > /dev/null 2> "$K.err"; assert_eq "$?" 1 "$CHECK: exit"
grep -q "another sync is running" "$K.err" || fail "$CHECK: no 'another sync is running' on stderr"
assert_eq "$(git rev-parse HEAD)" "$h" "$CHECK: committed anyway"; [ -d "$K" ] || fail "$CHECK: other process's lock removed"
git diff --cached --name-only | grep -qx memory/MEMORY.md && fail "$CHECK: files left staged"
CHECK=sync_yes_live_old_kept
# a live owner's lock (pid only) is kept however old
touch -t 202001010000 "$K"; h=$(git rev-parse HEAD)
bin/sync --yes > /dev/null 2> "$K.err"; assert_eq "$?" 1 "$CHECK: exit"
grep -q "another sync is running" "$K.err" || fail "$CHECK: no 'another sync is running' on stderr"
assert_eq "$(git rev-parse HEAD)" "$h" "$CHECK: committed anyway"
[ -d "$K" ] || fail "$CHECK: live owner's old lock removed"; assert_eq "$(cat "$K/pid" 2>/dev/null)" "$sp" "$CHECK: lock owner"
CHECK=sync_yes_uses_lock_wait
# --yes waits AGENT_LOCK_WAIT, never the hook's AGENT_HOOK_LOCK_WAIT
(sleep 6; rm -rf "$K") & r=$!
AGENT_HOOK_LOCK_WAIT=1 AGENT_LOCK_WAIT=10 bin/sync --yes >/dev/null 2>&1; rc=$?; wait $r
assert_eq "$rc" 0 "$CHECK: exit"; git log -1 --pretty=%s | grep -q "^sync " || fail "$CHECK: not committed"
mkdir "$K"; echo $sp > "$K/pid"; echo y4 >> memory/MEMORY.md   # the lock and a pending change for the next check
CHECK=sync_review_takes_no_lock
out=$(bin/sync); assert_eq "$?" 0 "$CHECK: exit"; echo "$out" | grep -q "memory/MEMORY.md" || fail "$CHECK: pending change not listed"
[ -d "$K" ] && [ "$(cat "$K/pid")" = "$sp" ] || fail "$CHECK: review touched the lock"
CHECK=sync_yes_only_owner_releases
# while --yes holds the lock, another live process's pid lands in the pid file (from the pre-commit hook): --yes leaves it
rm -rf "$K"; D="$(mktemp -d)"; git config core.hooksPath "$D"
printf '#!/bin/bash\necho %s > "%s/pid"\n' "$sp" "$K" > "$D/pre-commit"; chmod +x "$D/pre-commit"
echo y3 >> memory/MEMORY.md; bin/sync --yes >/dev/null; assert_eq "$?" 0 "$CHECK: exit"
git log -1 --pretty=%s | grep -q "^sync " || fail "$CHECK: not committed"
[ -d "$K" ] || fail "$CHECK: lock removed although its pid file named another live process"
assert_eq "$(cat "$K/pid" 2>/dev/null)" "$sp" "$CHECK: lock owner"
# story HS3a-2: bin/sync --auto refreshes the linked hubs first, outside the hub's lock (bin/link --refresh --auto). The
# other hubs are local repos served over file:// (AGENT_LINK_FILE_OK=1, tests only); ssh is a fake that says the host
# does not resolve, and every proxy is a dead local address, so nothing here reaches a network.
export AGENT_LINK_FILE_OK=1 http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9
unset no_proxy NO_PROXY AGENT_LOCK_WAIT
SESSION_VARS="$(bash -c ". bin/lib.sh; agent_session_vars")"; REALGIT="$(command -v git)"; REALDATE="$(command -v date)"
# their <dir>: someone else's hub, one commit in <dir>/src, served bare at <dir>/srv.git; theirs_move <dir> <word>: a new
# commit of theirs, pushed
their() { ( set -e; git init -q "$1/src"; cd "$1/src"; git config user.name o; git config user.email o@o; echo one > CLAUDE.md
  git add -A; git commit -qm one; git init -q --bare "$1/srv.git"; git push -q "$1/srv.git" HEAD:refs/heads/main
  git -C "$1/srv.git" config uploadpack.allowFilter true ) || fail "their hub"; }
theirs_move() { ( cd "$1/src" && echo "$2" >> CLAUDE.md && git commit -qam "$2" && git push -q "$1/srv.git" HEAD:refs/heads/main ) || fail "their commit"; }
srv_head() { git --git-dir="$1/srv.git" rev-parse HEAD; }
linked_head() { git --git-dir=".local/hubs/$1/repo.git" rev-parse refs/linked/head 2>/dev/null; }
# lhub: a hub bin/sync --auto can sync (its own HOME and state, the hub's hooks, a bare remote $B, today's update done).
# $F holds fakes first on PATH: git (each fetch of a link logged in $F/fetches; FAKE_HANG=1 hangs every link's fetch,
# FAKE_HANG=<name> that link's, and the hanging fetch's parent command line goes to $F/parent), ssh (says the host does
# not resolve), gitleaks (passes) and date (+%s is FAKE_NOW, else the time, plus FAKE_CLOCK s)
lhub() {
  make_hub; cd "$HUB" || exit 1
  export HOME="$(mktemp -d)" AGENT_STATE="$(mktemp -d)"; unset $SESSION_VARS
  F="$(mktemp -d)"; L="$AGENT_SYNC_LOG"
  printf '#!/bin/bash\ncase "$*" in *.local/hubs/*" fetch "*) echo "$*" >> "%s/fetches"\n  case "${FAKE_HANG:-}:$*" in :*) ;; 1:*|*"/hubs/${FAKE_HANG:-}/"*) ps -o command= -p $PPID >> "%s/parent"; exec sleep 30 ;; esac ;; esac\nexec "%s" "$@"\n' \
    "$F" "$F" "$REALGIT" > "$F/git"
  printf '#!/bin/sh\necho "ssh $*" >> "%s/ssh.log"\necho "ssh: Could not resolve hostname h.invalid: nodename nor servname provided, or not known" >&2\nexit 255\n' "$F" > "$F/ssh"
  printf '#!/bin/bash\nexit 0\n' > "$F/gitleaks"
  printf '#!/bin/bash\n[ "$*" = +%%s ] && { echo $(( ${FAKE_NOW:-$("%s" +%%s)} + ${FAKE_CLOCK:-0} )); exit 0; }\nexec "%s" "$@"\n' "$REALDATE" "$REALDATE" > "$F/date"
  chmod +x "$F"/*; : > "$F/fetches"; export PATH="$F:$P0"
  git config core.hooksPath .githooks; git add -A >/dev/null 2>&1; git commit -q --no-verify -m base >/dev/null 2>&1 || fail "base commit"
  B="$(mktemp -d)/hub.git"; git init -q --bare "$B"; git remote add origin "$B"; git push -q -u origin HEAD 2>/dev/null || fail "seed push"
  mkdir -p "$AGENT_STATE/update"; date +%Y-%m-%d > "$AGENT_STATE/update/nightly"
}
fetches() { grep -c . "$F/fetches"; }
pushed() { assert_eq "$(git --git-dir="$B" rev-parse HEAD)" "$(git rev-parse HEAD)" "$1: pushed"; git diff --quiet HEAD -- memory/MEMORY.md || fail "$1: not synced"; }
past_throttle() { echo $(( $(date +%s) - 1501 )) > .local/hubs/.last-refresh; }   # the last refresh, 25 minutes and 1 s ago

hs3a2_refresh_moves_head() {
  lhub; T="$(mktemp -d)"; their "$T"; bin/link ana "file://$T/srv.git" --yes </dev/null >/dev/null || fail "link"
  theirs_move "$T" two; echo m1 >> memory/MEMORY.md
  bin/sync --auto; assert_eq "$?" 0 "sync"; pushed "a new commit"
  assert_eq "$(linked_head ana)" "$(srv_head "$T")" "after their new commit"
  # they force-push (history rewritten), while another process holds this hub's sync lock: the sync is skipped, the
  # refresh is not
  ( cd "$T/src" && git reset -q --hard HEAD~1 && echo three >> CLAUDE.md && git commit -qam three \
    && git push -qf "$T/srv.git" HEAD:refs/heads/main ) || fail "force-push"
  sleep 30 & sp=$!; mkdir "$AGENT_SYNC_LOCK"; echo $sp > "$AGENT_SYNC_LOCK/pid"; past_throttle
  bin/sync --auto; assert_eq "$?" 0 "sync, the lock held"; kill $sp
  tail -1 "$L" | grep -q "skipped: another sync is running" || fail "the sync lock was not held: $(tail -1 "$L")"
  assert_eq "$(linked_head ana)" "$(srv_head "$T")" "after a force-push, the sync lock held"
}

hs3a2_offline_logged_once() {
  # offline is a fetch with no answer in time (the timeout's exit 124): an exit code picks it, never git's words, which
  # can hold the other side's text
  lhub; T="$(mktemp -d)"; their "$T"; bin/link ana "file://$T/srv.git" --yes </dev/null >/dev/null || fail "link"
  for i in 1 2; do
    echo "o$i" >> memory/MEMORY.md; [ "$i" = 1 ] || past_throttle
    FAKE_HANG=ana AGENT_LINK_TIMEOUT=1 bin/sync --auto; assert_eq "$?" 0 "offline, run $i"; pushed "offline, run $i"
  done
  assert_eq "$(grep -c 'skipped link ana: offline' "$L")" 1 "offline logged"
  assert_eq "$(cat .local/hubs/ana/skipped)" offline "ana's skipped"
  # any other failure is one reason, distinct from offline, logged once: an ssh that says the host does not resolve
  # (words the other side could send), and a repo that is gone
  mkdir -p hubs/bo; printf 'repo: git@h.invalid:x/bo.git\nowner: bo\nsince: 2026-12-09\n' > hubs/bo/LINK.md
  T2="$(mktemp -d)"; their "$T2"; bin/link cy "file://$T2/srv.git" --yes </dev/null >/dev/null || fail "link cy"
  mv "$T2/srv.git" "$T2/gone.git"
  for i in 1 2; do past_throttle; bin/sync --auto; assert_eq "$?" 0 "failed, run $i"; done
  grep -q 'git@h.invalid' "$F/ssh.log" || fail "the fake ssh never ran, so its words prove nothing"
  for n in bo cy; do
    assert_eq "$(cat .local/hubs/$n/skipped 2>/dev/null)" "failed: offline or refused (check the URL and that you can read it)" "$n's skipped"
    assert_eq "$(grep -c "skipped link $n: " "$L")" 1 "$n's reason logged"
  done
  # a later good fetch removes skipped
  mv "$T2/gone.git" "$T2/srv.git"; past_throttle; bin/sync --auto; assert_eq "$?" 0 "good again"
  [ -e .local/hubs/cy/skipped ] && fail "skipped left after a good fetch"; [ -s .local/hubs/cy/fetched ] || fail "no fetched"
  assert_eq "$(linked_head cy)" "$(srv_head "$T2")" "good again: fetched"
}

hs3a2_hang_stops() {
  lhub; T="$(mktemp -d)"; their "$T"; bin/link ana "file://$T/srv.git" --yes </dev/null >/dev/null || fail "link"
  # an external timeout first on PATH (so bin/lib.sh defines no timeout function), which logs how it is called
  X="$(mktemp -d)"
  printf '#!/bin/bash\necho "$*" >> "%s/calls"\ns="$1"; shift; "$@" & p=$!\n( sleep "$s"; kill "$p" ) >/dev/null 2>&1 & w=$!\nwait "$p"; rc=$?\nif kill -0 "$w" 2>/dev/null; then kill "$w" 2>/dev/null; exit "$rc"; fi\nexit 124\n' \
    "$X" > "$X/timeout"; chmod +x "$X/timeout"
  past_throttle; s=$(date +%s)
  PATH="$X:$PATH" FAKE_HANG=1 AGENT_LINK_TIMEOUT=2 bin/sync --auto; assert_eq "$?" 0 "sync"
  e=$(( $(cat .local/hubs/.last-refresh) - s )); [ "$e" -ge 2 ] && [ "$e" -le 4 ] || fail "a hang stopped after ${e}s (AGENT_LINK_TIMEOUT=2)"
  grep -q '^2 env ' "$X/calls" 2>/dev/null || fail "the fetch did not run under the external timeout: [$(cat "$X/calls" 2>/dev/null)]"
  grep -q '/timeout 2 env ' "$F/parent" 2>/dev/null || fail "the hanging git was not started by timeout: [$(cat "$F/parent" 2>/dev/null)]"
  grep -q 'skipped link ana: offline' "$L" || fail "a hang is not logged as offline"
}

hs3a2_budget() {
  lhub; T="$(mktemp -d)"; their "$T"
  for n in ana bo cy; do bin/link $n "file://$T/srv.git" --yes </dev/null >/dev/null || fail "link $n"; done
  # bin/link timed from start to end (a run that skips a link for the budget writes no .last-refresh)
  mv bin/link bin/link.real
  printf '#!/bin/bash\ndate +%%s >> "%s/took"\n"$(dirname "$0")/link.real" "$@"; r=$?\ndate +%%s >> "%s/took"\nexit $r\n' "$F" "$F" > bin/link
  chmod +x bin/link; : > "$F/fetches"; past_throttle
  FAKE_HANG=1 AGENT_LINK_TIMEOUT=2 AGENT_LINK_BUDGET=3 bin/sync --auto; assert_eq "$?" 0 "sync"
  assert_eq "$(grep -c . "$F/took")" 2 "the refresh ran once"
  e=$(( $(tail -1 "$F/took") - $(head -1 "$F/took") )); [ "$e" -le 5 ] || fail "the refresh took ${e}s"
  grep -q 'skipped link cy: budget' "$L" || fail "the third link not skipped for the budget: [$(cat "$L")]"
  grep -q 'hubs/cy/' "$F/fetches" && fail "the third link was fetched"
  assert_eq "$(grep -c 'skipped link ana: offline' "$L")" 1 "the first link"
}

hs3a2_budget_no_starving() {
  lhub; T="$(mktemp -d)"; their "$T"
  for n in ana bo cy; do bin/link $n "file://$T/srv.git" --yes </dev/null >/dev/null || fail "link $n"; done
  theirs_move "$T" two; : > "$F/fetches"; past_throttle; t0="$(cat .local/hubs/.last-refresh)"
  # ana hangs and takes the whole budget, so bo and cy are skipped for it; such a run does not hold the next one back
  FAKE_HANG=ana AGENT_LINK_TIMEOUT=3 AGENT_LINK_BUDGET=3 bin/sync --auto; assert_eq "$?" 0 "run 1"
  for n in bo cy; do assert_eq "$(cat .local/hubs/$n/skipped 2>/dev/null)" budget "run 1: $n"; done
  assert_eq "$(cat .local/hubs/.last-refresh)" "$t0" "run 1, with links skipped for the budget, counted for the throttle"
  # the next run takes first the links tried longest ago (never tried: first), so bo and cy are fetched
  FAKE_HANG=ana AGENT_LINK_TIMEOUT=3 AGENT_LINK_BUDGET=3 bin/sync --auto; assert_eq "$?" 0 "run 2"
  for n in bo cy; do assert_eq "$(linked_head $n)" "$(srv_head "$T")" "run 2: $n fetched"; done
  assert_eq "$(sed -n 's,.*/hubs/\([a-z]*\)/repo\.git.*,\1,p' "$F/fetches" | head -3 | tr '\n' ' ')" "ana bo cy " "the order"
  # a link the deadline leaves under 2 s is skipped for the budget, never tried (a fetch cut that short tells nothing)
  : > "$F/fetches"; rm -f .local/hubs/*/skipped
  FAKE_NOW=2000000000 AGENT_LINK_DEADLINE=2000000001 FAKE_HANG=1 bin/link --refresh </dev/null >/dev/null
  assert_eq "$(fetches)" 0 "a fetch tried with 1 s left"
  for n in ana bo cy; do assert_eq "$(cat .local/hubs/$n/skipped 2>/dev/null)" budget "1 s left: $n"; done
}

hs3a2_throttle() {
  lhub; T="$(mktemp -d)"; their "$T"; bin/link ana "file://$T/srv.git" --yes </dev/null >/dev/null || fail "link"
  : > "$F/fetches"
  bin/sync --auto; bin/sync --auto; assert_eq "$(fetches)" 1 "two syncs within 25 minutes"
  FAKE_CLOCK=1501 bin/sync --auto; assert_eq "$(fetches)" 2 "the clock 25 minutes and 1 s on"
  bin/link --refresh >/dev/null; bin/link --refresh >/dev/null; assert_eq "$(fetches)" 4 "by hand"
}

hs3a2_auto_off() {
  lhub; T="$(mktemp -d)"; their "$T"; bin/link ana "file://$T/srv.git" --yes </dev/null >/dev/null || fail "link"
  theirs_move "$T" two; : > "$F/fetches"; s0="$(find .local | LC_ALL=C sort)"
  echo HUB_AUTO_SYNC=0 > hub.conf; bin/sync --auto; assert_eq "$?" 0 "sync"
  assert_eq "$(fetches)" 0 "refreshed with auto sync off"; assert_eq "$(find .local | LC_ALL=C sort)" "$s0" "auto sync off wrote something"
  out="$(DOCTOR_OFFLINE=1 bin/doctor 2>&1)"
  echo "$out" | grep -q 'links are not refreshed: auto sync is off' || fail "doctor: [$out]"
  bin/link --refresh >/dev/null; assert_eq "$?" 0 "by hand"; assert_eq "$(fetches)" 1 "by hand"
  assert_eq "$(linked_head ana)" "$(srv_head "$T")" "by hand: fetched"
}

hs3a2_refresh_never_fails_sync() {
  lhub; printf '#!/bin/bash\necho "$*" >> "%s/link.calls"\nexit 9\n' "$F" > bin/link   # a refresh that crashes
  mkdir -p hubs/ana; printf 'repo: https://h.invalid/x\nowner: ana\nsince: 2026-12-09\n' > hubs/ana/LINK.md
  echo c1 >> memory/MEMORY.md; bin/sync --auto; assert_eq "$?" 0 "sync"; pushed "a crashed refresh"
  grep -qx -- '--refresh --auto' "$F/link.calls" 2>/dev/null || fail "bin/sync did not run the refresh"
}

for t in ${SYNC_TESTS:-hs3a2_refresh_moves_head hs3a2_offline_logged_once hs3a2_hang_stops hs3a2_budget \
    hs3a2_budget_no_starving hs3a2_throttle hs3a2_auto_off hs3a2_refresh_never_fails_sync}; do
  ( set -u; "$t" ) >/dev/null || { echo "FAIL: $t" >&2; exit 1; }
done
echo ok
