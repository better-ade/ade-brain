# The brain's score (story BR2)

`bin/brain eval` (in `bin/brain.py`, run through `bin/brain`). Read-only over `.local/brain.db` (opened with
`mode=ro`); no network unless Ollama is configured, exactly as `bin/brain search`. It scores the same `search()` that
`bin/brain search` prints. Tuning the ranking from the score is out of scope (a later story).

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
