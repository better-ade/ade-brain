# U5: the base release is recorded on the first run, even when it ends in a clash

Status: **Draft** (owner approved the idea, 2026-11-30). Risk: **high** (the base decides what counts as the owner's
edit; a wrong base overwrites or conflicts; the build's thorough review plus one adversarial pass, on the stronger
model; at most one fix round). Verification: `bash tests/run.sh` (docs/architecture.md). Depends on U1/U2.

## Today
A hub with no `.ade/template.json` gets a base from `match` (the release whose copied files match the hub's most, ties to the
newer). It is written only when an update finishes. A run that ends in a clash or a red gate writes nothing, so the next run
guesses again, and after the owner fixes half the files the guess can land on a different release: the base flips between
runs and the same file shows different clashes.

## The change
When `match` chooses a base for a hub with no `.ade/template.json`, `bin/update` records it (`{"repo","release","commit"}`,
marked `"guessed": true`) as soon as the plan is shown and the owner says yes to go on, even if the run then stops on a clash
or a red gate. Later runs use the recorded base and do not run `match`. The file is committed on the update branch only
when the update succeeds, but it is **also** kept in `.local/` (not tracked) so a stopped run still remembers it; the
tracked record replaces it on success. A `--rematch` flag drops the remembered base on purpose.

## Acceptance criteria (`tests/test_update.sh`)
1. **base_remembered_after_clash**: a first run that stops on a clash leaves the chosen base in `.local/`; the main branch is untouched.
2. **second_run_same_base**: after the owner edits a file so `match` alone would now pick another release, a re-run still uses the remembered base.
3. **recorded_on_success**: a successful run commits `.ade/template.json` with the real release and removes the `.local/` copy.
4. **rematch_flag**: `bin/update --rematch` runs `match` again and replaces the remembered base.
5. **no_record_without_a_yes**: a run the owner declines records nothing.
6. **hub_with_a_record_unchanged**: a hub that already has `.ade/template.json` never runs `match` and writes no `.local/` copy.

## Out of scope
How `match` ranks releases; U4's blob rule; an update that a person never confirmed.

Source: field report 2026-11-30, item 9.3.
