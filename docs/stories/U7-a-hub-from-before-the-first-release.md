# U7: a hub copied before the first release finds the commit it came from

Status: **Approved** 2026-12-01 (found 2026-11-30 in a real hub's update). Risk: **high** (the base decides what
counts as the owner's edit; a wrong base turns every template change into a clash; the build's thorough review plus one
adversarial pass, on the stronger model; at most one fix round). Verification: `bash tests/run.sh` (docs/architecture.md).
Depends on U1/U2; read with U4 and U5 (same `match`/`plan` code).

## Today
A hub with no `.ade/template.json` gets its base from `update.py match`, which scores **release tags only**. A hub copied
from the template before v0.9.0 (2026-11-21) matches no tag well, so `match` picks the closest tag and the update stops on
nearly every file. Field case (2026-11-30): a hub copied on 2026-11-02 matched v0.9.0 on 30 of 94 copied files and hit 45
clashes; the template commit it came from (`6cdaca0`) matches 63 of 66, and with that base only 5 files clashed, each a
real edit by the hub. The hub was fixed by hand: `.ade/template.json` with that commit and release `0.0.0`.
The stop message ("Resolve it in your copy, commit, then run bin/update again") can't work here: with the base still
wrong, the same files clash again on the next run.

## The change
- `match` scores every commit on the template's first-parent history up to the newest tag (already fetched with the
  tags), not only the tags. The plan uses the best commit as the base, ranked in this order:
  1. the most copied files whose content equals the hub's (the evidence);
  2. then the fewest copied files the commit has and the hub lacks (a later commit that only adds a file is not the
     hub's: as base, it would make that file look removed by the owner, so it is never added);
  3. then a tagged commit (a commit after a release that changed none of the hub's files is that release);
  4. then the later commit.
- When the best commit is not a tag, the update says so in one line ("This hub came from template commit <short> of
  <date>, before release <next tag>") and records `{"repo","release":"0.0.0","commit":<sha>}`, as U5 does for a tag.
- The stop message says to rerun only once the clash is resolved by taking the release's side or moving the hub's edit
  out of a template-owned file. Keeping the hub's side of a clashed line means the same clash comes back on the next run.

## Acceptance criteria (`tests/test_update.sh`; no network)
1. **pre_release_hub_finds_its_commit**: a hub copied from a commit between two template commits before the first tag gets
   that commit as base, and with no hub edits the plan has no clash.
2. **tagged_hub_unchanged**: a hub copied from a tag still gets that tag (no regression in `match`).
3. **recorded_pre_release_base**: the base commit is recorded with release `0.0.0` and later runs use it without `match`.
4. **stop_message_says_why**: a clash's stop message names the two ways through (take the release's side, or move the
   edit out of the template-owned file).

## Verification
Reviewer, 2026-12-01, on 6ea3fca (branch u7-pre-release-base), risk high.
- `bash tests/run.sh`, first run: rc=1, 60 ok, `FAIL test_browser.sh` ("Alarm clock: 14 bin/browser login ...
  FAIL: login: : got [142] want [0]"). That test depends on timing, and the reviewer's brute-force checks were running
  at the same time. This change does not touch bin/browser.
- `bash tests/run.sh`, rerun with nothing else running: rc=0, 61 ok, 2169 s; tail: `ok test_update.sh`,
  `ok e2e_adopt.sh`, `ok e2e_keys_link.sh`, `ok e2e_keys.sh`, `ok e2e_share.sh`.
- Each AC has a named test in tests/test_update.sh. AC1, AC3 and AC4 fail on origin/main's code. AC2 fails when the
  story's own tie rule ("ties go to the later commit") is used.
- Mutation check: drop the "fewest copied files missing" tie-break and test_update.sh still passes. Without that
  tie-break, a hub copied before an add-only commit with no tag between gets that commit as its base, and the release
  never adds the new file (shown on a small fixture). No test covers this.
- Adversarial pass: on 35 commits of this repo's own history, `match` on an exact copy returns a commit whose copied
  files are identical to it. On 16 hubs with owner edits, the walk gives the same result as a brute-force scoring of
  every commit.
- Result on 6ea3fca: not Done. One fix round: a test for the fewest-missing tie-break, and the story's tie rule
  amended to the order the code uses (needs the owner's ok).

Fix round, reviewer, 2026-12-01, on 5a65446 (worktree clean), no new review round.
- `bash tests/run.sh`, with nothing else running: rc=0, 61 ok, 2218 s; tail: `ok test_work.sh`, `ok e2e_adopt.sh`,
  `ok e2e_keys_link.sh`, `ok e2e_keys.sh`, `ok e2e_share.sh`.
- Mutation check: with the fewest-missing key removed, test_update.sh fails with
  `FAIL: fewest_missing_wins: match: got [c788b4a...] want [9325141...]`.
- Scope: the round changes only bin/update (a 40 to 64 hex recorded commit is reused; the base line names
  .local/template.json), tests/test_update.sh (fewest_missing_wins), .ade/context/template-updates.md and this story
  (the 4-step tie order). All are inside U7.
- Result: Done.
