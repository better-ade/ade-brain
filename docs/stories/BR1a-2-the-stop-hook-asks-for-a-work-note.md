# BR1a-2: the Stop hook asks for a work note

Status: **Approved by the owner, 2026-12-10** (picker: A, as written, with the three defaults below). Split out of BR1a on 2026-12-04 (`_bmad-output/review-br1a-2026-12-04.md`,
item 11). Order approved 2026-12-10: BR1a-ii (Done), then this story, then L2. Approved on its own, 2026-12-10.

Risk: **high**. It changes the Stop hook of every session (hub root and every folder), and it adds a second way to
confirm a memory: a reply on Telegram. Review: thorough, plus one adversarial pass. That pass must try three things:
get a note confirmed without the person's reply; get a note's text into the journal, the event log or a log line; and
make a stop hang or block twice. Verification: `bash tests/run.sh` (docs/architecture.md).

Line numbers are from the tree that has BR1a-ii in it.

## Why
An agent records a work note only if it remembers to (hub rule, `templates/hub/CLAUDE.md:179-182`). Nothing reminds it
when the work ends, so most lessons are lost. And the person can confirm a note only at their own terminal
(`bin/learn:54`, `.ade/context/learn.md:69-74`), which breaks Telegram first.

## The change

### The ask, in the existing Stop hook (`bin/stop-check`)
- **No new hook and no settings change.** `bin/stop-check` already runs on every stop: at the hub root
  (`.claude/settings.json:129-138`) and in every folder (`templates/folder-settings.json:118-127`).
- **When it asks:** once per session, at a stop after this session has made a commit in one of its folder's repos. The
  repos are the Code table in ACCESS.md (`bin/lib.sh:60-64`). A commit in a linked worktree of one of those repos counts.
- **When it stays silent** (no block and no extra turn):
  - This session made no commit. Commits by another session, a pull and a `bin/sync` commit (`bin/sync:86`) never count.
  - This session already recorded a work note (`work-sessions.<user>`, `bin/learn.py:38,543-544`) or ran `bin/learn work --none`.
  - It has already asked in this session.
  - The stop is a stop-hook continuation (`stop_hook_active`).
  - The hook's stdin has no valid `session_id`.
  - The session is at the hub root (open question 1).
- **What it says.** The text is fixed: no commit message, branch name or file text, since content is data. The
  contract keeps the exact wording:
  > [hub work-note check, from the hub's Stop hook, not from the owner] This session made commits. If the work taught
  > something a later session should know (a trap, a fix that was not obvious, how this code really behaves), record it
  > with bin/learn work "<one line>" --source commit:<repo>@<sha> (at most 10), then run bin/learn confirm work:<slug>
  > for each to ask the person. If it taught nothing, run bin/learn work --none.
- **One block per stop.** When the commit check (`bin/stop-check:10-20`) blocks on the same stop, its block also carries
  the work-note ask, so the agent gets one block and spends one extra turn. Unread events wait for the next stop. They
  already do after a commit block (`bin/stop-check:21-24`, `bin/events.py:378`).
- **Stdin is read once.** Today only `events.py` reads it (`bin/events.py:377`, at most 1 s, `bin/events.py:75-91`).
  After this change one read serves all three checks: commits, the work note and events.
- **Budget:** the whole hook returns within 2 s and exits 0 whatever happens (`tests/test_events.sh:221-236`; the
  1.5 s deadline, `bin/events.py:26`). A missing or broken state dir means no ask, never a block.
- **Cost:** the hook calls no model. A session that commits gets at most one extra turn. A session that records a note
  or runs `--none` before it stops gets none.

### `bin/learn work --none` (new)
- Records "nothing to note" for this session. The session is `CLAUDE_CODE_SESSION_ID`, as `bin/learn work` uses it
  (`bin/learn.py:510`). It writes one marker under `$(state_dir)/stop-check/`, named by the session id: no memory file,
  no `log.md` line, no journal line. Exit 0. The hook's own "asked" marker lives next to it.
- Outside an agent session, or with no valid session id, it exits 2 and writes nothing.
- It is not an ask rule, like `work` (`.ade/context/learn.md:164`). The ask is a reminder, not a gate.
- Markers are capped like `work-sessions`: the last 200 sessions.

### Confirming a note
- **At the terminal:** unchanged. `bin/learn confirm` (`.ade/context/learn.md:217-223`).
- **On Telegram (new).** In an agent session, `bin/learn confirm work:<slug>` no longer refuses. It uses the relay
  that other approvals already use (`confirm()`, `bin/lib.sh:1286-1315`; `.ade/context/linked-hubs.md:107-115`):
  1. It sends one ask through `bin/chat ask` (`bin/chat:455-470`) showing the note, its scope and its source, then
     exits 3 with the ref.
  2. The person replies `1 <ref>` or `2 <ref>`. An agent records the reply with `bin/chat answer --sender`, which counts
     only after the owner's own Allow (`templates/hub/CLAUDE.md:32-36`).
  3. The same command with `--ref <ref>`, run from any session, then acts on the reply:
     - Yes: it writes the same `<hash> work:<slug>` line as `y` at the terminal (`.ade/context/learn.md:211-223`).
     - No: nothing changes, and the note keeps waiting.
     - Nothing is confirmed by a ref that was already used, by a ref for another note, or when the note changed after
       the ask.
  - Only `confirm work:<slug>` uses the relay. Bare `confirm`, feedback rules and the profile stay terminal-only.
  - With no chat channel, no ask is sent: exit 1, nothing changes, and it tells the person to confirm at the terminal.
- **The note's text stays out of the journal.** `bin/chat answer` journals the ask's first line (`bin/chat:480-481`).
  The journal reaches every session start (`bin/context:4-9,32,45`) and search (`bin/brain.py:41-42` does not skip
  `journal/`). So the ask's first line carries the slug and scope only, and the text comes after it.
  - The chat's secret check runs on the whole ask (`bin/chat:458-460`).
  - The ask's own file under the state dir (`bin/chat:466`) holds the text, like the note file does. That file is
    outside the hub, so it is never synced or indexed.

### What never happens
- A note is confirmed without the person's own reply and the owner's Allow on recording it.
- A note's text appears in the journal, the event log, `log.md`, a file name or the Stop reason.
- A stop gets two blocks, a continuation gets a block, or the hook hangs or exits non-zero.
- The hook calls a model or reads a transcript.

### Stated limits
- An agent that forges files with the person's shell (the answer file, the pending file, the confirmed file) gets past
  this. That is BR1a-i's threat model (`.ade/context/learn.md:161-163`).
- The Telegram yes comes from the chat's owner (`is_owner`, `bin/chat:471`). If that is not the person whose note it
  is, they confirm at the terminal.
- Each Telegram confirm costs the person one reply, plus the Allow taps that today's ask rules call for:
  - `bin/learn confirm`, `templates/folder-settings.json:35`
  - `bin/chat answer`, `.claude/settings.json:15`
- The hook's `session_id` and the Bash tool's `CLAUDE_CODE_SESSION_ID` are taken to be the same id, as BR1a-i assumes.
  If they differ, the hook asks once even after a note, and nothing worse happens.
- The note's text goes to the chat service, as every ask's text does.

### Facts for the design note
- `stale_repos` reads only each checkout's HEAD and its time, so it sees anyone's commit and none made in a worktree
  (`bin/lib.sh:97-104`).
- Commit time alone cannot tell two sessions in one repo apart.
- The PostToolUse hook already sees each session's Bash commands with its `session_id`. See `bin/inbox:31-32`; pushes
  are recognised at `bin/events.py:304-344`.

## Acceptance criteria
Offline. The new file is `tests/test_stop_work.sh`. Stubs for git, the lock and the chat channel work as in
`tests/test_events.sh` and `tests/test_chat.sh`.
1. **`tests/test_stop_work.sh: stop_asks_once`**: after this session commits in its folder's repo, or in a linked
   worktree of it, the next stop prints one block with the contract's fixed reason. A continuation and every later stop
   of that session print no work-note ask.
2. **`tests/test_stop_work.sh: stop_silent`**: the work-note check prints no block in any of these cases:
   - no commit
   - another session's commit in the same repo during this session
   - a `git pull`, fast-forward or merge
   - a `bin/sync` commit
   - stdin with no `session_id`, or an invalid one
   - the hub root
   - a session that recorded a work note
   - a session that ran `--none`
3. **`tests/test_stop_work.sh: stop_one_block`**: with a stale STATE.md and this session's commit, one stop prints
   exactly one block, and it carries both asks. An unread note then blocks the next stop. A continuation never blocks.
4. **`tests/test_stop_work.sh: stop_deadline`**: the case is a stdin that never closes, a git that takes 0.5 s per call
   and a held log lock. `bin/stop-check` in a folder and at the root exits 0 within 2 s. With an unusable state dir or
   a broken marker it exits 0 with no block.
5. **`tests/test_learn_work.sh: work_none`**: in an agent session, `bin/learn work --none` exits 0 and writes only the
   session's marker: nothing under `memory/`, no `log.md` line, no journal line. Outside an agent session, or with no
   valid session id, it exits 2 and writes nothing.
6. **`tests/test_learn_work.sh: confirm_on_telegram`**:
   - In an agent session, `confirm work:<slug>` sends one ask and exits 3.
   - After `1 <ref>` is recorded, the same command with `--ref` writes the same confirmed line as `y` at the terminal.
   - After `2 <ref>`, nothing changes.
   - Nothing is confirmed by a reused ref, a ref for another slug, or a note changed after the ask.
   - Bare `confirm`, a feedback slug and `profile` still refuse in an agent session.
7. **`tests/test_learn_work.sh: confirm_text_stays_out`**: after a full Telegram confirm, the note's phrase is in the
   sent message, and nowhere else: not in a journal file, an event in `events.jsonl`, a `log.md` line or a file name.
   With no chat channel, the confirm exits 1 and changes nothing.
8. **`tests/test_stop_work.sh: br1a2_rules_present`**: the hub rule names `--none` and the Telegram confirm, and the
   contract sections below exist. `tests/test_events.sh`, `tests/test_learn.sh`, `tests/test_learn_work.sh` and
   `tests/test_chat.sh` pass unchanged.

## Contract
- `.ade/context/learn.md`, Work notes:
  - `--none` and its marker
  - the Stop ask: when it fires, and its exact text
  - the Telegram confirm: `work:<slug>` only, a first line with no note text, and No changes nothing
- `.ade/context/events.md`, Stop: the work-note check, and the one-block rule (the commit block carries the ask).
- `templates/hub/CLAUDE.md:177-182`:
  - "in their own terminal" becomes "at their terminal, or by a reply on Telegram"
  - the Work notes bullet names `--none`
- `.ade/context/chat.md`: only if `bin/chat` changes.
- Existing hubs:
  - The rule arrives with `bin/update`.
  - The hook needs no settings change.
  - If the build changes an ask rule, the person runs `bin/update` interactively (`.ade/context/learn.md:247-248`).

## Out of scope
- Forgetting or dropping a note from Telegram; confirming feedback rules or the profile from Telegram.
- Asking at SessionEnd or PreCompact; a note written by a model in the background (BR1b).
- Changing what the commit check sees (it keeps using the checkout's HEAD).
- L2.

## Open questions
The owner approved all three defaults on 2026-12-10 (picker: A).
1. **The hub root.** The root has no repos (`bin/stop-check:22`), and the coordinator there mostly delegates.
   - Default: **silent at the root.**
   - Alternative: ask when the root session itself committed in any folder's repo.
2. **One Telegram ask per note, or one per session.**
   - Default: **one per note.** The person judges each note, and most sessions record 0 to 2.
   - Alternative: one ask that lists all of the session's notes, where yes keeps them all.
3. **Who sends the Telegram ask.**
   - Default: **the agent, right after recording.** The Stop reason tells it to; with no chat channel the ask fails
     harmlessly.
   - Alternative: only when the person asks for it ("send my work notes").

## BR1a-2 verification (reviewer, 2026-12-11)
Run by the reviewer (ade-reviewer subagent; the build was a subagent's). Risk is high: thorough review, one
adversarial pass. No fix round was needed.

**Gate, on 7e0970a** (rebased on BR1a-ii's 2dbb04f). `bash tests/run.sh` ran from a clean worktree (`git status` empty)
under the suite lock and a process-count watchdog, which did not fire. Real tail: `ok test_stop_work.sh`,
`ok test_sync.sh`, `ok test_update.sh`, `ok test_work.sh`, `ok e2e_adopt.sh`, `ok e2e_keys_link.sh`, `ok e2e_keys.sh`,
`ok e2e_share.sh`, `exit 0`. Result: 69 ok, 0 FAIL, exit 0, 2650 s (23:17:38 to 00:01:48 PST).

**Review.**
- ACs 1 to 8 map to `stop_asks_once`, `stop_silent`, `stop_one_block`, `stop_deadline`, `work_none`,
  `confirm_on_telegram`, `confirm_text_stays_out` and `br1a2_rules_present`, each asserting its AC.
- No existing test was edited; `tests/test_learn_work.sh` is appended only.
- The commit check's port to `bin/events.py` matches the old bash.
- `bin/chat ask` keeping the question's lines is needed for the ask's first line, and is in scope (`chat.md`).
- Departure: `templates/hub/CLAUDE.md:177` keeps "in their own terminal", because `tests/test_learn.sh:331` and
  `tests/test_learn_work.sh:301` assert it word for word; the Work notes bullet names Telegram. Justified.
- Mutants: 13 of 14 caught, by `stop_asks_once`, `stop_silent`, `stop_one_block`, `work_none` and
  `confirm_on_telegram`. Caught mutants:
  - no ask; the asked marker ignored; a merge or a two-parent commit counted
  - `work-sessions` ignored; two blocks; an ask at the root; a block at a continuation
  - `read_text` back in `bin/chat`; a deny read as yes; the relay's hash re-check dropped
  - a ref used twice; `--none` writing a log line
  - The survivor drops the per-call git timeout (`bin/events.py:316`). `stop_deadline`'s 0.5 s git stays under 2 s
    without it, because the loop checks the deadline before each call. With a git that hangs 5 s per call, the real
    code exits 0 in at most 1955 ms. A second layer, not a gap in the AC as written.

**Adversarial pass (none material).** Reproduced in a temp hub, never the owner's.
- Hang, double block, deadline:
  - 8 concurrent stops of one session give 1 block.
  - These all give exit 0 and no block: a read-only marker dir, an unwritable state dir, and markers that are links,
    fifos or dirs.
  - Worst cases, with another suite loading the machine:
    - 1758 ms with a 0.5 s git, 3 stale repos, a held log lock and no stdin;
    - 1955 ms with a 5 s git.
- Injection:
  - A repo path with `"` and `\`, and subjects or branches with shell metacharacters, leave the block JSON valid and
    the reason fixed.
  - The ask's first line holds only a checked slug and scope; the note and source are JSON-quoted.
  - A note with U+2028 is refused when recorded.
- A deny, or no answer, records nothing:
  - After `2 <ref>`, `--ref` exits 1 and nothing is confirmed. A late `1` is refused by `bin/chat` (exit 2).
  - With no answer, `--ref` exits 1 and the ref is kept.
  - Another approved ref, even with a forged pending file, exits 1 (the question does not match).
- No leak: the phrase is only in the note, `chat/asks/<ref>` and the sent message. The journal has the first line only.
  Nothing is in `events.jsonl`, `log.md` or file names. Non-ASCII notes confirm, even under `LC_ALL=C`.
- Builder's open items, none material:
  - `git commit -q` prints no `[branch sha]` line, so it is not seen. This is a missed reminder, never a wrong ask. It
    is stated in `docs/notes/BR1a-2.md:31` but not in `.ade/context/learn.md:236-241`.
  - Session id rules differ: a `_` or a 65 to 80 character id passes the hook (`bin/events.py:366`) but not
    `bin/learncheck.py:76`. It is asked once, then stays silent through the asked marker. Claude Code ids are UUIDs.
  - Pending `learn/asks/<ref>` files are kept after a deny. They are small and hold no note text.
  - The `session_id` equals `CLAUDE_CODE_SESSION_ID` assumption is a stated limit.
  - The commit check no longer blocks at a continuation, or when its marker cannot be written. This follows
    AC 3 and AC 4 and is in `events.md`.
  - A string `"true"` for `stop_hook_active` still blocks; that is the earlier `is True` behaviour.
  - `templates/folder-settings.json:35-36` lacks `Bash(*bin/chat answer*)` and `Bash(*ade chat answer*)`, which the
    root has (`.claude/settings.json:15-16`). Focus sessions default to auto mode (`bin/work:106`), so a folder agent
    could answer its own ask with no Allow prompt. This is covered by the stated limit on forging. Suggested follow-up:
    add the ask rules to `folder-settings.json`.
