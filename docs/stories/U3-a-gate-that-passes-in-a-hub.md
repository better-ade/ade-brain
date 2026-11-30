# U3: the update's checks pass in a real hub

Status: **Done** (2026-11-30, reviewer gate green; was **Approved** (owner, 2026-11-30: "New story U3, then 1.1.1": the pre-apply checks made hub-safe, proven by the
real v1.0.0 hub run going green; U2 and U3 ship together as ade-brain 1.1.1, then ade-cli A37). Depends on U1, U2.
Risk: **high** (the gate decides whether the updater rewrites the hub's scripts, hooks and permission settings): the
build's thorough review plus one adversarial pass, on the stronger model; at most one fix round.
Verification: `bash tests/run.sh` (docs/architecture.md).

## Today
`bin/update`'s gate runs the release's tests inside the hub's worktree. In a real hub they go red, so no update ever
lands (found in U2's review, F4: a hub made by v1.0.0's `bin/init`, 14 of 46 test files red):
1. Some tests read files an update never writes in a hub (`templates/owned-paths` leaves out `.ade/context/**`,
   `docs/**`, `.github/**`, `CHANGELOG.md`), so they check new contract text against the hub's old copies.
2. The tests' helpers (`make_hub` and the like) copy the worktree, so the hub's own folders, journal and settings leak
   into the test hubs (`test_adopt`: the hub's pre-I1 `projects/a` makes `bin/setup` add a third commit).
This hits every hub and every future release that adds a contract or doc, not only old hubs: the nightly
`bin/sync --auto` would wait on a red check for good.

## The change
The gate keeps its two halves, each run where it means something:
- **The release's tests run against the release's own files**: a clean checkout of the release commit being applied
  (the same commit the plan came from), never the hub's worktree, so no template-only file is missing and no hub
  content leaks. The same tests are chosen as today (the changed scripts', `test_root.sh`, `test_update.sh` for a
  settings change; `--full`/`--nightly`: the whole suite).
- **The files merged with the owner's edits are tested too** (owner, 2026-11-30: "Test merged files too"): before the
  release's tests run, every `copied` file the update writes whose merged content in the hub worktree differs from the
  release's is laid over the clean checkout, so the tests run in the release's layout on what the hub actually gets.
  Settings (a hub's root settings carry the model bin/init wrote), template-only files and rendered files stay the
  release's.
- **The tests get none of the owner's environment** but `HOME`: no `HUB`, `AGENT_*` (the state dir among them),
  `CLAUDE_CONFIG_DIR` or `CLAUDE_HOME`.
- **`bin/doctor` runs on the updated hub worktree**, as today: the hub-specific check.
Everything else stays: the plan, the yes, the guards, nothing changed on red, and the journal and ticket lines.

## Acceptance criteria (`tests/test_update.sh`; no network)
| AC | Test | Criterion |
|---|---|---|
| 1 | `upd_gate_template_files` | a hub whose `.ade/context/`, `docs/` or `.github/` copies are older than the release's (a release test checks the new text) takes the update: the gate is green and the hub is updated; those hub copies are unchanged |
| 2 | `upd_gate_no_hub_leak` | a hub with its own folder, journal and settings that would make a copied-hub test fail (a pre-I1 folder, as in F4) takes the update; the test hubs the gate builds hold nothing from the hub, and the tests see none of the owner's `AGENT_*`, `CLAUDE_CONFIG_DIR` or `CLAUDE_HOME` |
| 3 | `upd_gate_still_red` | a release whose own chosen test fails, and a release whose `bin/doctor` fails on the updated hub, are each refused: "The checks are red, so nothing was changed", the hub unchanged, exit 1 (`--nightly`: exit 3 and the wait line) |
| 4 | `upd_gate_same_commit` | the tests run at exactly the commit the plan came from (a tag moved after the plan is refused or runs the planned commit, never the new one); the temporary checkout is removed, Ctrl-C included; no temporary folder for a test: exit 1 before any test runs |
| 5 | `upd_gate_listed` | `.ade/context/template-updates.md` (the gate section), the CHANGELOG's U3 entry (by its content, under whichever heading) and the summary the updater prints say where each half runs and that merged files are tested; in a hub (its own copies of those files) the two file checks are skipped |
| 6 | `upd_gate_tests_merged` | the owner renamed a function in a script and the release calls the old name once more: the merge is clean, the release's own test of that script fails on the merged file, so the gate is red and the hub unchanged (U2's gate caught this; owner, 2026-11-30: "Test merged files too") |
| 7 | `upd_gate_root_settings_release` | the hub's root `.claude/settings.json` (with the model bin/init wrote) is not laid over the release: a release test that the template's settings name no model passes, and the update applies |

## Real-hub check (the reviewer, as U2's F4)
Build a hub with v1.0.0's own `bin/init`, commit it with an upstream, and run `HUB=<hub> <checkout>/bin/update` with the
U2+U3 tree tagged as the release: it is matched to 1.0.0, shown, asked, and **applied** (gate green); the hub then has
`bin/update`, `.ade/template.json`, and its own `bin/doctor` passes. Also a hub made from v1.1.0, updated by its own
`bin/update` (which still runs the tests in its worktree) to the U2+U3 tree tagged v1.1.1: applied the same way. U2's scripts for this are in the session
scratchpad (`f4-scripts/`).

## Out of scope
Changing which tests are chosen; making the tests themselves hub-aware; ade-cli A37; the 1.1.1 release PR.
