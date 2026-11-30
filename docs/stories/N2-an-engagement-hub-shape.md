# N2: the template can make an engagement hub

Status: **Draft, blocked on ADR 0010 approval** (owner approved the idea, 2026-11-30). Risk: **medium** (new template
content and an init option; existing hubs are untouched). Verification: `bash tests/run.sh` (docs/architecture.md).
Paths may move under `hub/` after H1/H2.

## Today
The template makes one kind of hub. An engagement (a client's proposals, agreements, compliance papers, decks, QA
deliverables) was kept in whatever hub was nearest, and then shared with it.

## The change
`bin/init --kind engagement` (default `team`, as today) makes a hub whose folders and persona prompts fit ADR 0010's third
space: folders for proposals, agreements, compliance, decks, QA deliverables and client drafts; a `docs/` note naming the
audience (the owner and the forward-deployed engineers); `hub.conf` `HUB_KIND=engagement`; and the `fde` skills from
ade-skills offered, not installed. `bin/doctor` shows the kind. An engagement hub's `CLAUDE.md` says "not for sharing wider".
The kind is recorded in `.ade/template.json` for `bin/update`.

## Acceptance criteria (`tests/test_init.sh`)
1. **kind_engagement_folders**: `bin/init --kind engagement` creates the engagement folders and a README naming the audience.
2. **default_unchanged**: no `--kind` gives the same hub as today (byte-identical file list).
3. **kind_recorded**: `hub.conf` has `HUB_KIND=engagement`; `bin/doctor` prints it.
4. **no_client_names**: the template files for the kind contain no client, person or host names (`tests/test_root.sh`).
5. **update_keeps_kind**: `bin/update` on an engagement hub does not add team-hub folders.

## Out of scope
Moving an existing hub's files; sharing (N3); the content of the `fde` skills.

Source: field report 2026-11-30, item 4(b). Blocked on ADR 0010.
