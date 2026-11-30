# H2: existing hubs take a `hub/` release (ade-brain 2.0.0)

Status: **Approved** (owner, 2026-11-30: "Approve both"). It depends on H1. ADR 0009 covers it.
Risk: **high**. The updater rewrites every hub's scripts, hooks and permission settings, and this is how all
existing hubs move to the new release. Review: the build's thorough review plus one adversarial pass, on the stronger
model, with at most one fix round.
Verification: `bash tests/run.sh` (docs/architecture.md).

## Today
A 1.1.x hub's own `bin/update.py` reads a release's files from the release root. A release laid out as `hub/` (H1)
has none there, so an old updater must never treat that as "the template deleted every file".

## The change
- `bin/update` reads a release's files from `<release>/hub/` when the release has one. It reads them from the root
  only for a 1.x release.
- A release is applied by the newer of the two updaters, the hub's own or the release's. The new release's updater
  runs only after the gate, and only on what the plan showed.
- The 1.1.1 updater, run against a `hub/` release, stops before writing anything, prints "this release needs a newer
  updater: run `ade update`", and changes nothing.
- ade-cli's `ade update` and the nightly run go through the release's updater, as U2's bootstrap does. ade-cli needs
  no change if A37 already runs `HUB=<hub> <release>/bin/update`, and the build checks that.
- The release is 2.0.0, and its CHANGELOG says how a 1.x hub reaches it.

## Acceptance criteria (tests/test_update.sh)
| AC | Test | Criterion |
|---|---|---|
| 1 | `upd_hub_folder_from_1x` | a hub made from 1.1.1, updated by `HUB=<hub> <2.0.0>/bin/update` with a yes, has 2.0.0's files at the same hub paths, and its owner's edits are merged as today |
| 2 | `upd_hub_folder_old_updater_refuses` | the hub's own 1.1.1 `bin/update`, against a 2.0.0 release, exits non-zero with "needs a newer updater" and leaves the hub byte for byte as it was (no file deleted, no branch, no worktree) |
| 3 | `upd_hub_folder_no_project_files` | after the update, the hub has no `docs/stories`, `.github/` or template `CHANGELOG.md` that it did not have before; files 1.1.1 wrongly copied stay (they are the owner's now), and the summary lists them once as "no longer the template's" |
| 4 | `upd_hub_folder_gate` | U3's gate (the release's tests in a clean checkout of its commit, then `bin/doctor` in the updated hub) runs from `hub/`, and a red gate leaves the hub as it was |
| 5 | `upd_hub_folder_from_2x` | a 2.0.0 hub updated to a 2.0.1 release uses its own updater, with no refusal |
| 6 | `upd_hub_folder_changelog` | CHANGELOG `## 2.0.0` names the layout change and the one command a 1.x hub runs |
| 7 | real hub (recorded by the reviewer) | the F4 check: a real v1.0.0 hub and a 1.1.1 hub in scratch, each updated to a 2.0.0 release built from the branch, are applied, clean, and pass `bin/doctor` |

## Out of scope
- Removing files that 1.1.1 wrongly copied into hubs (they are the owner's).
- Any ade-cli change beyond what the build's A37 check finds necessary. If one is needed, it gets its own ade-cli story.
