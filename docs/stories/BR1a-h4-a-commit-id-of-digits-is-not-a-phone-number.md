# BR1a-h4: a commit id made of digits is not a phone number

Status: **In review (2026-12-14)**. A bug found by CI: `tests/test_learn_work.sh` (`br1_source`) failed at random with
"refused a good source commit:acme-code@396605248867".

Risk: **high**. It changes which text the phone-number check reads in a work note's source (personal data).
Review: thorough plus one adversarial pass. Verification: `bash tests/run.sh` (docs/architecture.md).

**Threat model:** BR1a-h's, unchanged. The checks stay patterns, not a parser; the person's confirmation remains the
last guard.

## Why
`bin/learn work` runs the phone patterns over the whole source. Git ids are random hex, so some read as a phone number:
- cut to 12 characters, all digits: (10/16)^12, about 1 id in 280 (`\d{10,15}` in `PHONES`). Also any 10 to 15 digits.
- starting `00` with nine more digits, at any length, the full id too: about 1 in 17,000 (the `00` pattern has no end).

The agent's good source is refused, and CI fails at random, because the test commits get a new id on every run.

## The change
`PHONES` does not change. The id of a commit source is checked against git instead of against the patterns.

1. `bin/learncheck.py`: `source_value(src)` is `work_value` without the id when the whole source is `commit:<id>` or
   `commit:<repo>@<id>` (7 to 40 hex characters). The repo name is still checked, and so is any other source, whole.
   `parse_work` uses it for `source`.
2. `bin/learn.py`, `cmd_work`: the source as typed and the source as stored go through `source_value`.
3. What an `@` and digits could hide: nothing new is stored. `commit_source` (unchanged) accepts an id only when git
   resolves it to one commit of this scope's checkouts whose full id starts with it, and stores that full id, never the
   typed one. A phone number there is refused as "a commit found in none of this scope's code checkouts", even when a
   tag has that name. `confirm` resolves the stored id again.
4. The contract: the Sources part of `.ade/context/learn.md`.

## Acceptance criteria (`tests/test_learn_work.sh`)
The commits are written from fixed bytes, so their ids never change: `415620648097a78b...` and `009094134084d48a...`.
1. **h4_digit_commit_ids**: each, cut to 12 (with and without the repo) and to 10, and in full, is stored as
   `commit:acme-code@<full id>`, loads, and can be confirmed.
2. **h4_phones_still_refused**: digits that are no commit of the scope's checkouts are refused, including a tag's name
   and another folder's commit. A phone number as the repo name, after the id, with a `+` or brackets after the `@`, or
   in a path is refused as a phone number. So are the same commit's digits in the note, or in a source without `commit:`.
3. `br1_source`, `br1_checks` and `tests/test_learncheck.sh` pass unchanged.

## Stated limits
A work-note file written by hand with a 40-character id that is no commit, and starts `00` and nine digits, now counts
as waiting instead of not loadable. `confirm` still never offers it.

## Out of scope
- The phone patterns themselves, and commit ids written in a note's text (still refused when they read as a number).

## Verification
The reviewer's run and the high-risk review are recorded here.
