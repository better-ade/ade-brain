# SC1: a broken secret check never reads as clean

Status: **Approved** (owner, 2026-12-06: "fix the issues please", on the coordinator's report of the PK1 gate's
findings: `events.py secret` says "no secret" when ST is unset, and a crash in the check reads as clean).
Risk: **high** (the guard that keeps secrets out of the chat). Review: the build's thorough review plus one adversarial
pass on the stronger model; at most one fix round. Verification: `bash tests/run.sh`.

## Today
`events.py secret` exits 0 for "looks like a secret" and 1 for "no secret". Two ways a failure reads as "no secret":

1. With ST unset, `main` returns 1 before it reaches `secret`, so every text is "clean".

`bin/events.py:524-525`
```python
def main(a):
    if not ST: return 1
```
`bin/events.py:550`
```python
    if a[:1] == ["secret"]: return 0 if secret(sys.stdin.read()) else 1   # bin/chat ask: exit 0 = looks like a secret
```

2. `bin/chat ask` refuses only on exit 0. A Python crash exits 1, so the question is sent unchecked. (PK1 fixed the
   same thing in `bin/choose`, commit dfd9a23 on branch pk1-picker.)

`bin/chat:457`
```bash
    printf '%s' "$q" | ev_py secret && { echo "chat: refused: the question looks like it holds a secret; nothing sent" >&2; exit 2; }
```

## The change
```diff
 def main(a):
+    # secret reads stdin only: it needs no state folder, so an unset ST never reads as "no secret" (story SC1)
+    if a[:1] == ["secret"]: return 0 if secret(sys.stdin.read()) else 1   # bin/chat ask, bin/choose: exit 0 = looks like a secret
     if not ST: return 1
@@
-    if a[:1] == ["secret"]: return 0 if secret(sys.stdin.read()) else 1   # bin/chat ask: exit 0 = looks like a secret
```
```diff
-    printf '%s' "$q" | ev_py secret && { echo "chat: refused: the question looks like it holds a secret; nothing sent" >&2; exit 2; }
+    # exit 0 = looks like a secret; exit 1 with nothing on stderr = clean; anything else (a crash) is refused (story SC1)
+    se="$(printf '%s' "$q" | ev_py secret 2>&1 >/dev/null)"; sr=$?
+    [ "$sr" = 0 ] && { echo "chat: refused: the question looks like it holds a secret; nothing sent" >&2; exit 2; }
+    [ "$sr" = 1 ] && [ -z "$se" ] || { echo "chat: refused: the secret check failed (exit $sr); nothing sent" >&2; exit 2; }
```
`.ade/context/events.md` (or the contract that lists `secret`) says both: no ST needed; callers send only on exit 1
with nothing on stderr.

## Acceptance criteria (each named by its test)
1. **secret_without_st** (tests/test_events.sh): with ST unset, a secret-looking text on stdin exits 0 and a plain text
   exits 1.
2. **ask_broken_check** (tests/test_chat.sh): with a `bin/events.py` that crashes, `bin/chat ask` exits 2, says the
   check failed, and sends nothing.
3. **ask_secret** (tests/test_chat.sh, added; approvals_buttons_or_numbered keeps its own secret case): a
   secret-looking question still exits 2 and sends nothing; a plain one is still sent.

## Out of scope
`redact` and every other events.py command; the secret patterns themselves; `bin/choose` (PK1 has its own fix).

## Verification
Reviewer (ade-reviewer subagent), 2026-12-06. Commit a862be4 (over 68da95d), worktree sc1-secret-check, clean tree.
Command: `bash tests/run.sh` (docs/architecture.md), started 13:49:09, finished 14:28:57 (2388 s); another suite
(BR1a-h3) was running in a second worktree at the same time.

Result: **62 ok, 0 FAIL, exit 0.** Last lines of the real output:
```
ok    test_update.sh
ok    test_work.sh
ok    e2e_adopt.sh
ok    e2e_keys_link.sh
ok    e2e_keys.sh
ok    e2e_share.sh
exit=0
```
(`ok    test_chat.sh` and `ok    test_events.sh` are in the run.)

### Each criterion against its test
| AC | Test | What it checks | Fails when broken |
|---|---|---|---|
| 1 | secret_without_st (tests/test_events.sh) | with `env -u ST`: 3 secret texts exit 0; 2 plain texts exit 1 with nothing printed | M1 |
| 2 | ask_broken_check (tests/test_chat.sh) | crash, exit 3, stderr with exit 1, SIGKILL, missing events.py: each exits 2, says "the secret check failed", sends nothing, records no ask | M2, M3, M4, M6 |
| 3 | ask_secret (tests/test_chat.sh) | 3 secret-looking questions exit 2 with the secret refusal, sending and recording nothing; a plain question prints a ref, has empty stderr and is sent | M5, M6, M7 |

### Mutations
Each one ran on a scratch copy (`git archive a862be4`) with a single hunk changed. The worktree was not touched.
- M1 `bin/events.py`: `secret` moved back below `if not ST`. test_events.sh:
  `FAIL: secret_without_st: with ST unset, [<the test's AWS-key-shaped fixture>] exit 1, want 0 (looks like a secret)`
- M2 `bin/chat`: the old line (refuse only on exit 0). ask_broken_check:
  `FAIL: ask with a broken secret check [raise RuntimeError("broken")]: got [0] want [2]`. ask_secret ok (expected).
- M3 `bin/chat`: stderr ignored (`[ "$sr" = 1 ] ||`). ask_broken_check:
  `FAIL: ask with a broken secret check [raise RuntimeError("broken")]: got [0] want [2]`
- M4 `bin/chat`: any non-zero exit counts as clean. ask_broken_check:
  `FAIL: ask with a broken secret check [import sys; sys.exit(3)]: got [0] want [2]`
- M5 `bin/chat`: the exit-0 refusal removed. ask_secret:
  `FAIL: the refusal says why [chat: refused: the secret check failed (exit 0); nothing sent]`
- M6 `bin/chat`: the check never runs (`se=""; sr=1`). ask_secret:
  `FAIL: a secret-looking question [use token=ab12cd34ef?]: got [0] want [2]`. ask_broken_check fails too.
- M7 `bin/chat`: every question refused as a failed check. ask_secret:
  `FAIL: a plain question [chat: refused: the secret check failed (exit 1); nothing sent]`

### Review
The thorough review, then one adversarial pass on the stronger model.
- The diff stays within the story: bin/events.py, the `ask` lines in bin/chat, the two tests, `.ade/context/events.md`
  and `.ade/context/chat.md`. Both contracts are updated and match the code. On this branch the only caller of
  `events.py secret` is `bin/chat ask`, and the shape matches PK1's bin/choose fix (dfd9a23).
- `sr=$?` after `se="$(...)"` holds the pipeline's last status, which is python's. `2>&1 >/dev/null` captures only
  stderr. `A && B || C` refuses when either test fails. Nothing breaks under `set -u`.

The adversarial probes ran on a scratch hub with a fake channel and fake security. None of them got a secret-looking
question sent.
- Refused as a secret: an AWS key; a NUL byte inside a key (bash drops it, so the joined text matches); a key split
  across lines ("password:" then "abc12!"); invalid UTF-8 together with a key under C, latin-1 and UTF-8 locales.
- Refused as a failed check (exit 2): a python3 that crashes with stderr (exit 1), is killed by SIGTERM (143), or
  exits 127; no python3 on PATH (127).
- Refused at stdin (exit 2): an empty question; one with only spaces and newlines.
- Sent as before: a plain question; `%s -n -e \\ $(id)` (quoting holds); `PYTHONWARNINGS=error` (ignored, because of
  `-I`). Checked by hand: `events.py secret` with both ST and H unset gives 0 for a secret and 1 for plain text.

### Findings (none block)
1. **By design, not blocking** (bin/chat:458-460). A check that exits 1 with nothing on stderr reads as clean. So
   does one that prints only newlines to stderr, because `$(...)` strips them. To reproduce, put a python3 on PATH
   that, for `events.py secret`, reads stdin and runs `exit 1` (or `printf '\n\n' >&2; exit 1`). `ask` then exits 0
   and sends. A real Python crash, a signal, or a missing file or interpreter is always refused. Only a planted
   wrapper gets through. Requiring a positive "clean" token on stdout would close this; that is a contract change
   for the owner.
2. **Older than SC1, outside this story** (`read_text`, bin/chat:190). Under a UTF-8 locale, macOS `tr` stops at the
   first invalid byte, so the question is cut there without warning. The cut text is what gets checked and sent, so
   no secret passes. The owner, though, approves a shorter question. Reproduce with
   `printf 'line one ok\nsecond \xff token=ab12cd34ef\n' | LC_ALL=en_US.UTF-8 bin/chat ask`: rc 0, the text sent is
   "line one ok second", and stderr says `tr: Illegal byte sequence`. This could be its own story.
3. **Nit**: a check that exits 0 for a reason other than a secret (an empty events.py, or a stub that exits 0) is
   refused with "looks like it holds a secret" rather than "the check failed". It still fails closed.
4. **Nit**: the bin/events.py:525 comment names `bin/choose`, which only arrives with PK1. The module docstring
   still does not list `secret` (this predates SC1). The contract's "or H" claim is checked by hand, not by a test.

**Done**: the gate is green, every criterion has a test that a mutation makes fail, and no finding blocks.
