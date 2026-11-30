# 0010: Three spaces: the code repo, the team hub and the engagement hub

Status: **Proposed** (owner approved drafting it, 2026-11-30). Owner of the decision: the architect. Related: 0004 (three
repos), 0009 (the `hub/` folder), per-machine values (I1).

## Context
A field engagement put three kinds of material in places they did not belong. A project's code repo received the BMAD runtime
and skills; a hub that was shared with a team held documents meant only for the owner and the engineers on the engagement
(proposals, agreements, compliance papers, decks); and the hub's tracked config carried one machine's absolute paths.
ADR 0004 says where project context lives, but not what a code repo, a team hub and an engagement hub are for, nor how to
tell when a file is in the wrong one. Nothing in ADE names the engagement kind of hub at all.

## Decision (proposed)
There are three spaces, and each file has one right home:
1. **Code repo.** Only what builds, tests, runs and changes the code, plus decision records and `.ade/context/` (ADR 0004).
   No BMAD runtime, no skill output, no proposals, agreements or client documents.
2. **Team hub.** The engineering team's working state: journal, runbooks, monitors, tickets, personas, STATE. It may be
   shared with the whole team.
3. **Engagement hub.** One client engagement, held by the owner and the forward-deployed engineers only: proposals,
   agreements, compliance documents, decks, QA deliverables and client drafts. It is never shared wider than that group by
   default; a share carries the shape, not the content.
A file belongs where its audience is. When unsure, the narrower space wins.
Per-machine values never sit in a tracked file of any space (I1: `.local/hub.conf`).

## Consequences
- `bin/doctor` can warn when a code repo holds files of the other spaces (story N1).
- The template gains an engagement-hub shape (N2) and `ade hub import --share` gains tiers (N3).
- The follow-up stories are **blocked on this ADR's approval**; nothing is built from it while it is Proposed.
- Existing hubs are not moved. A hub's kind is chosen at creation or by the owner afterward.
- Open for the architect: how a hub declares its kind (a `hub.conf` key or a persona), and whether the code repo's
  `.ade/context/` stays there in an engagement (ADR 0004 says yes).
