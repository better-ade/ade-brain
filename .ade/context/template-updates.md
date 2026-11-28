# Template updates (story U1, ADR 0008)

How a hub takes ade-brain's releases. Code: `bin/update`, `bin/update.py`; tests: `tests/test_update.sh`.

## Files
- `.ade/template.json` (written by `bin/init`, moved on by every applied update, tracked in the hub):
  `{"repo": "<template repo URL or path>", "release": "X.Y.Z", "commit": "<40-hex sha of the release tag>"}`.
  Names and versions only. No file: a hub from before U1; its base is the release tag whose copied files match most
  (ties: the newer tag), recorded on the first update.
- `templates/owned-paths`: one rule per line, `<kind> <glob> [<source in the release>]`; kinds `copied`, `rendered`,
  `settings`, `exclude` (an exclude wins). `*` is any run but `/`, `**` any run, `{{SLUG}}` the hub's persona. Every
  tracked template file matches a line (tested). `hub.conf`, `.local/`, `journal/`, `memory/`, `**/memory/`,
  `**/STATE.md`, `repos/` and `.git/` are never the update's, whatever the list says (`bin/update.py` DENY).
- `templates/hub.conf.defaults`: `# comment` lines, then `KEY=value`. `bin/init` appends it to a new `hub.conf`; an
  update appends a key (with its comments) the hub's `hub.conf` lacks. An existing value is never changed.
- Releases are fetched into the hub's repo as `refs/ade-template/vX.Y.Z` (from the template's `refs/tags/vX.Y.Z`). An
  apply runs on the branch `ade-update/<release>` in a temporary worktree; both are removed whatever the outcome.
- State (`$(state_dir)/update/`): `latest` (`<UTC date> <version>`, the notice's daily cache), `told.hook`,
  `told.briefing` (the date told), `told.ask`, `told.wait` (the release told), `nightly` (the local date
  `bin/sync --auto` last ran `--nightly`).

## hub.conf
`HUB_UPDATE=auto|ask|off` (default `auto`; any other value counts as `ask`). auto: the nightly run applies a release
that needs no yes. ask: the nightly run only tells. off: no notice, no nightly run (`bin/update` by hand still works).

## Never without a yes
A clash, a red gate, any `settings` change (hooks, permission rules), a change under `.githooks/`, a change to
`templates/owned-paths`, a major release. `--nightly` tells once (journal + `bin/notify main`) and exits 3.

## Commands and exit codes
- `bin/update [--full]`: needs a terminal; refused in an agent session (`in_agent_session`). Asks `Apply ade-brain X?
  [y/N]`. Gate: `bin/doctor` (`DOCTOR_OFFLINE=1`), `tests/test_<name>.sh` for each changed `bin/<name>[.ext]`, changed
  `tests/test_*.sh`, `tests/test_root.sh`, `tests/test_update.sh` when settings change; `--full`/`--nightly`: `bash
  tests/run.sh`. No journal line.
- `bin/update --nightly`: unattended. Applies, pushes (a rejected push: the local commit is dropped and the remote's
  pulled), journals `template update: ade-brain A -> B applied ...` and notifies main.
- `bin/update --notice hook|briefing`: `This hub is on A; B is out[ (highlights)]. Run \`bin/update\` (or \`ade hub
  update\`).` once a day per channel; reads ade-cli's fresh cache (`~/.config/ade/updates/ade-brain.latest`, younger
  than a day) before the network (`git ls-remote`, 5 s). Always exits 0, silent when offline or off.
- Exit: 0 applied, up to date or nothing to do; 1 a clash, a red gate or a failure (nothing changed); 2 refused (agent
  session, no terminal, not in step with the upstream, uncommitted changes in touched files, a sync running); 3
  (`--nightly`) waits for a yes.
- Overrides for tests: `AGENT_TEMPLATE_REPO` (the template repo; else `.ade/template.json`'s repo, else ade-brain on
  GitHub), `AGENT_ADE_LATEST` (the ade-cli cache file). `AGENT_SYNC_LOCKED=1`: set by `bin/sync --auto`, which holds
  the sync lock already.
