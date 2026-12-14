# The picker (`bin/choose`, story PK1)

- **Commands:** `bin/choose [--no-open] <file>` writes one page to `.local/choices/<date>-<slug>.html` (hub root,
  gitignored; date is the local day, slug from `title`, else `question`; the same name again is replaced), prints its
  absolute path, and opens it on a Mac (`open`) or on Linux with `DISPLAY`/`WAYLAND_DISPLAY` (`xdg-open`).
  `bin/choose --chat <file>` sends one message with `bin/chat say` and writes no page.
- **Exit codes:** 0 done; 2 the file is refused (one stderr line `choose: refused: <problem>; nothing written|sent`),
  or a usage error; 1 `bin/chat say` did not send.
- **The JSON** (one object, UTF-8, at most 2 MB, no `NaN`/`Infinity`):
  - `question` (text, required), `title` (text, optional), `pick`: `"one"` or `"many"` (required).
  - `options`: 2 to 26 objects. Each: `id` one capital letter, unique; `title` (required); `verdict`; `recommended`
    (true at most once; that option is shown first and tagged, else the JSON order stays); `rows`: `[label, value]`
    text pairs; `pros`, `cons`: lists of text; `source`: `{path, current, diff}` objects (`path` one line, such as
    `templates/hub/CLAUDE.md:76-78`; `current` may be empty for a new file; `diff` required, `+`/`-` lines marked).
  - An option with no `source` must say `"code": false`; otherwise it is refused (every option with code shows it).
  - Unknown keys are ignored.
- **The reply** (the page's Copy reply, pasted back as an ordinary message): `pick B`, `pick B, C` (letter order),
  `pick B. Notes: <note, whitespace folded>`. Nothing is recorded.
- **The chat message:** the question, `<id>. <title>[ (recommended)][: <verdict>]` per option in page order, then
  `Reply with a letter, and a note if you like.` (`pick: many`: "one or more letters"). At most 15 lines, so `--chat`
  refuses more than 13 options. Refused, nothing sent, when any text in the file, as written or decoded, matches
  `events.py secret`, including source the message never holds. Also refused when that check does not answer
  cleanly (exit 1 with nothing on stderr): a crash never reads as "no secret".
- **The page:** self-contained (`templates/choose.html`): CSP `default-src 'none'; style-src 'unsafe-inline';
  script-src 'unsafe-inline'`, no URL, every JSON value as escaped HTML text, none inside the script. The reply
  builder (`reply`, `choose`) sits between `/* reply builder */` markers (tests/test_choose.sh runs it under node).
