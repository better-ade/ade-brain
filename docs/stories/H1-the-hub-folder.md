# H1: everything a hub gets lives in `hub/`

Status: **Approved** (owner, 2026-11-30: chose the `hub/` folder, then "Approve both").
It comes after U3 and the 1.1.1 release; ADR 0009 covers the design.
Risk: **high**. It changes what every new hub gets and the settings that hold the hub's permissions. Review: the
build's thorough review plus one adversarial pass, on the stronger model, with at most one fix round.
Verification: `bash tests/run.sh` (docs/architecture.md).

## Today
The template's own project (its stories, session log, ADRs, CHANGELOG and template-only tests) and the hub skeleton
share one root:
- `bin/init` copies all of it into every new hub.
- The hub's hooks in `.claude/settings.json` fire while the template is worked on, and write hub journal files into it.

## The change
- Every file a hub gets moves, with `git mv`, under `hub/` at its hub path. `bin/init` copies `hub/` and only `hub/`.
- The root keeps the template project: `docs/`, `.ade/`, `_bmad-output/`, `CHANGELOG.md`, `VERSION`, `.github/`, and
  the template's tests in `tests/`.
- The root gets its own `.claude/settings.json`, with the template's development permissions and none of the hub's
  hooks.
- `hub/templates/owned-paths` lists paths relative to `hub/`, and drops its exclude lines for project files.
- `bin/update` and H2's compatibility are out of scope: H1 keeps today's updater working against today's releases,
  and H2 makes it read `hub/`.

## Acceptance criteria
| AC | Test | Criterion |
|---|---|---|
| 1 | `hub_folder_init_copies_hub_only` (test_init.sh) | a hub made by `bin/init` has exactly the files under `hub/` (rendered where they are today), and nothing from the root: no `docs/stories`, `.ade/session.md`, `CHANGELOG.md`, `.github/`, root `tests/` |
| 2 | `hub_folder_same_hub` (test_init.sh) | a hub made from the new layout has the same path list as one made from 1.1.1, with the same `--persona`, `--client`, `--owner` and `--folders`, minus the template-project files 1.1.1 wrongly copied; the list of those files is in the test |
| 3 | `hub_folder_every_file_declared` (test_root.sh) | every tracked file is either under `hub/` or one of the root's project paths named in the test; a new top-level file fails until it is placed |
| 4 | `hub_folder_no_hub_hooks_at_root` (test_root.sh) | the root `.claude/settings.json` has none of `hub/.claude/settings.json`'s hooks, and running the template's session-start and compaction hooks writes no `journal/` file at the root |
| 5 | `hub_folder_hub_tests_pass_in_a_hub` (test_init.sh) | `bash tests/run.sh` inside a freshly made hub passes: every test under `hub/tests/` is hub-safe |
| 6 | `hub_folder_root_tests` (run.sh) | the root `tests/run.sh` runs the template's tests and `hub/tests/` against `hub/` as a checkout; neither half runs twice |
| 7 | `hub_folder_owned_paths_relative` (test_update.sh) | every line of `hub/templates/owned-paths` matches a file under `hub/`, and no line names a root project path |
| 8 | `hub_folder_client_neutral` (test_root.sh) | the client-neutral check covers both `hub/` and the root |

## Out of scope
- How a 1.x hub takes a `hub/` release (H2).
- Any change to a hub's own layout.
- The stray `journal/*.md` files already in this checkout. They are the owner's, so they are not deleted: they are
  ignored at the root from H1 on.
