# BR1a-2 design note: the Stop hook asks for a work note

- Contracts: `.ade/context/learn.md` (Work notes: `--none`, the Stop ask, the Telegram confirm),
  `.ade/context/events.md` (Stop: the work-note check, the one-block rule), `.ade/context/chat.md` (`ask` keeps lines).
- **Whose commit.** `stale_repos` sees only a checkout's HEAD and its time, so it cannot tell sessions apart or see a
  worktree. The PostToolUse hook already sees each session's Bash calls with its `session_id`, so the commit is noted
  there: `bin/inbox` sends a folder session's call that mentions `commit` and shows git's `[<branch> <sha>]` line to
  `events.py hook-tool`, which checks that the command runs `git commit` (not `--dry-run`) and that the sha is a commit
  in one of the folder's repos with at most one parent. A linked worktree shares its repo's objects, so its commits
  count; a merge (two parents), a pull (no `[... sha]` line), a `bin/sync` commit (`-q`, and the hub's repo) and a
  commit made by hand or by another session do not. `<sid>.commit` holds nothing of the command or its output.
- **One read, one deadline, one block.** The commit check moved from bash into `events.py hook-stop`: one stdin read
  and the 1.5 s deadline now cover the commit check, the work-note ask and events. A 0.5 s git shim in bash before the
  python call would have broken the 2 s budget. When both checks fire, one block carries both reasons; unread notes wait
  for the next stop, as they did after a commit block. `bin/stop-check` keeps its old marker name for the commit check
  (`stop-check/<folder key>`), so existing hubs do not block again on a HEAD they already blocked on.
- **Behaviour changes, on purpose.** The commit check no longer blocks a stop-hook continuation, and it does not block
  when its marker cannot be read or written (that would block every stop). The block JSON is built by `json.dumps`.
- **Once per session.** `<sid>.asked` is created with `O_EXCL` before the block is printed. The ask is silent when
  `work-sessions.<user>` has the session (it recorded a note) or `<sid>.none` exists. Markers are never written or read
  through a link; one that is not a regular file means no ask. The last 200 sessions' markers are kept
  (`events.py prune`, duplicated in `learn.py` for `--none`).
- **Telegram confirm.** The relay copies `confirm()` in `bin/lib.sh`: an ask, exit 3 with the ref, then `--ref` acts on
  `bin/chat asked`. The pending file (`learn/asks/<ref>`) binds the ref to `work:<slug>` and the note's `work_hash`; it
  is removed before anything is confirmed (a ref is used once), and the hash is checked again under `learn.lock`. The
  answer path also checks that bin/chat's own record of the ask is this note's question, so an approved ask about
  something else never confirms a note.
- **Text out of the journal.** `bin/chat answer` journals the ask's first line, and `ask` used to join lines with
  spaces. `ask` now keeps lines (`read_lines`); the first line carries only the slug and scope. Every other caller of
  `ask` (`confirm()` in `bin/lib.sh`) sends one line, so nothing else changes.
- **Stated limits.** A `git commit -q` shows no line and is not seen. The hook's `session_id` and
  `CLAUDE_CODE_SESSION_ID` are taken to be the same id. An agent that forges the pending, ask or answer file with the
  person's shell gets past the relay (BR1a-i's threat model).
- **Departure.** The story asks to change "in their own terminal" in the hub rules to "at their terminal, or by a reply
  on Telegram", but `tests/test_learn.sh` and `tests/test_learn_work.sh` assert that sentence word for word and AC8 says
  they run unchanged. The sentence stays; the Work notes bullet adds the Telegram confirm and `--none`.
