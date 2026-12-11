# T3: the refresh-lock test always overlaps its two refreshes

Status: **Approved (2026-12-11)** by the owner ("yes approve it"). It changes tests only.

Risk: **low** (tests only). Review: the reviewer's gate. Verification: `bash tests/run.sh` (docs/architecture.md).

## Today
- tests/test_link.sh `hs3a2_lock` starts two `bin/link --refresh` in the background and expects each link fetched
  once: the second refresh finds the refresh lock held and returns without fetching.
- Nothing makes the two overlap. On a loaded runner the second can start after the first has finished; it then
  fetches again, which is right, and the test fails: "two refreshes at once: ana fetched: got [2] want [1]"
  (ci-linux on PR #141, 2026-12-11).

## The change (tests/test_link.sh only)
- `counting_git`: while `$C/hold` exists, each counted fetch also waits on it (at most 30 s).
- `hs3a2_lock`: create `$C/hold`, start the first refresh in the background, wait until it has fetched once (so it
  holds the refresh lock), run the second refresh in the foreground, then remove `$C/hold` and wait for the first.
- The assertions stay as they are: both exit 0, and each link is fetched once.
- bin/link and every other bin script stay unchanged.

## Acceptance criteria
1. **hs3a2_lock** passes, with its assertions unchanged, on macOS and Linux CI.
2. The rest of test_link.sh, which uses `counting_git` without `$C/hold`, passes unchanged.

## Not in this story
- Changing bin/link's refresh lock.

## T3 verification (reviewer, 2026-12-11)

Tests checked:
- Criterion 1, `hs3a2_lock` passes with assertions unchanged: the exits `0 0` and "ana fetched" / "bo fetched" equal 1 are the same `assert_eq` lines. The diff now holds the first refresh inside its first fetch (`$C/hold`) until the second has run, so the two always overlap. The builder showed that removing bin/link's refresh lock makes it fail (got [2] want [1]), so it still catches a missing lock.
- Criterion 2, the rest of test_link.sh: `counting_git` waits only while `$C/hold` exists, and only `hs3a2_lock` creates it; test_link.sh ran ok in the full gate.

Scope: `git show 2c1d53a` touches only tests/test_link.sh (counting_git, hs3a2_lock) and this story. bin/link and every other bin script are unchanged.

Gate: ran on T3 merged with T2 (local, never pushed: 2c1d53a + origin/t2-tests-ignore-live-sessions, commit 01e2a4c in the gate worktree). T2 hides the owner's live `claude --remote-control demo` session from the tests; without it test_ade_open, test_engines, test_providers and test_work fail on any main-based branch on this machine.

    $ bash tests/run.sh      (in ai-agent-hub-template-t3gate)
    exit=0   67 ok, 0 FAIL   2760 s (45:59.90 total)
    ok    test_work.sh ... ok    e2e_share.sh (last line: e2e_share.sh ok)

Result: green. No material finding.
