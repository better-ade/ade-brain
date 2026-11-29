# U2: a release's `bin/update` updates a hub that predates it

Status: **Approved** (owner, 2026-11-29: "this should be automatic"; "All 6 but anyone that pulls the update";
"Approve both"). Depends on U1.
Risk: **high** (the updater rewrites the hub's scripts, hooks and permission settings): the build's thorough review
plus one adversarial pass, on the stronger model; at most one fix round.
Verification: `bash tests/run.sh` (docs/architecture.md).

## Today
A hub made before U1 has no `bin/update`, `bin/update.py` or `templates/owned-paths`, so it can never take a
release: the updater it needs is in the release it cannot get. Every hub made before 1.1.0 is stuck.

## The change
`HUB=<hub> <a release checkout>/bin/update` updates that hub: `bin/update` uses the hub's own `bin/update.py` when it
has one (as today), else the one beside itself. That is the bootstrap ade-cli runs (`ade update` on a hub with no
`bin/update`, ade-cli story A37). Everything else is as U1: a terminal, never an agent session, a yes, the gate, the
hub matched to its release by its files, and a clash or a red gate leaves it exactly as it was.

## Acceptance criteria (`tests/test_update.sh`)
| AC | Test | Criterion |
|---|---|---|
| 1 | `upd_from_outside` | a hub with no `bin/update`, `bin/update.py`, `templates/owned-paths` or `.ade/template.json`, updated by `HUB=<hub> <release>/bin/update` with a yes: matched to its release, updated, and it now has `bin/update` and `.ade/template.json` |
| 2 | `upd_from_outside` | the same hub, answered no: it was asked, says "Nothing changed.", exits 0, and is exactly as it was |
| 3 | `upd_from_outside` | run from outside with no `HUB`: refused (the checkout is a template, not a hub), nothing changed |
| 4 | `upd_from_outside` | review: a hub made from main between 1.0.0 and 1.1.0 (1.1.0's scripts, no updater) is matched to 1.0.0, never called up to date, and updated; `HUB` given as a relative path works |
