# U4: a file the hub never edited is recognised from the release history

Status: **Draft** (owner approved the idea, 2026-11-30). Risk: **high** (it decides which hub files an update
overwrites; the build's thorough review plus one adversarial pass, on the stronger model; at most one fix round).
Verification: `bash tests/run.sh` (docs/architecture.md). Depends on U1/U2 (`bin/update.py`, `plan`/`merge3`).

## Today
`bin/update` calls a hub file unedited only when it equals the recorded base release's copy. A hub whose base was guessed
(`match`) or is a few releases off holds files that are byte-for-byte some older release's, yet look "edited" and clash;
and a file the hub never had (one the template added since) is treated as a clash when something of that name exists.
The field rehearsal stopped on clashes the owner had never made.

## The change
In `plan`:
- A hub file whose blob id appears in **any** release's history of that path (the tags the updater already fetches) counts
  as **unedited**: it is replaced by the new release's file without a merge.
- A path the hub **never had** and the new release adds is an **add**, never a clash. A path that exists in the hub with
  content that is in no release is still the owner's edit, merged three ways as today.
Edited files are never overwritten: only a blob match makes a file unedited.

## Acceptance criteria (`tests/test_update.sh`)
1. **old_release_blob_is_unedited**: a hub file equal to the release before the recorded base is updated with no clash.
2. **edited_file_still_merges**: a file with the owner's edit (in no release) is merged three ways; a real conflict still stops the update.
3. **never_had_is_an_add**: a path the hub lacks and the release adds is added, no clash, listed under "new".
4. **add_over_unrelated_file_is_a_clash**: a path that exists in the hub with content in no release, where the release adds
   the path, stops with both sides shown.
5. **history_missing_degrades**: with no release history reachable, the plan is as before (no file counted unedited).
6. **nothing_written_on_a_clash**: a clash leaves the hub and its branch untouched (ADR 0008 step 4).

## Out of scope
Changing `templates/owned-paths`; hub.conf (never changed); the base guess itself (U5).

Source: field report 2026-11-30, item 9.2.
