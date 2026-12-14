# TF1: a passed deadline always reads as a timeout

Status: **Done, 2026-12-14** (the reviewer's gate is green on feb9eb1, see Verification). Approved by the owner,
2026-12-14 ("fix the timeout fallback"). Risk: **high** (a race between processes,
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

## Verification
By the reviewer (a subagent that did not build it), 2026-12-14.

**The gate.** `bash tests/run.sh` on feb9eb1, in a clean detached worktree on a Mac without GNU `timeout`: exit 0, 71 ok,
0 FAIL, 3707 s (19:19:52 to 20:21:39), one run, nothing rerun. CI on PR #162 at feb9eb1 (run 49271862117): macOS pass
(41m42s), Linux pass (30m27s). The gate's whole output:

```
ok    test_ade_open.sh
ok    test_adopt.sh
ok    test_agent.sh
ok    test_any_path.sh
ok    test_brain_eval.sh
ok    test_brain_work.sh
ok    test_brain.sh
ok    test_briefing.sh
ok    test_browser.sh
ok    test_changes.sh
ok    test_chat_send.sh
ok    test_chat.sh
ok    test_checkin.sh
ok    test_choose.sh
ok    test_ci.sh
ok    test_console.sh
ok    test_context.sh
ok    test_dispatch.sh
ok    test_doctor.sh
ok    test_engines.sh
ok    test_events.sh
ok    test_focus_imports.sh
ok    test_gemini_real.sh
ok    test_helpers_ps.sh
ok    test_helpers_tmp.sh
ok    test_hub_interface.sh
ok    test_in_hub.sh
ok    test_init.sh
ok    test_keys_link.sh
ok    test_keys_share.sh
ok    test_keys.sh
ok    test_learn_work.sh
ok    test_learn.sh
ok    test_learncheck.sh
ok    test_lib.sh
ok    test_limits.sh
ok    test_link.sh
ok    test_method.sh
ok    test_models.sh
ok    test_monitor.sh
ok    test_new.sh
ok    test_paste_guard.sh
ok    test_platform.sh
ok    test_precommit.sh
ok    test_prodtest.sh
ok    test_providers.sh
ok    test_recover.sh
ok    test_remote.sh
ok    test_report.sh
ok    test_review.sh
ok    test_roles.sh
ok    test_root.sh
ok    test_run_timeout.sh
ok    test_schedule.sh
ok    test_secret_op.sh
ok    test_secret.sh
ok    test_server.sh
ok    test_session_end.sh
ok    test_sessions.sh
ok    test_setup.sh
ok    test_ssh.sh
ok    test_staged_change.sh
ok    test_stop_work.sh
ok    test_sync.sh
ok    test_timeout.sh
ok    test_update.sh
ok    test_work.sh
ok    e2e_adopt.sh
ok    e2e_keys_link.sh
ok    e2e_keys.sh
ok    e2e_share.sh
```

**The review.** High risk: a thorough review plus one adversarial pass on fa73d8e, then one fix round (feb9eb1). No material
finding. Fixed in the round: a limit `sleep` rejects ran the command with no limit (criterion 5), and no check here that a
command with no child is killed (criterion 4). Accepted: the known edge above. Left as it is: a caller that itself ignores
TERM waits until the deadline, as before, and now gets 124 for a command that ended in time (no caller in `bin/` does that);
under `set -e` a command with no child is not killed, as before (no script in `bin/` uses it).

**The criteria.** Each test was run against broken versions of the function, in a scratch copy:

| Criterion | Test | Broken version it catches |
|---|---|---|
| 1 | `deadline_is_124` | the old code |
| 2 | `deadline_under_load` | none shown on its own (see below) |
| 3 | `in_time_keeps_status` | always 124; watcher not stopped; no `-le 128` check |
| 4 | `deadline_kills_children` | children not killed; command not killed |
| 5 | `bad_deadline_still_stops` | the fa73d8e line |

- Criterion 2: the test asserts what the criterion says, but it was never seen to fail by itself, because `deadline_is_124`
  runs first and stops the file on the same bugs. That it catches the old code rests on the builder's count: 11 of 40 runs
  at once returned 143 before the fix.
- The tests can now and then miss a missing `trap '' TERM`: without it the file passed 1 of 12 runs, and with it set after
  the first `pkill`, 1 of 2 (both on fa73d8e). A load spike longer than the slow watcher's 0.5 s is the likely cause, not
  proven.
- Not caught by any of the five tests (tried on fa73d8e): the caller's `kill "$w"` or its `pkill -P "$w"` removed. Without the
  second, a `sleep` would be left until the deadline.

Not checked: the fallback with the real `op` command.
