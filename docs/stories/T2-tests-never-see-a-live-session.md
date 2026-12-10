# T2: tests never see a live session on the machine

Status: **Approved (2026-12-10)** by the coordinator as a default: it unblocks the reviewer's gate for BR1a-ii and W2.
It changes tests only.

Risk: **low** (tests only). Review: the reviewer's gate. Verification: `bash tests/run.sh` (docs/architecture.md).

## Today
- bin/work refuses a folder whose session is already running. To decide, it runs `ps -axww -o pid=,command=` and looks
  for a claude process with `--remote-control <name>`.
- The tests use a hub folder `projects/demo`. While the owner runs a real hub session started as
  `--remote-control demo`, bin/work in the tests sees that live process. It then exits 3 with "work: demo is already
  running (pid ...)".
- Four suites fail this way: test_ade_open.sh, test_engines.sh, test_providers.sh and test_work.sh. They fail on
  origin/main 532ea7d too. The result depends on what else runs on the machine.

## The change (tests/helpers.sh only)
- `make_hub` puts a `ps` stand-in first on PATH:
  - for the full process list (`-axww` with `-o pid=,command=`), it prints the real list minus every line with
    `--remote-control`, so no live session on the machine is ever seen;
  - for every other call (`ps -p <pid> ...`, used by bin/chat, bin/notify, bin/askpass, bin/dispatch and bin/lib.sh),
    it runs the real `ps` with the same arguments and output.
- test_work.sh's `fake_ps` still comes first on PATH where it is used, so the one-session-per-folder tests still see
  their fake process.
- bin/work and every other bin script stay unchanged.

## Acceptance criteria (`tests/test_helpers_ps.sh`, new)
1. **t2_live_session_hidden:** start a background stand-in process whose command line is
   `claude --remote-control demo` (a script named claude that sleeps). With make_hub's PATH,
   `WORK_DRY=1 bin/work projects/demo` exits 0. Kill the stand-in afterwards.
2. **t2_pid_calls_pass_through:** with make_hub's PATH, `ps -p $$ -o command=` prints the same as the real `ps`.
3. **t2_fake_ps_still_wins:** test_work.sh's refusal test (`fake_ps` with a `--remote-control demo` line, exit 3,
   "already running (pid 4242)") still passes. It is unchanged and runs in the suite.

## Not in this story
- Changing bin/work's check, or the folder name the tests use.
- test_events `hook_deadline`, a timing test that can go over 2 s on a loaded machine (seen once, 2011 ms).

## T2 verification (reviewer, 2026-12-10)
- The first gate on 407b59d was cut off: its ps stand-in called grep through PATH, and test_keys.sh shims every command with one that runs `ps -o command= -p $PPID`, so the two looped and filled the process table. 5ce1d09 makes the stand-in run nothing through PATH and adds t2_no_path_tools.
- Tests checked: t2_live_session_hidden, t2_pid_calls_pass_through, t2_no_path_tools (tests/test_helpers_ps.sh); AC3 is test_work.sh's unchanged `fake_ps` refusal test. The diff from 532ea7d stays within tests/ plus this story.
- `bash tests/run.sh` on 5ce1d09, run under a process-count watchdog (it did not fire): exit 0, 67 ok, 0 FAIL, 2838 s.
