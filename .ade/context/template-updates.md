# Template updates (story U1, ADR 0008)

How a hub takes ade-brain's releases. Code: `bin/update`, `bin/update.py`; tests: `tests/test_update.sh`.

## Files
- `.ade/template.json` (written by `bin/init`, moved on by every applied update, tracked in the hub):
  `{"repo": "<template repo URL or path>", "release": "X.Y.Z", "commit": "<40-hex sha of the release tag>"}`.
  Names and versions only. No file: a hub from before U1; its base is what `update.py match` picks (story U7): every
  commit on the newest tag's first-parent history, and every tag, scored by the hub's copied files whose blob equals
  the commit's. The most wins; then the fewest copied files the commit has and the hub lacks; then a tag; then the later
  commit. A tag is recorded on the first update. A commit no tag points at (a hub copied before a release): bin/update
  says `This hub came from template commit <short> of <YYYY-MM-DD>, before release <X.Y.Z> (kept in .local/template.json: delete it to match again)` and records
  `{"repo", "release": "0.0.0", "commit": <sha>}` at once in `.local/template.json` (untracked, this machine's); while
  there is no `.ade/template.json`, later runs read it and do not match. An applied update records the tracked file and
  removes the `.local/` one.
- `templates/owned-paths`: one rule per line, `<kind> <glob> [<source in the release>]`; kinds `copied`, `rendered`,
  `settings`, `exclude` (an exclude wins). `*` is any run but `/`, `**` any run, `{{SLUG}}` the hub's persona. Every
  tracked template file matches a line (tested). `hub.conf`, `.local/`, `journal/`, `memory/`, `**/memory/`,
  `**/STATE.md`, `repos/` and `.git/` are never the update's, whatever the list says (`bin/update.py` DENY).
- `templates/hub.conf.defaults`: `# comment` lines, then `KEY=value`. `bin/init` appends it to a new `hub.conf`; an
  update appends a key (with its comments) the hub's `hub.conf` lacks. An existing value is never changed.
- Releases are fetched into the hub's repo as `refs/ade-template/vX.Y.Z` (from the template's `refs/tags/vX.Y.Z`,
  `transfer.fsckObjects` on), resolved once to a commit. An apply runs on the branch `ade-update/<release>` in a
  temporary worktree `$TMPDIR/ade-update.XXXXXX/wt` (its `pid` file beside it marks a live run); both are removed
  whatever the outcome, and a later run removes a pair a killed run left (never a live run's).
- Paths: a release path with a `..`, `.` or empty component, an absolute path, a `.git` component (any case, HFS+
  ignorable characters) or a symlink whose target leaves the hub is refused: exit 2, nothing written. The hub's own
  `bin/update.py check` checks the releases and the plan before the release's code runs and after it plans.
- State (`$(state_dir)/update/`): `latest` (`<UTC date> <version>`, the notice's daily cache), `told.hook`,
  `told.briefing` (the date told), `told.ask`, `told.wait`, `told.no`, `told.red` (the release told), `nightly` (the
  local date `bin/sync --auto` last ran `--nightly`), `ask` (`<ref> <release commit> <plan hash>`, story U8),
  `ran-ask` (the answered ref `bin/sync --auto` last ran for).

## hub.conf
`HUB_UPDATE=auto|ask|off` (default `auto`; any other value counts as `ask`). auto: the nightly run applies a release
that needs no yes. ask: the nightly run only tells. off: no notice, no nightly run (`bin/update` by hand still works).

## The settings merge
A `settings` file is merged only when the release changed its source (base != new); otherwise the hub's file stays
byte for byte. Then only the release's change is applied to the owner's file: an entry it added is added, one it
removed is removed, one the owner removed stays removed, the owner's own entries and edits (flags, timeout, matcher)
stay. Hooks are the same hook by their exact command after making only the hub-root prefix canonical
(`"$CLAUDE_PROJECT_DIR"/` plus `../` per folder level, or the hub's absolute path); `/opt/x/bin/y` is never a hub
hook. The release changing a hook (or value) the owner changed too is a conflict: the release's is taken, shown with
`!`, and it needs the yes. A hook the release replaces that the owner removed is not added (`=`). No duplicates.
`bin/update` shows each entry (`<path>: <+|-|~|!|=> <where> <what>`) before the yes; `update.py plan` writes them to
`<out>/settings.txt`.

## Never without a yes
A clash, a red gate, any `settings` change (hooks, permission rules), a change to `templates/folder-settings.json`, a
change to the persona agent's front matter (`permissionMode`, `hooks`, `tools`, `disallowedTools`, `model`,
`mcpServers`; `update.py` writes the reason to `<out>/yes`), a change under `.githooks/`, a change to
`templates/owned-paths`, a major release. A new `hub.conf` key alone needs none. `--nightly` exits 3. With the chat locked
to the owner and no clash it asks once per plan (`bin/chat ask`, story U8: the reasons, the settings lines, the file counts;
at most 3400 characters). The owner's `1 <ref>` counts after their Allow on `bin/chat answer`. The next
`bin/sync --auto` runs `--nightly` again, which applies that release commit and plan only, through the full gate.
A no, or a red check after a yes, is told once. Otherwise (a clash, no chat locked to the owner, a longer question, or a
`bin/chat ask` that fails) it tells once (journal + `bin/notify main`) to run `bin/update` in a terminal.

## Which update.py
The plan shown and the apply both run the release's own `bin/update.py` (read from the release commit), so a release
that changes the planner shows and applies its own plan; the apply's plan must equal the one shown (a guard), and the
worktree may hold only the paths it lists. Its command line (`plan <base> <new> <out> [--apply <wt> --record <repo>
<release> <commit>]`, `notes <from> <rev> [<version>]`, exit 0/2/3) is a contract: an older `bin/update` runs it.
Extra inputs come by environment (`UPD_HUB_ROOT`, `UPD_BASE_NAME`, `UPD_NEW_NAME`, the hub values).
The path checks (`check`) and the match (`match`) run the hub's own `bin/update.py`; a hub from before U1 has none,
so they run the one beside the `bin/update` that runs (a release checkout, story U2). `HUB` may be relative; it is made
absolute first. Before the yes, the run reads the hub's own `hub.conf` and `.local/hub.conf` (sourced as bash) and its
`bin/update.py` if it has one: the hub is trusted as its owner's code. `match` never picks a release that has
`bin/update.py` for a hub without one: no such hub lacks `.ade/template.json`.

## The gate (story U3)
Two halves, each where it means something. The release's tests (the tests chosen: `tests/test_<name>.sh` for each
changed `bin/<name>[.ext]`, changed `tests/test_*.sh`, `tests/test_root.sh`, `tests/test_update.sh` when settings
change; `--full`/`--nightly`: `bash tests/run.sh`) run in a clean checkout of the release, `$TMPDIR/ade-update.XXXXXX/release`:
a repo of its own on `main` at exactly the commit the plan came from (fetched from the hub's objects by its id, so a
tag moved after the plan changes nothing), never the hub's worktree, so no template-only file (`.ade/context/`,
`docs/`, `.github/`, `CHANGELOG.md`) is the hub's old copy and no hub file (folders, journal, memory, settings) reaches
a test hub. The files merged with the owner's edits are tested too (owner, 2026-11-30: "Test merged files too"): each
`copied` path the plan writes whose merged content in the hub worktree differs from the release's is laid over the
checkout before the tests run, so they run in the release's layout on what the hub gets; rendered files, settings (a
hub's carry its root model and its own entries) and template-only files stay the release's. The tests get the owner's
`HOME` but no `HUB`, `AGENT_*`, `CLAUDE_CONFIG_DIR` or `CLAUDE_HOME`; no temporary folder for a test: exit 1 before any
runs. `bin/doctor` (`DOCTOR_OFFLINE=1`) runs on the updated hub worktree. Both are removed whatever the outcome,
Ctrl-C included. The summary before the yes says `Checks: the release's tests in a clean checkout of its commit
<sha12> with this hub's merged files; bin/doctor in this hub, updated.` A hub's own `bin/update` from before U3 still runs the tests in its
worktree; `HUB=<hub> <release checkout>/bin/update` (U2) runs the new gate.

## Commands and exit codes
- `HUB=<hub> <a release checkout>/bin/update [...]` (story U2): updates a hub that has no updater yet (from before
  U1). The hub's own `bin/update.py` when it has one, else the one beside the running script; all else as below. It
  is what ade-cli's `ade update` runs on such a hub.
- `bin/update [--full]`: needs a terminal; refused in an agent session (`in_agent_session`). Asks `Apply ade-brain X?
  [y/N]`. Gate (see above): `bin/doctor` (`DOCTOR_OFFLINE=1`), `tests/test_<name>.sh` for each changed `bin/<name>[.ext]`, changed
  `tests/test_*.sh`, `tests/test_root.sh`, `tests/test_update.sh` when settings change; `--full`/`--nightly`: `bash
  tests/run.sh`. No journal line.
- `bin/update --nightly`: unattended. Applies, pushes when the branch has an upstream (a push rejected because the
  remote moved on: the local commit is dropped and the remote's pulled; any other failed push: the commit stays, the
  journal line says `not pushed yet (...)`), journals `template update: ade-brain A -> B applied ...` (with `(your
  yes on Telegram, <ref>)` when an ask was answered) and notifies main.
- The sync lock: taken to fetch, plan and build the worktree; `--full` and `--nightly` let it go while the whole suite
  runs in the worktree and take it again to commit, fast-forward and push, after checking the branch has not moved
  (moved: exit 1, nothing changed). `bin/sync --auto` lets its own lock go around `bin/update --nightly`.
- `bin/update --notice hook|briefing`: `This hub is on A; B is out[ (highlights)]. Run \`bin/update\` (or \`ade hub
  update\`).` once a day per channel; reads ade-cli's fresh cache (`~/.config/ade/updates/ade-brain.latest`, younger
  than a day) before the network (`git ls-remote`, 5 s). Always exits 0, silent when offline or off.
- Exit: 0 applied, up to date or nothing to do; 1 a clash, a red gate or a failure (nothing changed); 2 refused (agent
  session, no terminal, not in step with the upstream, uncommitted changes in touched files, a sync running, another
  `bin/update` running, a release with an unsafe path); 3
  (`--nightly`) waits for a yes.
- Overrides for tests: `AGENT_TEMPLATE_REPO` (the template repo; else `.ade/template.json`'s repo, else ade-brain on
  GitHub), `AGENT_ADE_LATEST` (the ade-cli cache file). `AGENT_SYNC_LOCKED=1`: the caller holds the sync lock
  for the whole run (`bin/update` then never takes or lets go of it).
