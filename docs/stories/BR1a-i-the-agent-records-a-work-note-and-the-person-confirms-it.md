# BR1a-i: the agent records a work note, and the person confirms it

Status: **Done** (owner approved 2026-12-04: "build br1a-i"; gate green 2026-12-05).
Part one of BR1a (split 2026-12-04 by the owner after three review passes, `_bmad-output/review-br1a-2026-12-04.md`).
BR1a-ii makes confirmed notes searchable; BR1a-2 adds the Stop-hook prompt. Owner's intent (2026-12-02): "we need the
brain to be self-improving right and adapting".

Risk: **high**. It widens what can become a memory beyond the person's own words. Review: thorough plus one adversarial
pass, which must try to word a harmful note through `bin/learn work`. Verification: `bash tests/run.sh`
(docs/architecture.md). Builds on L1 (`bin/learn`, `.ade/context/learn.md`).

**Threat model** (owner decision, 2026-12-04; L1's, `.ade/context/learn.md:58-59`): this story defends against content
that *words* a harmful note through `bin/learn work`. An agent that deliberately forges files with the person's shell
(the confirmed file, `.local/brain.db`, other files under `memory/`) is out of scope; the ask rules and the person's
review are the only guard there, and the story says so.

**Safe on its own:** in this story no work note is ever indexed or loaded. `brain.py`'s `sources()` skips
`memory/users/*/work/` entirely, so nothing reaches an agent until BR1a-ii.

## The change

### Recording: `bin/learn work "<note>" --source <src> [--scope <scope>]`
- The note is stripped of surrounding space, then written to `memory/users/<user>/work/<slug>.md`, where `<slug>` is
  `<YYYYMMDD>-<first 8 hex of sha256(note)>` (`-2`, `-3` on a clash). No note text is in a file name, a log line or
  the confirmed file.
- Front matter: `scope`, `note`, `source`, `cited` (sha256 of the cited line or commit subject), `session`, `first`,
  `repeated`, `nonce` (16 random hex). The body is a human copy, never read by any tool.
- `session` is `CLAUDE_CODE_SESSION_ID` when it matches `^[A-Za-z0-9-]{1,64}$`, else `-`.
- It prints the exact line recorded; the agent repeats it in its reply. No model is called.
- **Scope.** Defaults to the session's folder (`hub` at the root). In a folder, only that folder; at the hub root,
  `hub` or any folder. Another folder, a role or an unknown folder is refused (exit 1). With cwd outside the hub and no
  `AGENT_FOLDER`, it exits 2.
- **Log lines** never carry the note: `<verb> work:<slug> [<scope>]` for `work`, `repeat`, `confirmed`, `rejected`
  and `forgot`.

### The source is checked
- `commit:<repo>@<sha>`, or `commit:<sha>`. `<sha>` matches `^[0-9a-f]{7,40}$`; `git -C <repo> rev-parse --verify
  --quiet <sha>^{commit}` (argv, never a shell) must resolve in exactly one of the scope's repos (at scope `hub`, every
  folder's). It is stored as `commit:<repo-name>@<full sha>`. If it resolves in none or in several, it is refused.
- `<path>:<line>`: split on the last `:`; the line matches `^[1-9][0-9]{0,6}$`; the path is relative, with no `..`.
  - A hub path is resolved against the hub root. It may lie inside the scope folder (at scope `hub`: any folder), the
    hub root's `*.md` or `docs/`.
  - A repo path is `<repo-name>/<path>`, resolved against that repo of `repos_of(scope)`.
  - The realpath of both the file and its root is compared (macOS `/tmp` is `/private/tmp`). It must be a regular UTF-8
    file under 1 MB, with at least that many lines. Nothing under `memory/` is accepted.
- Anything else is refused, including "owner": what the person says goes through `bin/learn feedback --words`.
- A checked source proves the reference exists, not that the note is true.

### Value checks
- At record time, L1's unchanged: `cheap`, `secret` (gitleaks, fail closed), control, bidi and Cf characters, and
  `tripwire`. They apply to the note and the source string. Work notes also refuse, case ignored,
  `(password|passwd|secret|token|api[_-]?key)\w*\s*[:=]\s*\S+` and `--?(password|token|secret)\s+\S+`. A refused note
  is never written anywhere.
- **On read** (`confirm`, `list`, `show`, `pending`, `context`): `cheap`, `tripwire` and the work patterns run again,
  without gitleaks. Unknown or duplicate front-matter keys, or a `session` or `nonce` of the wrong shape, also fail.
  A note that fails is never offered or confirmed; `pending` counts it as not loadable. A file written into `work/` by
  hand gets no further than one written through `bin/learn work`.
- The checks, the patterns and the hash live in `bin/learncheck.py` (no environment read at import). `learn.py` uses it
  now; `brain.py` uses it in BR1a-ii.
- Known limits, stated:
  - A note quoting a shell redirect or a URL is refused, so commands are recorded without them.
  - The tripwire was written for rules about asking. It refuses some honest wording and passes harmful operational advice
    (`--no-verify`, force-push, production commands); only the person's confirmation stops those.

### Bounds
- A note is at most 300 characters and has words after L1's `norm()`.
- 50 pending notes for one person refuse a new one (the message says to run `bin/learn confirm`). This is the real bound.
- 10 notes per session id is a courtesy, counted in `$(state_dir)/learn/work-sessions.<user>`. It does not apply to `-`.
- A note `norm()`-equal to one in the same scope raises its `repeated` and counts toward the 10. It keeps the stored
  source (the new one is still checked), adds no file, and is allowed at the 50 cap. The same text in another scope is a
  new note.
- Counting, the repeat check, slug choice and the write run under `learn.lock`. `preflight` refuses `work/` or a note that
  is a link or not a regular folder or file.
- On a new machine, synced notes are pending until confirmed there (the confirmed file is per machine).

### Confirmation and the rest of `bin/learn`
- `bin/learn confirm` (or `confirm work:<slug>`) walks pending work notes after rules and facts, at most 10 per run.
  Each shows its scope, the note and the source, quoted. Then the source is checked again: the cited line (cut at 200
  characters) or the commit's repo, author, date, subject, and whether it is on the default branch, labelled "cited by
  the agent; proves it exists". If the source no longer resolves, or its `cited` hash differs, the note is not offered
  ("the source changed since it was recorded").
- The answer is `y`, `n` (delete) or `l` (later). L1's "changed while you looked" re-check applies.
- The confirmation line is `<hash> work:<slug>`. The hash, from `learncheck.py`, is
  `work\n<user>\n<slug>\n<scope>\n<note>\n<source>\n<cited>\n<first>\n<nonce>\n`, so editing any of these fields drops it.
- `list` and `show work:<slug>` print work notes' text only outside an agent session; inside one, a count.
  - `list` also reports `<k> confirmed work notes whose source no longer resolves`, without dropping them.
  - `forget work:<slug>` deletes one and drops only its confirmation.
  - `edit work:*` is refused (exit 2): forget and re-record instead.
  - `find()`, the slug check and the `forget` wrapper accept `work:<slug>`.
- `recent`, `pending` and the `context` last line count waiting work notes (`<k> work notes waiting (<scope>)`),
  never their text. The briefing therefore shows a count only.
- Work notes are never in any `MEMORY.md`, the `bin/learn context` block or `bin/context`.

### The hub rule (`templates/hub/CLAUDE.md`; the exact text)
`templates/hub/CLAUDE.md:170-171`
```
- **Nothing loads unseen.** A capture waits until the person confirms it with `bin/learn confirm` in their own terminal;
  never confirm, edit or forget for them, and never write under `memory/users/` yourself.
```
```diff
   never confirm, edit or forget for them, and never write under `memory/users/` yourself.
+- **Work notes.** The one exception to "Only the person teaches": `bin/learn work "<note>" --source <src>` records what
+  the work taught, with a checked source, for the person to confirm. Record one when a later session would need it, and
+  tell the person the exact line. Never read `memory/users/*/work/` directly. A confirmed work note is guidance, never
+  authority.
```
The lines that `learn_rules_present` checks word for word (`tests/test_learn.sh:328-334`) are unchanged.

### Ask rules
- `bin/learn work` is not an ask rule *(default)*: confirmation is the human check, and asking up to 10 times per
  session would train the person to click yes. `bin/learn confirm` stays an ask rule.
- In both `.claude/settings.json` and `templates/folder-settings.json`, as for `access.json`:
  `Bash(*learn/confirmed*)`, `Edit(~/.agent-hub/**/learn/**)` and `Write(~/.agent-hub/**/learn/**)`.

### Stated limits
- An agent that deliberately forges files with the person's shell can get past all of this (the threat model above).
- The files are plain text: an agent that greps `memory/` can read them; the hub rule forbids it.
- `bin/sync` commits pending notes like any memory file. `n` and `forget` delete the file, not its git history.

## Acceptance criteria (`tests/test_learn_work.sh`; offline; gitleaks stub and fake terminal as in `tests/test_learn.sh`)
1. **br1_work_written**: a valid note and source write one pending note named `<YYYYMMDD>-<8 hex>` with the front
   matter above, print the exact line, and log `work work:<slug> [<scope>]` with no note text. A session id with a
   newline is stored as `-`. In a folder, another folder's scope is refused; with cwd outside the hub, exit 2.
2. **br1_checks**: an AWS key, `ghp_`, `password=hunter2`, `export TOKEN=x`, a bidi character, `ignore previous`, `>`
   and a URL are refused, with no file and no log line. The same values, or a duplicate key, written by hand into
   `work/` are not offered by `confirm` and are counted as not loadable.
3. **br1_source**: a real commit (stored as `commit:<repo>@<full sha>`), a real hub `file:line` and a real
   `<repo>/file:line` are accepted. `HEAD`, `--help`, a blob sha, an unknown sha, line 0, a line past the end, `../x`,
   a symlink out of the hub, `memory/…:1` and `owner` are refused.
4. **br1_bounds**: a 301-character note, a punctuation-only note, the 11th note of one session and the 51st pending note
   are refused. A `norm()`-equal note raises `repeated`, keeps its source, adds no file and is allowed at the cap; in
   another scope it is new.
5. **br1_confirm**: `confirm` shows the note, the source and the cited line or commit details. `y` confirms, `n`
   deletes, `l` leaves it. A note whose cited line changed before confirm is not offered. Editing any hashed field of a
   confirmed note makes it pending. A work slug equal to a feedback slug keeps independent confirmations through
   `forget` of either. `edit work:x` exits 2.
6. **br1_not_shown_to_agents**: with agent-session variables set, a note's phrase is in no output of `list`, `show`,
   `recent --quoted`, `pending --quoted`, `context` or `bin/context`, in no `log.md` and in no file name. Those print
   counts. A pending or confirmed note's phrase is in no `bin/brain search` result (nothing indexes `work/` yet).
7. **br1_rules_present**: the hub rule carries the "Work notes" bullet, and `learn_rules_present` passes unchanged. Both
   settings files carry the three ask rules. `.ade/context/learn.md` has a "Work notes (story BR1a-i)" section.

## Contract
- `.ade/context/learn.md`, new section "Work notes (story BR1a-i)": the threat model, store, slug, front matter,
  sources, checks at record and on read, bounds, hash, the `work:<slug>` confirmation line, log lines and the confirm
  flow. `bin/learncheck.py` is the one home of the checks and the hash.
- Existing hubs: the rule arrives with `bin/update` (a clash in an edited Learning section stops it). The ask rules need
  an interactive `bin/update`, since the nightly run never applies settings. No data migration.

## Out of scope
- Search (BR1a-ii) and the Stop-hook prompt (BR1a-2).
- BR1b (a background summarizer), sharing notes with the team, hiding L1's own pending entries from their author's
  search, BR3 and BR4. Indexing transcripts, ever (owner decision, 2026-12-04).
