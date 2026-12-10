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
