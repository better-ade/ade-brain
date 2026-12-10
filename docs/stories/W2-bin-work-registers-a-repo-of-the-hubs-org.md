# W2: bin/work registers a repo of the hub's org

Status: **Approved (2026-12-10)** by the owner, who asked "when the user works on a github repo, pull it automatically to
the hub". In the clarifying questions the owner picked: register the repo (no auto-pull, no activity import); trigger:
only bin/work and ade project add, no new hook; which repos: the hub's GitHub org only.

Risk: **medium** (bin/work writes ACCESS.md and hub.conf through bin/new, and clones with gh as today). Review: the
build's quick review on the smaller model, then the reviewer's gate. Verification: `bash tests/run.sh`
(docs/architecture.md).

## Today
- `bin/work <folder> <repo>` refuses a repo that is not in the folder's ACCESS.md: `work: no repo '<repo>' in
  <folder>/ACCESS.md`, exit 2 (`bin/work`, the two `no repo` lines after `rows=$(awk ...)`). You have to run
  `bin/new <folder> --repo owner/name` first, then `bin/work` again.
- `bin/work` on a folder that does not exist fails too.
- `ade project add` (ade-cli A21) already registers a repo when you run it, so it needs no change here.
- When the checkout folder `${AGENT_CODE_DIR:-~/Project}/<name>` already exists, `bin/work` records it as the
  checkout without checking that it holds that repo.

## The change (bin/work only, plus its contract)
- **Which repo:** `<repo>` is `owner/name`, or a bare `name`, which means `$(code_owner)/name`. It counts as the hub's
  org when its owner equals `code_owner` (`HUB_CODE_OWNER`, compared case-insensitively). Both names must match
  `^[A-Za-z0-9._-]+$`, with no `..`.
- **Register:** when `<repo>` is not in the folder's ACCESS.md and is in the hub's org:
  - run `bin/new <folder> --repo <owner/name>`. It makes the folder when it is missing (`projects/<n>` or `ops/<n>`
    only, as bin/new checks), adds the Code row and appends to `HUB_REPOS`;
  - journal one line, `bin/journal <folder> "work: registered <owner/name>"`;
  - print one stderr line saying hub.conf and ACCESS.md changed and that `bin/sync` commits them;
  - then carry on as today: clone into `${AGENT_CODE_DIR:-~/Project}/<name>` when missing, record the checkout path
    and open the session.
- **Refused (exit 2, nothing written):**
  - **another org:** `work: <owner/name> is not in this hub's org (<code_owner>); add it with bin/new <folder> --repo
    <owner/name>`;
  - **no `HUB_CODE_OWNER` set** and the repo is not in ACCESS.md: today's message, plus the same hint;
  - **a bad name.**
- **An existing checkout folder:** before recording it, its `origin` must be that GitHub repo, in https,
  `git@github.com:` or `ssh://` form, case-insensitive, with or without `.git`. Otherwise the run is refused (exit 2,
  nothing recorded): `work: <dir> exists and is not <owner/name>`. This also covers repos already in ACCESS.md whose
  checkout cell is empty.
- `bin/work` with no `<repo>` is unchanged. A repo already in ACCESS.md is unchanged, apart from the checkout check
  above.

## Acceptance criteria (`tests/test_work.sh`, `WORK_DRY=1`, a fake `gh`, no network)
1. **w2_registers_org_repo:** `bin/work projects/a <org>/newrepo`, with the repo not in ACCESS.md:
   - the Code row is added and `HUB_REPOS` gains `<org>/newrepo`;
   - the fake `gh` is called with `repo clone <org>/newrepo <AGENT_CODE_DIR>/newrepo`;
   - the checkout path is recorded and one journal line is written;
   - the session starts in the checkout.
   A bare `newrepo2` resolves to `<org>/newrepo2` the same way.
2. **w2_new_folder:** `bin/work projects/fresh <org>/r` on a folder that does not exist creates the folder through
   bin/new, with its files and agent, then registers the repo.
3. **w2_other_org_refused:** `bin/work projects/a other/r` exits 2 with the hint. ACCESS.md, hub.conf and the journal
   are byte-identical, and `gh` is never called. With `HUB_CODE_OWNER` unset, a repo missing from ACCESS.md is
   refused the same way.
4. **w2_bad_name_refused:** `../x`, `a/b/c`, `org/` and a name with a space each exit 2 and write nothing.
5. **w2_existing_checkout_checked:** when `<AGENT_CODE_DIR>/r` exists, its origin decides:
   - origin `https://github.com/<org>/r.git`: recorded, no clone;
   - origin `git@github.com:<ORG>/R`: recorded, because the match is case-insensitive;
   - origin `<org>/other`, or no origin: refused, exit 2, nothing recorded.
6. **w2_unchanged_paths:** these behave exactly as today:
   - a repo already in ACCESS.md;
   - `bin/work` with no repo;
   - a folder with no repo of its own.
7. **w2_contract:** `.ade/context/access-code-rows.md` states the rule: bin/work registers only org repos, and checks
   an existing checkout's origin.

## Contract
`.ade/context/access-code-rows.md` gains a "bin/work registers (story W2)" section with:
- the org rule and the name pattern;
- the refusals and their messages;
- the existing-checkout origin check;
- that registration goes through `bin/new --repo`, so there is one way to write a row.

## Not in this story
- Pulling checkouts (`git pull`) or bringing in commits, PRs and issues. The owner did not pick them.
- A hook that notices any Claude session in a repo. The owner picked "only bin/work and ade project add".
- Changes to ade-cli (`ade project add`).
- Adding the repo's README and docs to `HUB_BRAIN_PATHS`. `ade project add` does that; bin/new does not today.

## W2 verification (reviewer, 2026-12-10)
- Commit 277a344 (the builder's 5dcdc28 rebased on T2 5ce1d09); reviewed `git diff 5ce1d09..277a344`; run in a worktree, bash, under a process watchdog (never fired).
- **Green run:** `bash tests/run.sh`: exit 0, 67 ok, 0 FAIL, 2550 s, on a quiet machine (run at the journal commit, which changes only the journal and this story; the code is 277a344's). `tests/test_work.sh` passed, so all seven W2 tests pass.
- **First run on the same commit** was red only on `test_events.sh` `hooks_never_block_or_hang: bin/inbox projects/a took 4070 ms` (the known timing test, with another full suite running at the same time): 66 ok, 1 FAIL, exit 1, 2720 s. A single-file rerun was ok, but only the full green run above counts.
- Criteria: w2_registers_org_repo, w2_new_folder, w2_other_org_refused, w2_bad_name_refused, w2_existing_checkout_checked, w2_unchanged_paths and w2_contract each assert what the story says. A fake `gh` logs its arguments, no network. A refused run is compared by checksum of ACCESS.md, hub.conf and the journal, and "gh never ran".
- Scope: bin/work, tests/test_work.sh, the contract and the story only.
- Deviation judged acceptable: the stderr line says hub.conf must be committed by hand, because bin/sync does not commit it (bin/sync adds only its path list). The story's "bin/sync commits them" would be untrue for hub.conf; the honest line serves the story's intent.
- Verdict: Done.
