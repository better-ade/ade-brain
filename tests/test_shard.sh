#!/bin/bash
# CI splits the suite into shards: TEST_SHARD=i/N runs the i-th of N parts of tests/run.sh. Without it the run is the
# whole suite, as before. The required checks "ci / verify" and "ci-linux / verify" pass only when every shard passed.
. "$(dirname "$0")/helpers.sh"
unset TEST_SHARD
F="$(mktemp -d)"; cp "$REPO/tests/run.sh" "$F/run.sh"
for n in test_a test_b test_c test_d test_e e2e_f; do   # each records that it ran, and what TEST_SHARD it saw
  printf '#!/bin/bash\necho "%s ${TEST_SHARD:-none}" >> "%s/ran"\necho ok\n' "$n.sh" "$F" > "$F/$n.sh"
done
printf '# seconds per file\ntest_a.sh 100\ntest_b.sh 90\ntest_c.sh 50\ntest_d.sh 40\ntest_e.sh 10\n' > "$F/shard-times.txt"   # e2e_f: no time
EVERY=$(cd "$F" && ls test_*.sh e2e_*.sh | sort)
ran() { sort "$F/ran" | cut -d' ' -f1; }

full_by_default() {
  local v
  for v in unset empty; do
    : > "$F/ran"
    if [ "$v" = unset ]; then bash "$F/run.sh" >/dev/null || fail "full run failed"
    else TEST_SHARD= bash "$F/run.sh" >/dev/null || fail "full run (empty TEST_SHARD) failed"; fi
    assert_eq "$(ran)" "$EVERY" "TEST_SHARD $v runs every file"
  done
}
each_file_in_one_shard() {
  local n i
  for n in 1 2 3 6; do
    : > "$F/ran"; i=1
    while [ "$i" -le "$n" ]; do TEST_SHARD=$i/$n bash "$F/run.sh" >/dev/null || fail "shard $i/$n failed"; i=$((i + 1)); done
    assert_eq "$(ran)" "$EVERY" "the $n shards run every file exactly once"
  done
}
# the real suite, listed without running it
real_suite_split() {
  local all got i s
  all=$(cd "$REPO/tests" && ls test_*.sh e2e_*.sh | sort)
  assert_eq "$(bash "$REPO/tests/run.sh" --list | sort)" "$all" "--list without TEST_SHARD lists every file"
  got=""; for i in 1 2 3 4; do
    s=$(TEST_SHARD=$i/4 bash "$REPO/tests/run.sh" --list) || fail "--list of shard $i/4 failed"
    [ -n "$s" ] || fail "shard $i/4 is empty"; got="$got$s"$'\n'
  done
  assert_eq "$(printf '%s' "$got" | sort)" "$all" "the 4 shards hold every file exactly once"
}
balanced_by_time() {   # 100 90 50 40 10 + 30 (no time): LPT gives 170 and 150
  assert_eq "$(TEST_SHARD=1/2 bash "$F/run.sh" --list | tr '\n' ' ')" "test_a.sh test_d.sh e2e_f.sh " "shard 1 of 2 (170 s)"
  assert_eq "$(TEST_SHARD=2/2 bash "$F/run.sh" --list | tr '\n' ' ')" "test_b.sh test_c.sh test_e.sh " "shard 2 of 2 (150 s)"
}
bad_shard_runs_nothing() {
  local s out rc
  for s in 0/4 5/4 1/0 4 a/b 1/2/3 " 1/2" -1/2; do
    : > "$F/ran"; out=$(TEST_SHARD="$s" bash "$F/run.sh" 2>&1); rc=$?
    assert_eq "$rc" 2 "TEST_SHARD=[$s] is refused: $out"
    [ -s "$F/ran" ] && fail "TEST_SHARD=[$s] ran tests"
  done
}
# a selector that picks nothing must not pass: CI would be green with no test run
empty_shard_fails() {
  local out rc
  : > "$F/ran"; out=$(TEST_SHARD=7/7 bash "$F/run.sh" 2>&1); rc=$?
  assert_eq "$rc" 1 "a shard with no file fails: $out"
  case "$out" in *"FAIL  shard 7/7 selected no test file"*) ;; *) fail "no reason given: $out" ;; esac
  TEST_SHARD=7/7 bash "$F/run.sh" --list >/dev/null 2>&1 && fail "--list of an empty shard passed"
  [ -s "$F/ran" ] && fail "an empty shard ran tests"
}
# a run of part of the suite says so, and bin/update's gate never takes a shard from the caller
shard_is_announced() {
  local out
  out=$(TEST_SHARD=1/2 bash "$F/run.sh" 2>&1) || fail "shard 1/2 failed"
  case "$out" in *"shard 1/2: 3 of 6 files"*) ;; *) fail "shard run not announced: $out" ;; esac
  out=$(bash "$F/run.sh" 2>&1); case "$out" in *"shard "*) fail "full run announced a shard: $out" ;; esac
  grep -q '^CLEAN=(.*-u TEST_SHARD' "$REPO/bin/update" || fail "bin/update's gate keeps TEST_SHARD"
}
# a test file that runs its own copy of run.sh (test_update, test_run_timeout) must get the full run there
shard_not_inherited() {
  : > "$F/ran"; TEST_SHARD=1/2 bash "$F/run.sh" >/dev/null || fail "shard 1/2 failed"
  assert_eq "$(cut -d' ' -f2 "$F/ran" | sort -u)" none "TEST_SHARD does not reach the test files"
}
shard_fails_on_a_red_file() {
  printf '#!/bin/bash\nexit 1\n' > "$F/test_z.sh"
  local i bad=0; for i in 1 2; do TEST_SHARD=$i/2 bash "$F/run.sh" >/dev/null || bad=$((bad + 1)); done
  rm -f "$F/test_z.sh"
  assert_eq "$bad" 1 "only the shard holding the red file fails"
}
ci_workflow() {
  python3 - "$REPO/.github/workflows/ci.yml" "$REPO/.github/workflows/release.yml" <<'PY' || fail "ci.yml shards and required checks"
import re, subprocess, sys
ci, release = (open(p).read() for p in sys.argv[1:])
jobs = dict(re.findall(r"^  ([\w-]+):\n((?:    .*\n?)*)", ci.split("\njobs:\n", 1)[1], re.M))
for shard_job, check in (("ci", "ci / verify"), ("ci-linux", "ci-linux / verify")):
    s = jobs[shard_job]
    m = re.search(r"matrix: \{ shard: \[([\d, ]+)\] \}", s); assert m, (shard_job, "no shard matrix")
    shards = [int(x) for x in m.group(1).split(",")]
    assert shards == list(range(1, len(shards) + 1)) and len(shards) == 4, shards
    cmd = re.search(r'command: "([^"]*)"', s).group(1)
    assert cmd == "TEST_SHARD=${{ matrix.shard }}/%d bash tests/run.sh" % len(shards), cmd
    assert "fail-fast: false" in s, (shard_job, "fail-fast")
    gates = [b for b in jobs.values() if re.search(r"^    name: %s$" % re.escape(check), b, re.M)]
    assert len(gates) == 1, (check, "one job must carry this name", len(gates))
    g = gates[0]
    assert re.search(r"^    needs: %s$" % shard_job, g, re.M), (check, "needs")
    assert re.search(r"^    if: always\(\)$", g, re.M), (check, "must run whatever the shards did")
    assert "continue-on-error" not in g + s, check
    assert len(re.findall(r"\bif:", g)) == 1, (check, "only the job's if: always(); a step condition could skip the check")
    assert 'RESULT: "${{ needs.%s.result }}"' % shard_job in g, (check, "result")
    run = re.search(r"run: '([^']*)'", g).group(1)
    for result, ok in (("success", True), ("failure", False), ("skipped", False), ("cancelled", False), ("", False)):
        rc = subprocess.run(["bash", "-e", "-c", run], env={"RESULT": result}, capture_output=True).returncode
        assert (rc == 0) == ok, (check, result, rc)
assert 'command: "bash tests/run.sh"' in release and "TEST_SHARD" not in release, "release runs the whole suite"
PY
}

ALL="full_by_default each_file_in_one_shard real_suite_split balanced_by_time bad_shard_runs_nothing shard_not_inherited shard_fails_on_a_red_file empty_shard_fails shard_is_announced ci_workflow"
for t in ${@:-$ALL}; do "$t"; done
rm -rf "$F"
echo ok
