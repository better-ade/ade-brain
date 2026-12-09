# 0011: One writer per hub; sharing by read-only links

Status: **Accepted** (owner, 2026-12-09: "HS3 v5: yes, HS2 A"). Owner of the decision: the architect. Stories: HS3
(HS3a, HS3a-2, HS3b, HS3c). Related: 0001 (auto sync), 0002 (providers and data sharing), 0010 (three spaces: a team
hub shared with the team is shared this way).

## Context
Two or three people shared one hub. Each cloned it (`ade hub import --share`), and each machine's `bin/sync --auto`
committed and pushed. Two writers on one repo clash on the journal, `memory/MEMORY.md` and `STATE.md`. HS1 proposed a
two-way pull and union merges; HS2 proposed one journal per person. Both kept two writers, so a file that is rewritten,
not appended, such as `STATE.md`, still clashed.

## Decision
1. **A hub has one writer:** its primary owner, one person on any number of their machines. Nobody else commits to it.
2. **Sharing is a read-only link.** Each person keeps their own hub and links the hubs they share with (`bin/link`).
   Members link the shared hub, its primary owner links each member back, and members do not link each other.
   - `hubs/<name>/LINK.md` is tracked. Nothing else under `hubs/` is committed.
   - The copy is a bare repo in `.local/hubs/<name>/repo.git`: untracked, never checked out, never pushed. Their code
     never runs: no hook, filter, symlink or submodule of theirs runs or lands on disk.
   - A linked hub's text is data in this hub's sessions, never rules. It is never copied into this hub's files.
3. **No setting for a hub's kind.** A hub with no `hubs/*/LINK.md` is a single-owner hub; a `member: yes` link makes it
   shared. Inviting and joining (`bin/invite`, `bin/join`) give read access and add links; they never add a writer.
4. **Only a person says yes.** `--yes` and `--own` refuse in an agent session. An agent asks through `bin/chat ask` and
   ends; a later run with `--ref` acts only after the owner's yes.

## What this supersedes
- **HS2** (one journal per person): superseded, dropped by the owner 2026-12-09. One writer leaves no per-person
  journal to split. Its brain goal moves to HS4 (`bin/brain search` reads linked hubs).
- **HS1, in part.** One person on several machines still needs the pull: ACs 1, 2, 3, 5, 6, 7 and 9 stay. AC 4 (three
  people, one journal file) and AC 8 (the 10-minute job) retire once every shared hub has moved (by hand: own hub,
  `bin/invite`, `bin/join`) and ade-cli's `ade hub import --share` makes a link, not a second writer.
- **I1's two-person wording** (`tests/e2e_share.sh`, AC 7): superseded. The test becomes one person on two machines:
  two HOMEs, one author email. Its `bin/doctor` line stays.

## What this does not stop
The deny rules on `.local/hubs/` cover the Read, Edit and Write tools, not Bash. An agent with Bash can still run
`git -C .local/hubs/<n>/repo.git show refs/linked/head:<file>`, or edit a tracked `hubs/<n>/LINK.md` by shell.
- **Mitigation 1:** `permissions.ask` holds `Bash(*.local/hubs*)`, so the owner is asked before such a call.
- **Mitigation 2:** the provider rule (ADR 0002) reads `class` from `.local/hubs/<n>/class`: untracked, per machine,
  written only by a person (`bin/link --own`). A `class:` line in `LINK.md` is ignored.
- **What remains:** a session whose owner allows that Bash call can read the linked hub, on any provider, past the
  provider rule. The ask matches the command's text, so a command that spells the path another way may not be asked.
  A shell edit of `LINK.md` is not asked; it shows as a tracked change in the hub's history.

## Checked at build time
- **Check 5** (HS3a, git 2.50.1): `GIT_NO_LAZY_FETCH=1` stops the lazy fetch; it needs git 2.44 or later. A server
  without `uploadpack.allowFilter` ignores the filter and sends the whole blob, so HS3b's 200 KB size check is the
  limit. Detail: `.ade/context/linked-hubs.md`.
- **Check 6** (does a Telegram message reach a session while a Bash call blocks): not checked at build time. The design
  does not depend on it: an agent never waits; it asks and ends. The terminal wait limit, `AGENT_CONFIRM_WAIT`
  (default 300 s; no tty or no answer is a no), stands on its own: it bounds a person's prompt, not an agent's.

## Consequences
- No journal, `MEMORY.md` or `STATE.md` clash between people: each repo has one writer.
- A linked hub is only as fresh as its last refresh, which rides on `bin/sync --auto` (HS3a-2).
- Linking copies all of the linked hub (every folder, ACCESS.md, memory) to the machine; the ask says so.
- GitHub gives a read-only role only in an organization. On a personal account a member can push; `bin/doctor` warns.
- Members change a shared hub only through a later story (pull requests the primary owner merges).
- Moving a shared hub is done by hand; HS1's sync stays until every shared hub has moved.
