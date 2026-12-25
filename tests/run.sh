#!/bin/bash
# each test file gets its own TMPDIR and a time limit (TEST_TIMEOUT seconds, default 600): a file that runs over is
# killed with every process under it, reported as FAIL with its last output, and the run goes on with the next file.
# Works on macOS /bin/bash 3.2 (no `timeout` there) and bash 5. Test files read no terminal: stdin is /dev/null, as in CI.
# TEST_SHARD=i/N (opt-in, CI) runs only the i-th of N parts, split by the seconds in shard-times.txt; --list prints the
# files that would run. With neither, every file runs.
cd "$(dirname "$0")"; rc=0; limit="${TEST_TIMEOUT:-600}"
shard="${TEST_SHARD:-}"; unset TEST_SHARD   # a test that runs its own copy of this script gets the full run
files=(); for t in test_*.sh e2e_*.sh; do [ -e "$t" ] && files+=("$t"); done   # no e2e file: the pattern stays as written
if [ -n "$shard" ]; then
  [[ "$shard" =~ ^([1-9][0-9]?)/([1-9][0-9]?)$ ]] && i=${BASH_REMATCH[1]} n=${BASH_REMATCH[2]} && [ "$i" -le "$n" ] ||
    { echo "FAIL  TEST_SHARD=$shard is not i/N with 1 <= i <= N" >&2; exit 2; }
  # longest first, each into the part with the least time so far; a file with no recorded time counts as 30 s
  pick=" $(printf '%s\n' "${files[@]}" | awk 'BEGIN { while ((getline l < "shard-times.txt") > 0) if (split(l, f, " ") == 2) s[f[1]] = f[2] }
      { print (($1 in s) ? s[$1] : 30), $1 }' | LC_ALL=C sort -k1,1nr -k2,2 |
    awk -v i="$i" -v n="$n" '{ m = 1; for (j = 2; j <= n; j++) if (load[j] + 0 < load[m] + 0) m = j; load[m] += $1; if (m == i) print $2 }' | tr '\n' ' ')"
  all=("${files[@]}"); files=()
  for t in "${all[@]}"; do case "$pick" in *" $t "*) files+=("$t") ;; esac; done
  [ "${#files[@]}" -gt 0 ] || { echo "FAIL  shard $shard selected no test file" >&2; exit 1; }
fi
[ "${1:-}" = --list ] && { for t in ${files[@]+"${files[@]}"}; do echo "$t"; done; exit 0; }
# $1 and every process under it, from one ps snapshot (children, theirs, ...)
tree() { ps -A -o pid= -o ppid= | awk -v root="$1" '{ kids[$2] = kids[$2] " " $1 }
  END { n = 1; q[1] = root; for (i = 1; i <= n; i++) { print q[i]; m = split(kids[q[i]], k, " "); for (j = 1; j <= m; j++) q[++n] = k[j] } }'; }
# stop the whole tree first (so nothing forks while it is collected), then kill it
kill_tree() { local all="" p r; for r in 1 2 3; do p=$(tree "$1"); all="$all $p"; kill -STOP $p 2>/dev/null; done; kill -KILL $all 2>/dev/null; }
[ -n "$shard" ] && echo "shard $shard: ${#files[@]} of ${#all[@]} files"
for t in ${files[@]+"${files[@]}"}; do
  T=$(mktemp -d "${TMPDIR:-/tmp}/ade-test.XXXXXX"); O=$(mktemp "${TMPDIR:-/tmp}/ade-test-out.XXXXXX")
  ADE_TEST_TMP_OWNED=1 TMPDIR="$T" bash "$t" < /dev/null > "$O" 2>&1 & pid=$!
  n=0; while kill -0 "$pid" 2>/dev/null && [ "$n" -lt $((limit * 10)) ]; do sleep 0.1; n=$((n + 1)); done
  if kill -0 "$pid" 2>/dev/null; then
    kill_tree "$pid"; wait "$pid" 2>/dev/null; echo "FAIL  $t (timed out after ${limit}s)"; tail -n 20 "$O"; rc=1
  elif wait "$pid" && [ "$(tail -n 1 "$O")" = ok ]; then echo "ok    $t"
  else echo "FAIL  $t"; tail -n 5 "$O"; rc=1; fi
  rm -rf "$T" "$O"
done
exit $rc
