# BR2: a score that shows whether the brain is getting better

Status: **Approved by the owner 2026-12-04.** Owner's intent (2026-12-02): "we need the brain to be self-improving right and
adapting"; "yes write those stories". Risk: **medium** (read-only over the index; adds a command and a test). Quick
review. Verification: `bash tests/run.sh` (docs/architecture.md). Builds before or alongside BR1, so BR1's effect can be
measured.

## Today
Nothing measures search quality. A change to `bin/brain.py` (ranking, chunking, a new source) can make answers worse
and no test would notice; "self-improving" can't be shown.

## The change
- **A question set per hub.** `memory/brain-eval.md` is a Markdown table: question | expected file (and optionally
  `:line` or heading). It is written by the owner or by agents. A `by` column says which (`owner` or `agent`); only
  `owner` rows are scored, agent rows are counted as waiting, and the owner confirms one by changing `agent` to
  `owner` by hand (owner's decision 2026-12-04, instead of L1's flow, which would mean changing `learn.py`).
- **`bin/brain eval [--json]`** runs each question through `cmd_search` and reports:
  - hit@1, hit@5 and MRR overall and per folder;
  - every miss, with its top 3 results.
  It is read-only and changes nothing in the index.
- **A history.** Each run appends one line (date, index commit, the three scores, the number of questions) to
  `.local/brain-eval.log`, which is never committed. `bin/brain eval --trend` shows the last 10 runs.
- **After each index.** `bin/session-end` runs `eval` after `bin/brain index`. A drop in hit@5 of more than 0.05 from the
  previous run is one journal line *(default)*.
- **The template ships a fixture set** (`tests/fixtures/brain-eval/`) so the template's own test covers ranking changes.

## Acceptance criteria (`tests/test_brain_eval.sh`; no network, embeddings off unless stubbed)
1. **br2_scores**: on the fixture hub and question set, `bin/brain eval --json` gives the expected hit@1, hit@5 and MRR.
2. **br2_misses_listed**: a question whose expected file is not in the top 5 is listed with its top 3 results.
3. **br2_read_only**: the index file's hash is the same before and after `eval`.
4. **br2_history**: two runs add two lines to `.local/brain-eval.log`, and `--trend` shows both.
5. **br2_drop_journaled**: a stubbed drop of 0.1 in hit@5 writes one journal line; a rise writes none.
6. **br2_ranking_guard**: a deliberately broken ranking (keyword half disabled) lowers the fixture score below the
   threshold the test sets.

## Contract
`.ade/context/brain.md`: the eval file format and the meaning of the scores.

## Out of scope
- Tuning the ranking from the score: a later story, once BR1 and BR2 give data.
- Ranking from use (BR3).
