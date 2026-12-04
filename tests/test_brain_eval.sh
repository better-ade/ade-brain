#!/bin/bash
# bin/brain eval (story BR2): a score for the brain over tests/fixtures/brain-eval, keyword only, offline.
. "$(dirname "$0")/helpers.sh"
make_hub   # the test environment (no Ollama, no sync, a temp lock); each check gets its own small fixture hub below
export AGENT_AUTO_SYNC=0 AGENT_OLLAMA_URL=http://127.0.0.1:9
# fixture_hub: a fresh hub of the template's bin/ and the fixture's Markdown, committed; HUB points at it
fixture_hub() {
  HUB="$(mktemp -d)/fixture-hub"; mkdir -p "$HUB"; export HUB
  cp -R "$REPO/bin" "$HUB/bin"; cp -R "$REPO/tests/fixtures/brain-eval/." "$HUB/"
  git -C "$HUB" init -q && git -C "$HUB" add -A && git -C "$HUB" -c user.name=t -c user.email=t@t commit -qm base
  cd "$HUB" || exit 1
}
indexed() { fixture_hub; bin/brain index >/dev/null 2>&1 || fail "$CHECK: index failed"; }
LOG=.local/brain-eval.log
js() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(eval(sys.argv[1]))' "$1"; }
# The fixture's 10 owner questions and the rank (1-based, keyword search) of their expected section, worked out by hand
# from the fixture files; 0 = not in the top 10. The agent row waits; the row with two cells is skipped.
#   billing 1, canary rollback 1, newsletter 1, hero photo 3 (b/STATE.md Open and call.md Budget share "hero"/"photo"),
#   photo budget 1, backups 1, printing vendor 1, invoice exporter 1, blue-green 1, main street print shop 0 (a miss)
RANKS="1 1 1 3 1 1 1 1 1 0"
want() { echo "$RANKS" | tr ' ' '\n' | awk -v k="$1" '{ n++; if ($1 > 0 && $1 <= k) h++; if ($1 > 0) m += 1 / $1 }
  END { if (k == "mrr") printf "%.3f", m / n; else printf "%.3f", h / n }'; }

CHECK=br2_scores; indexed
out=$(bin/brain eval --json) || fail "$CHECK: eval failed: $out"
for k in hit1:1 hit5:5 mrr:mrr; do
  assert_eq "$(echo "$out" | js "'%.3f' % d['${k%%:*}']")" "$(want "${k#*:}")" "$CHECK: ${k%%:*}"
done
assert_eq "$(echo "$out" | js "d['n']")" 10 "$CHECK: owner questions scored"
assert_eq "$(echo "$out" | js "d['waiting']")" 1 "$CHECK: agent rows waiting"
assert_eq "$(echo "$out" | js "d['skipped']")" 1 "$CHECK: malformed rows skipped"
# per folder: projects/b holds the rank-3 question and the miss (ranks 1 3 1 0)
assert_eq "$(echo "$out" | js "'%.3f %.3f %.3f %d' % tuple(d['folders']['projects/b'][k] for k in ('hit1', 'hit5', 'mrr', 'n'))")" \
  "0.500 0.750 0.583 4" "$CHECK: projects/b"
assert_eq "$(echo "$out" | js "d['folders']['(hub)']['n']")" 2 "$CHECK: hub-root questions"
txt=$(bin/brain eval); echo "$txt" | grep -qE "^overall +hit@1 0.800  hit@5 0.900  mrr 0.833" || fail "$CHECK: text scores: [$txt]"
echo "$txt" | grep -q "waiting: 1" || fail "$CHECK: text names the waiting rows: [$txt]"

CHECK=br2_misses_listed
assert_eq "$(echo "$out" | js "[m['question'] for m in d['misses']]")" "['main street print shop']" "$CHECK: the miss"
assert_eq "$(echo "$out" | js "len(d['misses'][0]['top'])")" 3 "$CHECK: its top 3"
echo "$txt" | grep -A3 "^- main street print shop" | grep -c "^    [123]\. " | grep -qx 3 || fail "$CHECK: text lists the top 3: [$txt]"

CHECK=br2_read_only; indexed
before=$(cksum < .local/brain.db)
bin/brain eval >/dev/null; bin/brain eval --json >/dev/null; bin/brain eval --check >/dev/null; bin/brain eval --trend >/dev/null
assert_eq "$(cksum < .local/brain.db)" "$before" "$CHECK: index unchanged by eval"
# the questions themselves are never indexed ("confirms" appears only in the eval file)
bin/brain search confirms | grep -q "brain-eval" && fail "$CHECK: the eval file is in the index"

CHECK=br2_history; indexed
bin/brain eval >/dev/null; bin/brain eval --json >/dev/null
assert_eq "$(wc -l < $LOG | tr -d ' ')" 2 "$CHECK: log lines after two runs"
h=$(git rev-parse HEAD | cut -c1-12)
grep -qxE "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z $h hit1=0.800 hit5=0.900 mrr=0.833 n=10" $LOG ||
  fail "$CHECK: log line format: [$(cat $LOG)]"
tr=$(bin/brain eval --trend); assert_eq "$tr" "$(cat $LOG)" "$CHECK: --trend shows both runs"
assert_eq "$(wc -l < $LOG | tr -d ' ')" 2 "$CHECK: --trend appends nothing"
for i in 1 2 3 4 5 6 7 8 9 10; do echo "2026-01-0${i}T00:00:00Z - hit1=0.100 hit5=0.100 mrr=0.100 n=$i" >> $LOG; done
assert_eq "$(bin/brain eval --trend)" "$(tail -10 $LOG)" "$CHECK: --trend shows the last 10, newest last"

CHECK=br2_drop_journaled; indexed
J="journal/$(date -u +%Y-%m-%d).md"
export AGENT_STATE="$(mktemp -d)" AGENT_SESSION_END_LOG="$(mktemp -d)/session-end.log"
echo "2026-01-01T00:00:00Z - hit1=0.900 hit5=1.000 mrr=0.900 n=10" > $LOG   # an earlier run 0.1 higher
bin/session-end --since "$(date +%s)" < /dev/null; assert_eq "$?" 0 "$CHECK: exit"
assert_eq "$(grep -c "^brain eval: hit@5 1.00 -> 0.90 (10 questions)$" "$J" 2>/dev/null)" 1 "$CHECK: one journal line for the drop"
assert_eq "$(wc -l < $LOG | tr -d ' ')" 2 "$CHECK: the check's run is logged"
grep -q "bg step failed" "$AGENT_SESSION_END_LOG" && fail "$CHECK: a step failed: $(cat "$AGENT_SESSION_END_LOG")"
indexed; echo "2026-01-01T00:00:00Z - hit1=0.700 hit5=0.800 mrr=0.700 n=10" > $LOG   # a rise
bin/session-end --since "$(date +%s)" < /dev/null
grep -q "brain eval" "$J" 2>/dev/null && fail "$CHECK: a rise was journaled"
indexed; echo "2026-01-01T00:00:00Z - hit1=0.700 hit5=0.950 mrr=0.700 n=10" > $LOG   # a drop of 0.05 is not more than 0.05
assert_eq "$(bin/brain eval --check)" "" "$CHECK: a drop of 0.05"
indexed; assert_eq "$(bin/brain eval --check)" "" "$CHECK: no earlier run"; assert_eq "$(wc -l < $LOG | tr -d ' ')" 1 "$CHECK: first run logged"
rm memory/brain-eval.md; out=$(bin/brain eval --check); assert_eq "$?:$out" "0:" "$CHECK: --check with no eval file"

CHECK=br2_ranking_guard; indexed
# a copy of this hub's bin/ with the keyword half of the ranking cut out (the FTS loop adds nothing): the score falls
G="$(mktemp -d)"; cp -R bin "$G/bin"
python3 - "$G/bin/brain.py" <<'PY' || fail "$CHECK: the FTS ranking loop was not found in brain.py"
import re, sys
p = sys.argv[1]; s = open(p).read()
new, k = re.subn(r"(FROM fts WHERE fts MATCH[^\n]*\n\s*)ranks\[cid\] = [^\n]*", r"\1pass", s, count=1)
assert k == 1, "no FTS loop"
open(p, "w").write(new)
PY
cmp -s bin/brain.py "$G/bin/brain.py" && fail "$CHECK: the copy is unchanged"
broken=$("$G/bin/brain" eval --json | js "d['hit5']") || fail "$CHECK: broken eval failed"
python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) < 0.5 else 1)' "$broken" || fail "$CHECK: broken ranking still scores hit@5 $broken"

CHECK=br2_no_questions; indexed
rm memory/brain-eval.md; rm -f $LOG
err=$(bin/brain eval 2>&1 >/dev/null); assert_eq "$?" 1 "$CHECK: exit with no eval file"
assert_eq "$err" "brain: no questions: memory/brain-eval.md" "$CHECK: message"
[ -e $LOG ] && fail "$CHECK: a run with no questions was logged"
printf '| question | expected | by |\n|---|---|---|\n| hero photo rules | projects/b/notes/call.md | agent |\n' > memory/brain-eval.md
err=$(bin/brain eval 2>&1 >/dev/null); assert_eq "$?" 1 "$CHECK: exit with agent rows only"
assert_eq "$err" "brain: no questions: memory/brain-eval.md (waiting: 1)" "$CHECK: agent rows wait"
[ -e $LOG ] && fail "$CHECK: agent rows only were logged"
bin/brain eval --bogus >/dev/null 2>&1; assert_eq "$?" 2 "$CHECK: unknown option"
# an escaped pipe in a cell is part of the question, not a cell break: the row is scored, not skipped
printf '| question | expected | by |\n|---|---|---|\n| hero \\| photo rules | projects/b/notes/call.md | owner |\n' > memory/brain-eval.md
out=$(bin/brain eval --json) || fail "$CHECK: escaped pipe: eval failed"
assert_eq "$(echo "$out" | js "(d['n'], d['skipped'])")" "(1, 0)" "$CHECK: a row with \\| is scored"

CHECK=br2_no_index; fixture_hub
err=$(bin/brain eval 2>&1 >/dev/null); assert_eq "$?" 1 "$CHECK: exit"
assert_eq "$err" "brain: no index yet: run bin/brain index" "$CHECK: message"
[ -e .local/brain.db ] && fail "$CHECK: eval created an index"
echo ok
