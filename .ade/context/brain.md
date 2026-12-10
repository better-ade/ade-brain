# The brain's score (story BR2)

`bin/brain eval` (in `bin/brain.py`, run through `bin/brain`). Read-only over `.local/brain.db` (opened with
`mode=ro`); no network unless Ollama is configured, exactly as `bin/brain search`. `bin/brain eval` scores the
unfiltered ranking of `search()`: `bin/brain search` prints that ranking after its work-note filter (below), so a work
note out of the search's scope still counts. Tuning the ranking from the score is out of scope (a later story).

## The question set: `memory/brain-eval.md`
Hub content (committed with `memory`); never indexed by `bin/brain index`, or the questions would match themselves.
A Markdown table; lines not starting with `|`, the header row (`question | expected | by`) and the separator row are
ignored. A literal pipe inside a cell is written `\|`:
```
| question | expected | by |
|---|---|---|
| who runs the billing service? | projects/a/STATE.md | owner |
| hero photo rules | projects/b/notes/call.md#Photos | agent |
```
- `by`: `owner` rows are scored. `agent` rows are counted as `waiting`, never scored; the owner confirms one by changing
  `agent` to `owner` by hand. A row that is not three cells, has an empty question or expected, or another `by` is
  counted as `skipped`.
- `expected`: a display path as `bin/brain search` prints it (hub-relative), optionally `:<line>` (the result's line
  must be equal) or `#<heading>` (the result's heading must contain it, case ignored).

## Scores
- A question's rank: the 1-based position of the first matching result in `search(q, n=10)`; none is a miss
  (reciprocal rank 0).
- hit@k: the share of scored questions with rank <= k (k = 1, 5). MRR: the mean of 1/rank. Rounded to 3 places.
- Per folder: a question's folder is the longest `BRAIN_FOLDERS` entry (`folders` in `bin/lib.sh`) that `expected`
  starts with (followed by `/` or `:`), else `(hub)`.
- Misses listed in the output: questions with no rank or a rank above 5, each with its top 3 results.

## Output
- Text: `brain eval: <n> questions; waiting: <k>; skipped: <k>`, an `overall` line and one per folder
  (`hit@1 x  hit@5 x  mrr x  (n)`), then the misses.
- `--json`: `{"n", "hit1", "hit5", "mrr", "waiting", "skipped", "folders": {<folder>: {"n", "hit1", "hit5", "mrr"}},
  "misses": [{"question", "expected", "rank", "top": [{"path", "line", "heading"}]}]}`.
- No eval file or no owner rows: `brain: no questions: memory/brain-eval.md` on stderr (with ` (waiting: <k>)` when
  agent rows wait), exit 1, nothing logged. No index: `brain: no index yet: run bin/brain index`, exit 1. Bad option:
  exit 2.

## History: `.local/brain-eval.log` (local, never committed)
One line per run, every run except `--trend`:
`<UTC ISO time> <hub HEAD, 12 chars, or -> hit1=<x.xxx> hit5=<x.xxx> mrr=<x.xxx> n=<n>`.
`--trend` prints the last 10 lines, newest last.

## `--check` (run by `bin/session-end`)
Reads the last log line before appending its own. When the previous hit@5 minus this run's is more than 0.05, it prints
one line, `brain eval: hit@5 0.80 -> 0.70 (10 questions)`; otherwise nothing (a rise, an equal score, no previous run,
no eval file or no owner rows: exit 0). `bin/session-end` runs it after a successful `bin/brain index`, only when
`memory/brain-eval.md` exists, with `timeout 60`; a printed line becomes one journal line for the session's folder, a
non-zero exit one `bg step failed: brain eval exit <n>` log line. As intended, that journal line is written in the
after-commit steps, outside the sync lock, so it is committed by the `bin/sync --auto` that follows (or by the next
session's commit when auto sync is off). A hung Ollama costs one timeout per run, not one per question: eval shares one
embedder, and its first failure turns the vector side off for the remaining questions.

## Work notes (story BR1a-ii)
A work note (`memory/users/<user>/work/<slug>.md`, story BR1a-i, `.ade/context/learn.md`) is searchable once the person
confirms it. `bin/brain.py` imports the checks and the hash from `bin/learncheck.py`; it does not repeat them.
- **Indexing (`sources()`, `cmd_index`).** A work note is indexed from its front matter only, and only when it is
  confirmed and valid: a top-level `<YYYYMMDD>-<8 hex>[-n].md` in this person's own `work/` (no link on the way, a regular
  file), that passes `parse_work` on read and whose `work_hash` is in the confirmed file. Any other file under a `work/`
  folder (another name, `.txt`, a subfolder) is never a source. Its one section: line 1, heading `Work note (<scope>)`,
  text `<note>` then `Source: <source>`. `cmd_index` checks the note again as it reads it.
- **The confirmed file** is `$(state_dir)/learn/confirmed.<user>`, passed by `bin/brain` as `BRAIN_CONFIRMED`. If it is
  not a readable regular file (missing, a link, a folder, a FIFO), no work note is indexed or shown. `brain.py` only
  reads it: it never writes it and never takes `learn.lock`. Confirming adds a note on the next incremental index;
  forgetting it or dropping its confirmation removes it on the next index. `status` counts the same set.
- **Other people's files.** By the path as written and by realpath, another person's file under `memory/users/` is
  dropped from every walk (the hub, `BRAIN_PATHS`, the checkouts), and from search results. Identity, not spelling,
  decides: a folder above the file that is the same folder (device and inode, links followed) as
  `<hub>/memory/users` counts, however it is spelled (on macOS `<parent>/HUB/Memory/Users` is the hub's), and so does a
  path that reads `memory/users/` below the hub, case ignored. Below it, the file is this person's own only in a folder
  named `<user>` that is the same folder as `<hub>/memory/users/<user>`; a folder that cannot be stat'ed is not their
  own. A work folder is one named `work` (case ignored) or the same folder as `<person>/work`. A file two walks reach
  (the same file: device and inode) is indexed once, under the first walk's path: the hub, then `BRAIN_PATHS` in order,
  then the checkouts. Hardlinks and `AGENT_FOLDER=root` are out of scope.
- **Query time (`cmd_search`).** `cmd_search` rebuilds a work-note row's heading and text from the file, never
  `chunks.text`, and shows it only while its hash is in the confirmed file now; a row under a `work/` folder that is no
  such note is dropped. Only rebuilt rows carry the marker `(work note, recorded <first>)`: first on the line in the text
  output (`(work note, recorded <first>) <path>:1  Work note (<scope>)`, then `    <note> Source: <source>`), and as
  `"marker"` in `--json`. A Markdown file elsewhere with a "Work note" heading has no marker, and a row whose path
  starts with `(work note` is never shown: compared after NFKC and casefolding, past any leading space, control, format
  character or combining mark. The text output escapes every character that is not printable (`str.isprintable()`:
  a newline, a carriage return, an escape, U+2028) in a path, heading or text as its Python escape (`\n`, `\x1b`,
  `\u2028`), so a row is always two lines and only a rebuilt row starts with the marker; `bin/brain eval` prints its
  misses the same way. `--json` is unchanged (JSON escapes them).
- **Scope (`BRAIN_HERE`).** `bin/brain` passes `BRAIN_HERE`: `AGENT_FOLDER`; else `root` when the working directory's
  realpath is the hub root; else the hub folder it is in; else empty. `cmd_search` (not `search()`) returns a work note
  scoped `hub` or `BRAIN_HERE`; at `root`, all; when empty, `hub` notes only. Other rows are not filtered. It asks
  `search()` for more until n rows survive or the candidates (at most 50 keyword and 50 vector) run out. Scope is
  relevance, not a security boundary: an agent can `cd` to the root.
- **eval.** `bin/brain eval` scores the unfiltered ranking of `search()`: no work-note filter, no scope, no rebuild (a
  miss's top 3 show the index's heading, `Work note (<scope>)`).
