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
