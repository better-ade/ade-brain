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
  tags), not only the tags. The best commit wins; ties go to the later commit. The plan uses that commit as the base.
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
