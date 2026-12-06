# PK1: a brainstorm ends in a picker

Status: **Approved** (owner, 2026-12-06: "yes the breainstorming looks good", after seeing the mockup). From the
owner's request the same day: "when the user wants to brainstorm - let's make sure we have a good UI (ade themed) html
selection :)". Mockup: https://claude.ai/artifact/7aTXxEkbHYzWGfg6GDYBGu. v1 is A, Copy reply (the mockup's
recommendation; the owner picked no other).

Risk: **medium**. A new local page and one chat message. It involves no secret, sign-in, account or production. Review: the build's
quick review. Verification: `bash tests/run.sh` (docs/architecture.md).

## Why
A brainstorm's options reach the person as a wall of text, and the owner's rule says each option shows its source
and diff. One ADE page per choice puts the options side by side: what each costs and what it changes. The person
picks with one click and pastes one line back. From Telegram, the same options come as one numbered message.

## How it works
1. The agent writes the options as JSON (below) and runs `bin/choose <file>`. It writes one self-contained HTML page
   to `.local/choices/<date>-<slug>.html` (gitignored), prints the path, and opens it where there is a desktop.
   `--no-open` only prints the path.
2. The page shows the ADE look: paper and ink, orange accents, the hexagon mark and the mascot. It works in light and dark
   and at 400 px wide. Each option is a card with its letter, title, verdict, a criteria table, pros and cons, and
   **Source**: each changed file's current lines, headed `path:start-end`, then its diff. The recommended option comes
   first and is tagged. The page holds no recommendation unless the JSON gives one.
3. The person picks one option, or several when `pick` is `many`, with a click or the letter key, and adds an
   optional note. **Copy reply** copies one line: `pick B, C. Notes: <note>`. They paste it in the terminal or in
   Telegram.
4. `bin/choose --chat <file>` sends the same options with `bin/chat say` as one numbered message of at most 15 lines:
   the question, one line per option, and "reply with a letter". It sends no HTML and no source. It refuses, and sends
   nothing, if the text looks like it holds a secret (`events.py secret`, as `bin/chat ask` does).
5. A new hub rule says when to use it (below). While ideas are still coming, there are no menus. The picker is for
   when they converge.

### The JSON
```json
{ "title": "Return path", "question": "How should your pick get back to the agent?", "pick": "one",
  "options": [ { "id": "A", "title": "Copy reply", "verdict": "Paste one line", "recommended": true,
    "rows": [["Opens a port", "No"]], "pros": ["Works on a remote hub"], "cons": ["One paste"],
    "source": [ { "path": "templates/hub/CLAUDE.md:76-78", "current": "…", "diff": "…" } ] } ] }
```
`id` is one capital letter, unique. `pick` is `one` or `many`. `source` may be empty, but only for an option with no
code.

## The changes (source)

`templates/hub/CLAUDE.md:76-78`
```
- **Decide routine choices yourself.** Approve plan checkpoints, pick the next read-only check, make small design calls
  with an obvious pick, and write a draft when one helps; say what you decided in one line and keep going. Still ask
  before production changes, deploys, real sends, new PRs, pushes and the client's own decisions.
```
```diff
 - **Decide routine choices yourself.** Approve plan checkpoints, pick the next read-only check, make small design calls
   with an obvious pick, and write a draft when one helps; say what you decided in one line and keep going. Still ask
   before production changes, deploys, real sends, new PRs, pushes and the client's own decisions.
+- **Brainstorms end in a picker.** When {{OWNER}} asks to brainstorm, or a choice has three or more options or
+  any option with code, write the options as JSON and run `bin/choose <file>`: one ADE page to pick from, each
+  option with its source and diff. From Telegram, `bin/choose --chat <file>` sends one numbered message instead.
+  No menus while ideas are still coming; the picker is for the moment they converge.
```

`templates/hub/README.md:47`
```
| `bin/chat setup`, `bin/chat start\|stop\|status` | the main session on Telegram (paired account only) |
```
```diff
 | `bin/chat setup`, `bin/chat start\|stop\|status` | the main session on Telegram (paired account only) |
+| `bin/choose <file>`, `bin/choose --chat <file>` | a brainstorm's options as one ADE page to pick from (`.local/choices/`), or one numbered Telegram message |
```

New files: `bin/choose` (bash, the commands and opening the page), `bin/choose.py` (it checks the JSON and renders the page;
run with `python3 -I`), `templates/choose.html` (the page shell: CSS and the small script) and `tests/test_choose.sh`.

## Acceptance criteria (each named by its test in `tests/test_choose.sh`)
1. **choose_page**: a valid file gives one page under `.local/choices/` and prints its path. The page loads nothing
   from outside: no `http` URL, no external font, script or image. It carries a CSP meta that allows only inline
   style and script.
2. **choose_escape**: titles, rows, pros, cons, paths and diffs holding `<script>`, `"`, `&` and `</pre>` come out as
   text. No tag from the JSON reaches the page.
3. **choose_order**: the recommended option is first and tagged. Two recommended options are refused. Without one,
   the JSON order stays.
4. **choose_source**: each source shows its `path:start-end` heading, its current lines, then its diff, with added
   and deleted lines marked. An option with code but no source is refused.
5. **choose_reply**: the page's reply builder gives `pick B` for one, `pick B, C` for many in letter order, and
   `pick B. Notes: keep it small` with the note's whitespace folded. With `pick: one`, a second pick replaces the
   first. Run under node, or skipped with a note where node is missing.
6. **choose_bad_input**: malformed JSON, a missing question, fewer than two options, a duplicate or non-letter id,
   more than 26 options, or `pick` not `one`/`many` gives exit 2 and one line naming the problem. Nothing is written.
7. **choose_open**: `--no-open` prints the path and opens nothing (a stub `open`/`xdg-open` is never called). With
   no desktop (no `DISPLAY` on Linux), it prints the path only.
8. **choose_chat**: `--chat` calls a stub `bin/chat say` once, with at most 15 lines: the question, `A.`, `B.` and so on, with
   "(recommended)" on the one, and the reply line. A file whose text holds a secret-looking value exits 2 and the stub
   is never called.
9. **choose_rule**: templates/hub/CLAUDE.md holds the "Brainstorms end in a picker" rule, and templates/hub/README.md
   the `bin/choose` row. `bin/init` renders the rule with the owner's name.
10. **choose_theme**: the page has light and dark colours (`light-dark()` or `prefers-color-scheme`), a
    `prefers-reduced-motion` block that stops the mascot, a viewport meta, and 16 px or larger form fields.

## Out of scope
- B (`bin/choose --wait`, a one-time local listener) and C (a Choices page in `ade web`): later stories if the owner
  picks them.
- Changing the `bmad-brainstorming` skill or `_bmad/custom/` (they come from ade-method; that needs the owner's word
  there).
- Sending the HTML page or a screenshot of it over Telegram.
- Recording the pick anywhere: the reply is an ordinary message.
