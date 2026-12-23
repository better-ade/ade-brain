# PA1: the scan reads only with tools the person allowed

Status: **Approved by the owner, 2026-12-12** ("yes please" to building PA1 to PA5 in that order). Epic: `PA-proactive-mode-epic.md`. Risk: **high** (it decides which
tools may read the owner's mail, calendar and docs). Verification: `bash tests/run.sh`.

## Why
A connected tool can read or write: Gmail has `search_threads` and `send_message`, Drive has `read_file_content` and
`trash_file`. The scan (PA2) must be able to read and must never be able to write. Claude Code's headless run denies
every tool that is not on its allow list, so the line is that list. A list the model or an agent made would not be a
line. The person makes it.

## The change
- **`bin/proactive tools`** lists the tools a hub-root session has. The names come from the session's own init
  events (`--input-format stream-json --output-format stream-json`, each `system`/`init` event's `tools`), never from
  the model's text. The connectors load after the first init (measured 2026-12-12: the first init listed 0 connector
  tools, and they were all there at about 4.8 s), so the first init is not enough.
  - **No model turn.** Every prompt it sends is blocked by a `UserPromptSubmit` hook passed with `--settings` (exit
    2), so each result shows `num_turns` 0.
  - **When to read.** It sends one prompt every 1.5 s and takes the tools from the first init that is at least 5 s
    in, has no server `pending`, and whose servers and their states match the previous init's.
  - **Cap.** If nothing settles within 30 s, it exits 1 and lists nothing.
  - **Ending the run.** It kills its own process group only. The agent-session variables are unset for that run, as
    bin/work's launcher does.
  The builder confirms this on a real `claude` and records it.
  Each line shows a tool name, its server, and **proposed** or **not proposed**.
- **Proposed** means the tool's action word (the part after the server's `__`, lowercased) starts with a read verb
  (get, list, search, read, query, find, fetch, show, describe, count) **and** contains no write word **anywhere**,
  even inside a word (send, create, update,
  delete, trash, forward, reply, label, mark, move, share, upload, download, write, add, remove, set, start, stop,
  cancel, trigger, execute, apply, merge, register, purchase, request, complete, authenticate). Built-in tools are
  never listed. The fixed hub read tools (PA2) are not the person's to change.
- **`bin/proactive tools --allow`** adds tools to the confirmed list at `$(state_dir)/proactive/tools`, which is
  outside the repo, one name per line, mode 600. It adds the proposed tools, the proposed tools of one server
  (`--allow --server <server>`), or the names given (`--allow a b c`). It is the person's own:
  - at a terminal it asks y/N;
  - in an agent session it relays through `confirm()` (`bin/lib.sh:1288-1323`): one `bin/chat ask` showing every
    name, grouped by server (`<server>: a, b, c`), exit 3, then the same command with `--ref`. The yes covers exactly
    those names: if the set to add changed before the `--ref` run, the ref is refused.
  - **Long lists.** An ask over 3,500 characters is refused (exit 2), because `bin/chat ask` would cut it. The line
    names `--server` so the person can allow one server at a time.
  - **No `--yes`.** `--yes` is refused (exit 2).
  - **Refused names.** A name that is not one of the listed tools is refused (exit 2). So is one whose action has a
    write word as a whole word: it is split on `_`, `-`, `.` and camelCase, so `getAndDelete` is refused. A hand-given
    name may contain a write word inside a word (`list_labels`): the person chose it by name.
- **`bin/proactive tools --forget [names]`** removes those names, or every name, with the same confirmation.
- **New tools.** A proposed tool that is not on a non-empty list is marked **new**.
- **The list is guarded** like the learn store: both settings files get `ask` rules for `Bash(*bin/proactive tools*)`
  and `Edit`/`Write` of `~/.agent-hub/**/proactive/**` (the pattern at `templates/folder-settings.json`, `ask`, the
  `learn/**` lines).
- `.ade/context/proactive.md` (new) records the list's file, its format and the two word lists.

## Acceptance criteria (tests in `tests/test_proactive_tools.sh`)
1. `tools_from_init`: the names come from a fake init event; text in the model's reply is never read as a tool name.
2. `tools_proposed`: read-verb tools are proposed; any write word (including `get_and_delete`) is not; built-ins are not listed.
3. `tools_allow_terminal`: `--allow` asks y/N; only y or yes writes the file (mode 600), and anything else writes nothing.
4. `tools_allow_agent`: in an agent session, `--allow` sends one ask (fake bin/chat), exits 3 and writes nothing until
   the same command with an approved `--ref`. A denied or reused ref writes nothing.
5. `tools_allow_refuses_write`: a hand-given write tool or an unknown name exits 2, and the file is unchanged.
6. `tools_forget`: `--forget` empties the list, and `--forget a` removes only a, each after the same confirmation.
7. `tools_guarded`: both settings files hold the new `ask` rules (as `tests/test_learn_work.sh` checks the learn rules).
8. `tools_no_model_turn`: every run carries the blocking hook in `--settings`; the fake `claude` records no turn, and
   its process group is gone after the read.
9. `tools_waits_for_connectors`: a fake whose first init lists no connectors and whose later one lists their tools
   gives the later tools. A fake that never settles exits 1 within the cap, and nothing is listed.
10. `tools_allow_limits`: an ask over 3,500 characters, `--yes`, and a `--ref` whose set to add changed are each
    refused, and the file is unchanged. `--allow --server S` adds only S's proposed tools.

## Out of scope
The scan itself (PA2). A tool whose name lies (a `get_` tool that writes) is the residual risk: the person's
confirmation is the line, and the doc says so.

## Amended 2026-12-12 (coordinator, before any code)
The builder found that the first init lists no connector tools. This amendment changes how the names are read; the
story's intent is the same. It also settles these choices:
- substring write words for proposing, whole-word ones for hand-given names;
- `--allow` adds and is tied to its names;
- no `--yes`;
- the 3,500-character ask limit, and `--server`;
- **new** marks tools not yet on the list.

## Fix round, 2026-12-14 (after the thorough and adversarial reviews)
What is proposed changed (approved by the owner 2026-12-14). Where "The change" above
lists the words, this note is the current text; the criteria stand.
- `query` and `fetch` are no longer read verbs: both can carry a write.
- The first **whole word** must be a read verb (`getaway_book` is not), and an action with `__` in it is not proposed.
- New **words that may write**: insert, edit, modify, replace, archive, save, post, publish, clear, revoke, invite,
  approve, submit, rename, copy, import, export, book, pay, accept, decline, drop, subscribe, run, erase, refund, deploy. A tool with one
  anywhere is not proposed. The person may still allow it by name, on their yes.

Fixed, with a test for each:
- The end of the read works on macOS's own python3 (3.9), and a signal to the reader ends claude too.
- The hub is the script's own: `HUB` and `CDPATH` are dropped.
- The list is written under a lock. A link at the lock, or a list that is not UTF-8, is refused.
- The over-limit refusal gives advice that works for `--server`, for names and for `--forget`.

The ask rules are wider (approved by the owner 2026-12-14). Both settings files add `Bash(*/proactive *tools*)`,
`Bash(*ade proactive*tools*)` and `Bash(*.agent-hub/*proactive*)`, which catch `./proactive tools`, a quoted `tools`,
`ade proactive tools` and a copy into the list's folder. They are still patterns over a command's text, so they cannot
stop a command built from variables.
