# TF1: a passed deadline always reads as a timeout

Status: **Approved by the owner, 2026-12-14** ("fix the timeout fallback"). Risk: **high** (a race between processes,
and the 1Password reader depends on it). Review: thorough plus one adversarial pass, at most one fix round.
Verification: `bash tests/run.sh`.

## Why
A Mac without GNU `timeout` uses `_timeout_fallback` (`bin/lib.sh`). It must return 124 when it killed the command.
Its watcher kills the command's children first, then the command. The command often ends as soon as its children do,
while the watcher is still running. The caller then sees a live watcher, takes the command for one that ended in
time, and returns its 143.

Callers read 124 as "no answer in time". With 143, `bin/secret` says 1Password is locked when it only did not answer,
`bin/doctor` and `bin/link` miss their timeout lines, and `tests/test_secret_op.sh` fails now and then on macOS CI
(runs 49227852678 and 49254734972). With 40 runs at once on one Mac, 15 returned 143.

## The change
In `_timeout_fallback`, the watcher's own exit status says who ended the command, not whether the watcher is still
alive:
- The watcher exits 0 only after its sleep ran out and it killed the command. From then on it ignores TERM, so the
  caller cannot stop it halfway.
- The caller stops the watcher, waits for it, and returns 124 when it exited 0, else the command's own status.

## Acceptance criteria (tests in `tests/test_timeout.sh`)
1. `deadline_is_124`: a command that ends as soon as its child is killed returns 124, with a watcher made slow enough
   that the old code always returned 143.
2. `deadline_under_load`: 40 at once, each past its deadline, all return 124.
3. `in_time_keeps_status`: a command that ends in time keeps its exit status (0 and 7) and its output, also with the
   slow watcher, and the caller does not wait for the deadline.
4. `deadline_kills_children`: after the deadline, neither the command nor its child is still running. A command with no
   child is stopped too.
5. `bad_deadline_still_stops`: a time limit `sleep` does not take (a mistyped `MONITOR_TIMEOUT`) ends the command at
   once with 124, as before this story. It never runs without a limit. (Added in the fix round, 2026-12-14.)

## Out of scope
GNU `timeout` and `gtimeout`, which a machine that has them still uses. A command that ignores TERM still holds the
fallback, as before.

## Known edge (accepted in the review)
A command that ends in the last few hundredths of a second before its deadline can read as 124: the limit runs out while
the caller is stopping the watcher. It is a false "did not answer", never a false success.
