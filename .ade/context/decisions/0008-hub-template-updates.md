# 0008: How a hub takes template updates

- Status: Accepted (owner, 2026-11-28: "Yes"), for story U1.
- Context: a hub is a copy of the template and never hears from it again. `ade update` only pulls the hub's *own*
  upstream (`git pull --ff-only`, ade-cli `hub_update`), which keeps one hub in step across machines but never brings
  in template changes; so an older hub fails with "this hub has no bin/chat; update it". The owner approved U1 with
  "Auto-apply by default". U1 left two questions for an ADR (where releases come from and how a hub is pinned; one
  list of template-owned paths); building it raised four more (how rendered files merge, which checks gate an update,
  which machine applies it, what never applies without a yes).
- Decision:
  1. **Source: ade-brain's release tags, fetched with git.** The template repo URL and release are in
     `.ade/template.json`: `{"repo": "https://github.com/better-ade/ade-brain", "release": "1.0.0", "commit": "<sha>"}`
     (names and versions only). `bin/update` fetches the tags into `refs/ade-template/*` in the hub's own repo (no
     `gh`, no login: the repo is public; a private fork works through the person's git credentials). The newest
     `vX.Y.Z` tag is "latest"; when ade-cli's daily cache (`~/.config/ade/updates/ade-brain.latest`, story A12) is
     present and fresh, the daily notice reads it instead of the network. An update moves only forward, tag to tag;
     an untagged template commit is never applied.
  2. **One list of template-owned paths:** `templates/owned-paths`, one glob per line, read by `bin/init` (to record
     the base) and `bin/update` (to decide what it may touch). Three kinds:
     - **copied** (`bin/**`, `templates/**`, `tests/**`, `.ade/rules.md`, `.githooks/**`, `_bmad/**` minus config):
       replaced when the owner never changed them, otherwise merged as below;
     - **rendered** (`CLAUDE.md`, `README.md`, `ACCESS.md`, `.claude/agents/<persona>.md`): the base is the *old*
       release's template rendered with the hub's current values by the *new* release's renderer, so that only the
       template's own change shows;
     - **settings** (`.claude/settings.json`, folders' `.claude/settings.json` from `templates/folder-settings.json`):
       merged as JSON: template-written hooks and permission entries are replaced by the new release's, entries the
       owner added are kept.
     Everything not listed is the owner's and is never read for writing. New `hub.conf` keys are appended with their
     defaults; an existing value is never changed.
  3. **Owner edits merge three ways** (`git merge-file`: base = the old release's file, ours = the hub's, theirs = the
     new release's). Any conflict stops the whole update with both sides shown; nothing is half-applied.
  4. **Apply on a branch, then fast-forward.** `bin/update` works in a temporary git worktree on
     `ade-update/<release>`: write files, run the gate, commit as the owner (standard shape, release notes in
     Overview), then fast-forward `main`. Red or a conflict: the worktree and branch are removed; `main` was never
     touched.
  5. **The gate:** `bin/doctor`, then the tests of every changed `bin/` script (`tests/test_<name>.sh`) plus
     `tests/test_root.sh` and the settings tests. The nightly auto update runs the full `bash tests/run.sh` instead,
     since nobody waits for it. `bin/update --full` runs the full suite interactively.
  6. **One machine applies; the rest pull.** Before applying, `bin/update` fetches the hub's own upstream and refuses
     unless `main` equals it. After the commit, the nightly run pushes; a rejected push (another machine got there
     first) drops the local commit and pulls theirs. Other machines receive the update through `ade update` /
     `bin/sync` as today.
  7. **Never without a yes** (even with `HUB_UPDATE=auto`): a conflict, a red gate, a change to hooks or permission
     rules (settings kind) or `.githooks/`, a change to `templates/owned-paths` itself, or a major release. These are
     announced and wait for `bin/update` in a terminal, or, except a conflict or a red gate, for the owner's yes to the
     update's `bin/chat ask` on a chat locked to the owner (story U8). That yes counts only after the owner's Allow on
     `bin/chat answer`, and covers only the release commit and plan asked about; the next `bin/sync --auto` applies it
     through the same gate. `in_agent_session` (bin/lib.sh) refuses `bin/update` in an agent session; a scheduled job may
     run only `bin/update --nightly`, which applies only what this rule allows.
  8. **Hubs from before U1** have no `.ade/template.json`: the base is the release tag whose copied files match the
     hub's most (ties: the newer tag), recorded on the first update.
  9. **ade-cli** keeps `ade update` as it is (the hub's own upstream) and adds `ade hub update [--all]`, which runs
     each hub's `bin/update`; a hub without `bin/update` is told to pull the template once by hand (a printed
     one-line command), after which it updates itself.
- Consequences:
  - Hubs stop falling behind; the owner's folders, journal, memory, STATE, keys and values are outside the update's
    reach by construction, not by care.
  - Template authors must keep `templates/owned-paths` true: a new template file not listed never reaches a hub (a
    test in the template checks every tracked template file is listed or explicitly excluded).
  - The renderer must stay able to render an older release's templates; a renderer change that cannot is a major
    release (so it waits for a yes).
  - Trust: an auto update runs code from ade-brain's tags on every hub. It is limited to non-hook, non-permission
    changes and gated by the tests, but a compromised release tag is still the main risk; signing tags is a follow-on.
  - Merging JSON settings is new code with its own tests; it is the riskiest part of the build and gets the
    adversarial pass's attention first.
