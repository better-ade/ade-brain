# U1: a hub keeps itself up to date with the template

Status: **Approved** (owner, 2026-11-28: "Auto-apply by default"; an ADR first). Owner's words (2026-11-28), after `ade chat start` failed with "this hub
has no bin/chat; update it" on an older hub: "there needs to be a way to update the template proactively".
Risk: **high** (it rewrites the hub's scripts, hooks and permission settings on every machine): the build's thorough
review plus one adversarial pass, on the stronger model; at most one fix round.
Verification: `bash tests/run.sh` (docs/architecture.md).

## The idea
A hub is a copy of the template, and today it never hears about the template again. With U1 the hub knows which
template release it came from, notices when a newer one is out, tells the owner in plain words, and updates itself
with one yes, without touching anything that is the owner's.

## How it works
1. **The hub knows its release.** `bin/init` records the template release and commit it was made from in
   `.ade/template.json` (names and versions only). An older hub without it is matched to the closest release by its
   files the first time it updates.
2. **Two kinds of files.** The template's: `bin/`, `templates/`, `tests/`, `.ade/rules.md`, the hooks and permission
   rules in `.claude/settings.json`, and the rendered `CLAUDE.md` and `README.md`. The owner's: project folders,
   `journal/`, memory, `STATE.md` files, `hub.conf` values, keys and anything else. An update changes only the
   template's files, adds new `hub.conf` keys with their defaults, and never removes or rewrites an owner's value.
3. **Proactive.** Once a day (the SessionStart hook and the morning briefing, cached; on Telegram too when the chat is
   on), the hub checks the template's latest release and says, when there is one: "This hub is on 1.4.0; 1.6.0 is out
   (Telegram chat, scheduled tasks). Run `bin/update` (or `ade hub update`)." Nothing when up to date or offline.
4. **`bin/update`** shows what changes (files added, changed, removed; the release notes), asks once, then applies it on
   a branch, runs `bin/doctor` and the hub's tests, and commits as the owner with the standard shape. Red: nothing is
   kept, the hub stays as it was, and the owner gets the failing lines.
5. **Owner edits are kept.** A template file the owner changed (say a rule added to `CLAUDE.md`) is merged three ways
   against the release it came from. A clash stops the update and shows both sides; it never overwrites the owner's
   lines.
6. **Auto by default** (owner, 2026-11-28: "Auto-apply by default"). `HUB_UPDATE=auto` is the default: the nightly sync
   applies an update by itself when it has no clash and the checks pass, then tells the owner what changed (session,
   briefing, Telegram). A clash, a red check or a change to permission rules or hooks waits for the owner's yes with
   `bin/update`. `HUB_UPDATE=ask` only tells; `off` stops the check.
7. **Agents cannot run it.** An update rewrites hooks and permission rules, so `bin/update` refuses inside an agent
   session or a scheduled job (except the nightly auto update above, which never changes permission rules or hooks without a yes).

## Acceptance criteria (each named by its test, tests/test_update.sh)
1. **upd_records_release**: `bin/init` writes `.ade/template.json` with the release and commit.
2. **upd_notices**: with a newer release (a local fake template repo), the hook and the briefing print the one line,
   at most once a day; nothing when up to date, offline or `HUB_UPDATE=off`.
3. **upd_applies**: `bin/update` with a yes brings the template's files to the new release; `bin/doctor` and the tests
   pass; one commit in the standard shape.
4. **upd_keeps_owner**: project folders, journal, memory, STATE.md, keys and `hub.conf` values are byte-for-byte the
   same after an update; new `hub.conf` keys get their defaults.
5. **upd_merges_edits**: an owner's line in `CLAUDE.md` survives an update that changes another part of it; a clash
   stops with both sides shown and nothing changed.
6. **upd_red_rolls_back**: a release whose tests fail leaves the hub exactly as it was and prints the failing lines.
7. **upd_old_hub**: a hub made before U1 (no `.ade/template.json`) is matched to its release and updates.
8. **upd_auto**: by default (no `HUB_UPDATE` set) the nightly sync applies a clash-free, green update and tells the
   owner; a clash, a red check or a change to permission rules or hooks waits for a yes; `ask` only tells.
9. **upd_not_agent**: `bin/update` refuses in an agent session or a scheduled job.

## Paired ade-cli story (after this one)
`ade hub update [--all]` runs a hub's `bin/update` (every hub with `--all`), and when a hub lacks a command ade needs,
ade says "this hub is older than <command>; run `ade hub update`" instead of "update it".

## Decisions for the architect (an ADR before the build)
- Where releases come from (ade-brain's GitHub releases and tags, through `gh`) and how a hub is pinned to one.
- The exact list of template-owned paths, kept in one file both `bin/init` and `bin/update` read.

## Out of scope
Updating the projects' own code, ade-method or ade-skills versions (they have their own pins), downgrades.
