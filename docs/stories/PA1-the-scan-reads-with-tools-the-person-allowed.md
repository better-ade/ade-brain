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
  message (`--output-format stream-json`, the `system`/`init` event's `tools`), never from the model's text. The run
  stops at that message, so no model turn is billed; the builder confirms this on a real `claude` and records it.
  Each line shows a tool name, its server, and **proposed** or **not proposed**.
- **Proposed** means the tool's action word (the part after the server's `__`) starts with a read verb (get, list,
  search, read, query, find, fetch, show, describe, count) **and** contains no write word (send, create, update,
  delete, trash, forward, reply, label, mark, move, share, upload, download, write, add, remove, set, start, stop,
  cancel, trigger, execute, apply, merge, register, purchase, request, complete, authenticate). Built-in tools are
  never listed. The fixed hub read tools (PA2) are not the person's to change.
- **`bin/proactive tools --allow`** saves the proposed tools, or the names given (`--allow a b c`), as the confirmed
  list at `$(state_dir)/proactive/tools`. That is outside the repo, one name per line, mode 600. It is the person's own:
  - at a terminal it asks y/N;
  - in an agent session it relays through `confirm()` (`bin/lib.sh:1288-1323`): one `bin/chat ask` showing every
    name, exit 3, then the same command with `--ref`.
  A name that is not one of the listed tools, or that has a write word, is refused (exit 2), even when given by hand.
- **`bin/proactive tools --forget`** empties the list, with the same confirmation.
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
6. `tools_forget`: `--forget` empties the list after the same confirmation.
7. `tools_guarded`: both settings files hold the new `ask` rules (as `tests/test_learn_work.sh` checks the learn rules).
8. `tools_no_model_turn`: the init read stops the fake `claude` before it answers, and no turn is recorded.

## Out of scope
The scan itself (PA2). A tool whose name lies (a `get_` tool that writes) is the residual risk: the person's
confirmation is the line, and the doc says so.

## Open questions (defaults)
1. Should a new connector's tools be offered after the list exists? **Default:** yes. `bin/proactive tools` marks
   them **new**, and nothing joins the list without a confirmation.
