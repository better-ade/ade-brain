# U6: `bin/paste-guard` stays the first UserPromptSubmit hook after a settings merge

Status: **Draft** (owner approved the idea, 2026-11-30). Risk: **high** (hooks and permission rules are settings kind,
and a hook that runs before the guard can see a pasted secret first; the build's thorough review plus one adversarial pass,
on the stronger model; at most one fix round). Verification: `bash tests/run.sh` (docs/architecture.md). Depends on U1/U2, P1.

## Today
`tests/test_paste_guard.sh` requires `bin/paste-guard` to be the first UserPromptSubmit hook (`first_guard`). In the field
rehearsal, the merged root `settings.json` had `bin/changes` first, so the test failed on a hub that took the update. The merge
(`merge_event` and `put` in `bin/update.py`) appends or orders by the release's list without a rule that the guard leads.

## The change
After merging a settings file, `merge_event` puts the entries that run `bin/paste-guard` first for the UserPromptSubmit event,
whatever order the hub's file and the release's file had, keeping the rest in their order. Only that one fix is made:
other orderings stay as the merge produced them. A settings change still needs the owner's yes (ADR 0008 rule 7).

## Acceptance criteria (`tests/test_update.sh`, `tests/test_paste_guard.sh`)
1. **guard_first_after_merge**: a hub whose settings list `bin/changes` before `bin/paste-guard` ends the update with the guard first.
2. **guard_added_first**: a hub with no guard receives it as the first UserPromptSubmit hook.
3. **other_order_kept**: the order of the other hooks (and other events) is as the merge gave it.
4. **owner_hook_kept**: an owner's own UserPromptSubmit hook is kept, after the guard.
5. **already_first_unchanged**: a file already right is byte-identical after the merge.
6. **test_paste_guard_passes_in_updated_hub**: `tests/test_paste_guard.sh` passes in a hub after such an update.

## Out of scope
Ordering other events; `.githooks/` changes; the gate's template-only tests (U3).
Unconfirmed: the report also saw `upd_applies` fail for a missing summary line; it may be the rehearsal's environment, so it is
not a story. Reproduce it first.

Source: field report 2026-11-30, item 9.5 (second part).
