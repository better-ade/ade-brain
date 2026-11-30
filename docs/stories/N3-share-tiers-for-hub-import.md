# N3: `ade hub import --share` has tiers

Status: **Draft, blocked on ADR 0010 approval** (owner approved the idea, 2026-11-30). Risk: **high** (it decides what of a
hub leaves its owner's hands; the build's thorough review plus one adversarial pass, on the stronger model; at most one fix
round). Verification: `bash tests/run.sh` (docs/architecture.md). Needs an ade-cli follow-up (see Out of scope).

## Today
`bin/adopt --share` (called by `ade hub import --share`) is all or nothing: it changes nothing locally and hands the
whole hub on. The hub that was shared carried documents for the engagement only, and a tracked `hub.conf` with one machine's
absolute paths (`HUB_CLAUDE_CONFIG_DIR`, `HUB_BRAIN_PATHS`), which U1/ADR 0008 never changes in an existing hub.

## The change
`bin/adopt --share` takes a tier: `--tier shape` (the folders, personas, rules and docs, no journal, STATE or documents),
`--tier team` (shape plus team files: runbooks, monitors, tickets) and `--tier all` (as today, only on an explicit flag and a
typed yes). The default is `shape`. A share strips this machine's values: the `machine_conf_keys` (I1) never go into the
share, and a tracked absolute path in `hub.conf` is listed for the owner to move with `bin/setup`. An engagement hub (N2)
cannot share above `shape`. The share lists what it will leave out, then asks.

## Acceptance criteria (`tests/test_adopt.sh`)
1. **default_is_shape**: `--share` with no tier hands on folders, rules and personas only; no journal, STATE or `docs/` documents.
2. **tier_team_adds_team_files**: `--tier team` adds runbooks, monitors and tickets, still no engagement documents.
3. **tier_all_needs_a_yes**: `--tier all` without a typed yes shares nothing.
4. **machine_values_never_shared**: with `HUB_CLAUDE_CONFIG_DIR` tracked in `hub.conf`, the share has no absolute path, and the owner is told.
5. **engagement_hub_capped**: an engagement hub refuses `--tier team` and `--tier all` (exit 2).
6. **plan_lists_what_stays**: the printed plan lists what each tier leaves out, before the yes.

## Out of scope
ade-cli: `ade hub import --share` must pass `--tier` through (a small ade-cli follow-up, as I3 passes the other flags);
rewriting history; moving the absolute paths of an existing hub for the owner (`bin/setup` does that, I1).

Source: field report 2026-11-30, item 4(c) and (d). Blocked on ADR 0010. Item 4(d) alone (`hub.conf` without one machine's
paths) is covered by I1 (`.ade/context/per-machine.md`); the residual is the pre-I1 hub, handled in AC 4.
