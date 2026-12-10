#!/bin/bash
# Story BR1a-2: bin/stop-check asks once for a work note after this session's own commit in its folder's repos (or a
# linked worktree of one); the commit block carries the ask, so a stop blocks at most once. One function per acceptance
# criterion, named as the story names it. Offline: fake hook stdin, a stub gitleaks, a slow-git shim, no model.
. "$(dirname "$0")/helpers.sh"
f() { fail "$CHECK: $*"; }
SESSION_VARS="$(bash -c ". '$REPO/bin/lib.sh'; agent_session_vars")"; [ -n "$SESSION_VARS" ] || fail "agent_session_vars is empty"
# shellcheck disable=SC2086
unset $SESSION_VARS AGENT_FOLDER AGENT_ROLE HUB_USER GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
GL="$(mktemp -d)"; printf '#!/bin/bash\n[ "$1" = stdin ] || exit 2\ngrep -q FAKELEAK && exit 1\nexit 0\n' > "$GL/gitleaks"; chmod +x "$GL/gitleaks"
export PATH="$GL:$PATH"
ASK='[hub work-note check, from the hub'"'"'s Stop hook, not from the owner] This session made commits. If the work taught something a later session should know (a trap, a fix that was not obvious, how this code really behaves), record it with bin/learn work "<one line>" --source commit:<repo>@<sha> (at most 10), then run bin/learn confirm work:<slug> for each to ask the person. If it taught nothing, run bin/learn work --none.'
# a fresh hub per check: projects/a and projects/b, the checkout $R in projects/a's Code table; STATE.md newer than any
# commit (only the work-note check can block) unless a check makes it stale
setup() {
  make_hub; cd "$HUB" || exit 1; export HOME="$(mktemp -d)" AGENT_STATE="$(mktemp -d)" AGENT_USER=owner-one MONITOR_QUIET=1
  ST="$AGENT_STATE"; E="$ST/events.jsonl"; M="$ST/stop-check"
  for x in projects/a projects/b; do bin/new "$x" >/dev/null; done
  R="$(mktemp -d)/code"; mkdir -p "$R" && git -C "$R" init -q && git -C "$R" symbolic-ref HEAD refs/heads/main
  git -C "$R" config user.email t@t && git -C "$R" config user.name t; echo x > "$R/f"; git -C "$R" add f
  GIT_AUTHOR_DATE="1577836800 +0000" GIT_COMMITTER_DATE="1577836800 +0000" git -C "$R" commit -qm base
  R="$(cd "$R" && pwd -P)"; printf '| code | %s | main | Owner | none |\n' "$R" >> projects/a/ACCESS.md
  touch -t 209901010000 projects/a/STATE.md
}
stop_in() { printf '{"session_id":"%s","hook_event_name":"Stop","stop_hook_active":%s}' "$1" "${2:-false}"; }
# tool_in <sid> <command> <cwd> <stdout>: a Bash PostToolUse hook JSON
tool_in() { python3 -c 'import json,sys; print(json.dumps({"session_id":sys.argv[1],"hook_event_name":"PostToolUse","tool_name":"Bash",
  "tool_input":{"command":sys.argv[2]},"cwd":sys.argv[3],"tool_response":{"stdout":sys.argv[4],"stderr":"","interrupted":False}}))' "$@"; }
# commit_in <sid> <dir> [folder]: a real commit in <dir>, then that session's PostToolUse hook for it, with git's own
# "[<branch> <short sha>] <subject>" line on stdout (folder "" = the hub root's hook)
commit_in() { local sid="$1" d="$2" fo="${3-projects/a}" s b
  echo "$sid $RANDOM" >> "$d/f"; git -C "$d" commit -qam "work by $sid" || f "setup: commit in $d"
  s="$(git -C "$d" rev-parse --short HEAD)"; b="$(git -C "$d" rev-parse --abbrev-ref HEAD)"; SHA="$(git -C "$d" rev-parse HEAD)"
  # shellcheck disable=SC2086
  tool_in "$sid" "git add -A && git commit -m 'work by $sid'" "$d" "[$b $s] work by $sid
 1 file changed, 1 insertion(+)" | bin/inbox $fo >/dev/null; }
# stop <sid> [true] [folder]: bin/stop-check's output for that stop
stop() { stop_in "$1" "${2:-false}" | bin/stop-check ${3-projects/a}; }   # shellcheck disable=SC2086
blocks() { printf '%s\n' "$1" | grep -c '"decision"'; }
# reason: the one block's reason (fails when the output is not exactly one block)
reason() { python3 -c 'import json,sys
ls = [l for l in sys.stdin.read().splitlines() if l.strip()]
assert len(ls) == 1, ls
d = json.loads(ls[0]); assert d["decision"] == "block", d; print(d["reason"])'; }
ms() { python3 -c 'import time; print(int(time.time()*1000))'; }
shim() { local d real; d="$(mktemp -d)"; real="$(command -v "$1")"
  printf '#!/bin/bash\n[ -z "${SHIM_SLEEP:-}" ] || sleep "$SHIM_SLEEP"\nexec "%s" "$@"\n' "$real" > "$d/$1"; chmod +x "$d/$1"; echo "$d"; }

stop_asks_once() { CHECK=stop_asks_once; setup
  commit_in sa "$R"
  out="$(stop sa)"; assert_eq "$(blocks "$out")" 1 "one block"
  assert_eq "$(printf '%s\n' "$out" | reason)" "$ASK" "the contract's fixed reason"
  assert_eq "$(stop sa true)" "" "a stop-hook continuation"
  assert_eq "$(stop sa)" "" "a later stop of the same session"
  commit_in sa "$R"; assert_eq "$(stop sa)" "" "another commit: still asked once per session"
  # a linked worktree of the folder's repo counts
  WT="$(mktemp -d)/wt"; git -C "$R" worktree add -q -b side "$WT" || f "setup: worktree"
  commit_in sw "$WT"
  assert_eq "$(stop sw | reason)" "$ASK" "a commit in a linked worktree"
  assert_eq "$(stop sw)" "" "worktree: once"
  # the reason is fixed: no commit subject, branch or sha in it
  commit_in "sx" "$R"; out="$(stop sx)"; for w in "work by" side main "${SHA:0:7}"; do
    case "$out" in *"$w"*) f "the reason holds [$w]: $out" ;; esac; done
  echo ok
}

stop_silent() { CHECK=stop_silent; setup
  assert_eq "$(stop s1)" "" "no commit"
  # another session's commit in the same repo; a commit made with no hook at all
  commit_in other "$R"; assert_eq "$(stop s2)" "" "another session's commit"
  echo y >> "$R/f"; git -C "$R" commit -qam "by hand"; assert_eq "$(stop s2)" "" "a commit outside any hook"
  # a pull, fast-forward or merge (real ones, with git's own output)
  git -C "$R" checkout -q -b feat; echo z >> "$R/f"; git -C "$R" commit -qam feat; git -C "$R" checkout -q main
  o="$(git -C "$R" merge --ff-only feat 2>&1)"; tool_in s3 "git merge --ff-only feat" "$R" "$o" | bin/inbox projects/a >/dev/null
  git -C "$R" checkout -q -b feat2 HEAD~1; echo w > "$R/g"; git -C "$R" add g; git -C "$R" commit -qm feat2; git -C "$R" checkout -q main
  o="$(git -C "$R" merge --no-ff -m "Merge feat2" feat2 2>&1)"; tool_in s3 "git pull origin feat2" "$R" "$o" | bin/inbox projects/a >/dev/null
  tool_in s3 "git pull" "$R" "Updating 1234567..89abcde
Fast-forward
 f | 1 +" | bin/inbox projects/a >/dev/null
  # a merge concluded with git commit after a conflict: git's "[main <sha>]" line, but two parents
  git -C "$R" checkout -q -b feat3; echo c1 > "$R/h"; git -C "$R" add h; git -C "$R" commit -qm feat3; git -C "$R" checkout -q main
  echo c2 > "$R/h"; git -C "$R" add h; git -C "$R" commit -qm main-h; git -C "$R" merge feat3 >/dev/null 2>&1 && f "setup: no conflict"
  echo c3 > "$R/h"; git -C "$R" add h; o="$(git -C "$R" commit --no-edit 2>&1)" || f "setup: the merge commit: $o"
  case "$o" in "[main "*) ;; *) f "setup: git's line: $o" ;; esac
  tool_in s3 "git add h && git commit --no-edit" "$R" "$o" | bin/inbox projects/a >/dev/null
  assert_eq "$(stop s3)" "" "a pull, fast-forward or merge"
  # a bin/sync commit (it commits -q: no line; were one shown, its sha is the hub's repo, never the folder's)
  echo "sync" > journal/sync-test.md; git add journal/sync-test.md; git commit -q --no-verify -m "sync 2026-12-10 10:00" -- journal/sync-test.md || f "setup: the hub commit"
  hs="$(git rev-parse --short HEAD)"
  tool_in s4 "bin/sync" "$HUB" "[main $hs] sync 2026-12-10 10:00" | bin/inbox projects/a >/dev/null
  tool_in s4 "git commit -m 'sync 2026-12-10 10:00' -- journal" "$HUB" "[main $hs] sync 2026-12-10 10:00" | bin/inbox projects/a >/dev/null
  assert_eq "$(stop s4)" "" "a bin/sync commit"
  # no session id, or an invalid one (the commit is there: a valid stop asks)
  commit_in s5 "$R"
  for j in '{"hook_event_name":"Stop"}' '{"session_id":"../s5","hook_event_name":"Stop"}' '{"session_id":5}' 'not json'; do
    out="$(echo "$j" | bin/stop-check projects/a)"; [ "$(blocks "$out")" = 0 ] || f "blocked for [$j]: $out"; done
  assert_eq "$(stop s5 | reason)" "$ASK" "setup: s5's own stop asks"
  # the hub root: its hook records no commit, and its stop never asks
  commit_in s6 "$R" ""; assert_eq "$(stop s6 false "")" "" "the hub root"
  commit_in s7 "$R"; assert_eq "$(stop s7 false "")" "" "the hub root, with a folder commit recorded"
  # a session that recorded a work note, or ran --none
  commit_in s8 "$R"
  out="$(CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=s8 AGENT_FOLDER=projects/a bin/learn work "Retries need the backoff flag set" --source "commit:$SHA" 2>&1)" || f "setup: work: $out"
  assert_eq "$(stop s8)" "" "a session that recorded a work note"
  commit_in s9 "$R"
  out="$(CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=s9 bin/learn work --none 2>&1)" || f "setup: --none: $out"
  assert_eq "$(stop s9)" "" "a session that ran --none"
  echo ok
}

stop_one_block() { CHECK=stop_one_block; setup
  touch -t 202001010000 projects/a/STATE.md   # stale: the commit check blocks too
  commit_in sa "$R"
  bin/notify --from projects/b projects/a "after the commit"   # after it: the commit's own tool call would deliver it
  out="$(stop sa)"; assert_eq "$(blocks "$out")" 1 "one block"
  r="$(printf '%s\n' "$out" | reason)" || f "not one block: $out"
  case "$r" in "Commits were made in $R since STATE.md was updated. Update projects/a/STATE.md"*" $ASK") ;; *) f "both asks in one reason: $r" ;; esac
  case "$r" in *unread*) f "the note's block came with it: $r" ;; esac
  out="$(stop sa)"; r="$(printf '%s\n' "$out" | reason)" || f "the next stop: $out"
  case "$r" in "1 unread message from other sessions"*) ;; *) f "the unread note blocks the next stop: $r" ;; esac
  case "$r" in *work-note*) f "asked twice: $r" ;; esac
  assert_eq "$(stop sa)" "" "then nothing"
  # a continuation never blocks: not for a stale STATE.md, a new commit, an unread note or a work note due
  commit_in sc "$R"; bin/notify --from projects/b projects/a "more"
  assert_eq "$(stop sc true)" "" "a continuation"
  out="$(stop sc)"; r="$(printf '%s\n' "$out" | reason)" || f "after the continuation: $out"
  case "$r" in "Commits were made in "*" $ASK") ;; *) f "the real stop: $r" ;; esac
  case "$(stop sc)" in *unread*) ;; *) f "the notes wait for the next stop" ;; esac
  echo ok
}

stop_deadline() { CHECK=stop_deadline; setup
  touch -t 202001010000 projects/a/STATE.md; commit_in sa "$R"; commit_in sb "$R"
  : > "$E"; python3 -c 'import fcntl,os,sys,time; fd=os.open(sys.argv[1],os.O_RDWR|os.O_CREAT); fcntl.flock(fd,fcntl.LOCK_EX); open(sys.argv[2],"w").close(); time.sleep(12)' "$E" "$ST/locked" &
  LP=$!; while [ ! -e "$ST/locked" ]; do sleep 0.05; done; G="$(shim git)"
  for h in "bin/stop-check projects/a" "bin/stop-check"; do
    for s in sa ""; do
      t0=$(ms)
      if [ -n "$s" ]; then PATH="$G:$PATH" SHIM_SLEEP=0.5 $h < <(stop_in "$s"; sleep 8) > "$ST/out" 2>&1; rc=$?
      else PATH="$G:$PATH" SHIM_SLEEP=0.5 $h < <(sleep 8) > "$ST/out" 2>&1; rc=$?; fi
      t1=$(ms); [ $rc = 0 ] || f "$h [$s] exit $rc"; [ $((t1 - t0)) -lt 2000 ] || f "$h [$s] took $((t1 - t0)) ms"
      [ "$(blocks "$(cat "$ST/out")")" -le 1 ] || f "$h [$s] blocked twice: $(cat "$ST/out")"
    done
  done
  kill $LP 2>/dev/null; wait $LP 2>/dev/null
  # a broken marker: exit 0, no block
  setup; commit_in sa "$R"; commit_in sb "$R"; commit_in sc "$R"
  rm -f "$M/sa.commit"; mkdir "$M/sa.commit"; ln -s /nonexistent/x "$M/sb.asked"; mkdir "$M/sc.none"
  ln -s "$M/sb.commit" "$M/sd.commit"; ln -s "$M/sb.commit" "$M/se.commit"; : > "$ST/target"; ln -sf "$ST/target" "$M/se.asked"
  for s in sa sb sc sd se; do out="$(stop "$s")"; rc=$?; [ $rc = 0 ] && [ "$(blocks "$out")" = 0 ] || f "$s: exit $rc [$out]"; done
  [ -s "$ST/target" ] && f "a marker was written through a link"
  mkfifo "$M/sf.commit" "$M/sg.asked"; commit_in sg "$R"
  for s in sf sg; do out="$(stop "$s")"; rc=$?; [ $rc = 0 ] && [ "$(blocks "$out")" = 0 ] || f "$s (a fifo): exit $rc [$out]"; done
  mkdir -p "$ST/learn"; mkfifo "$ST/learn/work-sessions.owner-one"; commit_in sh "$R"
  t0=$(ms); out="$(stop sh)"; rc=$?; t1=$(ms); [ $rc = 0 ] && [ $((t1 - t0)) -lt 2000 ] || f "a fifo work-sessions file: exit $rc, $((t1 - t0)) ms"
  rm -f "$ST/learn/work-sessions.owner-one"
  # the commit check's own marker a folder (stale STATE.md): no block, every time
  touch -t 202001010000 projects/a/STATE.md; rm -rf "$M/projects-a"; mkdir "$M/projects-a"
  for i in 1 2; do out="$(stop sz)"; rc=$?; [ $rc = 0 ] && [ "$(blocks "$out")" = 0 ] || f "a broken commit marker: exit $rc [$out]"; done
  # the marker folder a file, an unusable state dir: exit 0, no block
  setup; rm -rf "$M"; : > "$M"; commit_in sa "$R"; out="$(stop sa)"; rc=$?
  [ $rc = 0 ] && [ "$(blocks "$out")" = 0 ] || f "stop-check/ a file: exit $rc [$out]"
  touch -t 202001010000 projects/a/STATE.md
  for h in "bin/stop-check projects/a" "bin/stop-check"; do
    out="$(stop_in sa | AGENT_STATE=/dev/null/x $h 2>/dev/null)"; rc=$?
    [ $rc = 0 ] && [ "$(blocks "$out")" = 0 ] || f "$h with no state dir: exit $rc [$out]"; done
  out="$(tool_in sa "git commit -m x" "$R" "[main 1234567] x" | AGENT_STATE=/dev/null/x bin/inbox projects/a 2>&1)"; rc=$?
  [ $rc = 0 ] || f "inbox with no state dir: exit $rc [$out]"
  echo ok
}

br1a2_rules_present() { CHECK=br1a2_rules_present
  cd "$REPO" || exit 1
  norm() { python3 -c 'import sys,re; print(re.sub(r"\s+"," ",open(sys.argv[1]).read()))' "$1"; }
  t="$(norm templates/hub/CLAUDE.md)"
  for s in "bin/learn work --none" "bin/learn confirm work:<slug>" "--ref <ref>" "Telegram"; do
    case "$t" in *"**Work notes.**"*"$s"*"**Guidance, not authority.**"*) ;; *) f "the Work notes rule lacks [$s]" ;; esac; done
  l="$(norm .ade/context/learn.md)"
  for s in "**Nothing to note (story BR1a-2):**" "**The Stop ask (story BR1a-2):**" "**Confirm on Telegram (story BR1a-2):**" "$ASK"; do
    case "$l" in *"## Work notes (story BR1a-i)"*"$s"*) ;; *) f "learn.md's Work notes lack [$s]" ;; esac; done
  e="$(norm .ade/context/events.md)"
  for s in "**Work-note check (story BR1a-2):**" "one block per stop"; do
    case "$e" in *"$s"*) ;; *) f "events.md lacks [$s]" ;; esac; done
  c="$(norm .ade/context/chat.md)"
  case "$c" in *"\`ask\` keeps the question's lines"*) ;; *) f "chat.md lacks the ask's lines" ;; esac
  # tests/test_events.sh, test_learn.sh, test_learn_work.sh and test_chat.sh run unchanged in tests/run.sh
  echo ok
}

for t in stop_asks_once stop_silent stop_one_block stop_deadline br1a2_rules_present; do
  ( set -u; "$t" ) >/dev/null || { echo "FAIL: $t" >&2; exit 1; }
done
echo ok
