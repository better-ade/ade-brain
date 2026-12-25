# CI shards

- `TEST_SHARD=i/N bash tests/run.sh` runs the i-th of N parts; unset or empty runs every file (the verification
  command). `--list` prints the files without running them. run.sh unsets `TEST_SHARD` before any test file runs.
- Parts are balanced by `tests/shard-times.txt` (seconds per file); a file not listed counts as 30 s, so a new test
  needs no entry.
- `.github/workflows/ci.yml` runs 4 shards per OS. The ruleset's required checks `ci / verify` and `ci-linux / verify`
  are the gate jobs that pass only when every shard succeeded; keep those names. `release.yml` runs the whole suite.
