# 0009: Everything a hub gets lives in `hub/`

- Status: **Accepted** (owner, 2026-11-30: "Approve both", for H1 and H2; the owner chose the `hub/` folder on 2026-11-30: "we need a clean separation what goes to the
  project and what goes to the hub template").
- Context: ade-brain is two things in one root.
  - The template's **own project**: its stories, ADRs, session log, CHANGELOG, CI and the tests of the template.
  - The **skeleton every hub gets**: `bin/`, personas, templates, the hub's `CLAUDE.md`, hooks and settings, and
    `journal/`, `memory/`, `projects/`, `ops/`.

  Four problems follow from sharing the root:
  1. `bin/init` copies the whole tree (a `tar` minus `.git`, `hub.conf`, `repos`, `_bmad-output`). So every new hub
     also gets the template's stories, session log, CHANGELOG and template-only tests.
  2. `templates/owned-paths` ships every tracked file it doesn't exclude. A new template-only file ships by default
     until someone remembers to exclude it.
  3. `copied tests/**` sends the template's own tests to hubs. Tests that assume a template checkout then fail in a
     real hub, which is what U3 had to work around.
  4. The hub's `.claude/settings.json` is the template repo's own settings. The hub's hooks therefore fire while the
     template is worked on, writing hub journal entries (`journal/2026-11-*.md`) into the template.
- Decision:
  1. **`hub/` is the hub.** Every file a hub gets, and only those, lives under `hub/` at the path it has in a hub
     (`hub/bin/init` becomes a hub's `bin/init`). That includes `hub/.claude/settings.json`, `hub/journal/README.md`,
     `hub/memory/MEMORY.md`, the hub templates and the hub-safe tests (`hub/tests/`).
  2. **The root is the template project.** `docs/`, `.ade/` (session, context, decisions), `_bmad-output/`,
     `CHANGELOG.md`, `VERSION`, `.github/`, the template's own tests (`tests/`, which may test `hub/` as a checkout)
     and a root `.claude/settings.json` with the template's development settings and none of the hub's hooks.
  3. **Inside a hub, nothing moves.** A hub's root is the contents of `hub/`, with the same paths it has today. Only a
     release's *source* paths change: `bin/init` copies `hub/` and nothing else. `bin/update` reads a release's files
     from `<release>/hub/`, and `hub/templates/owned-paths` lists paths relative to `hub/`.
  4. **No exclude list for project files.** Nothing outside `hub/` can reach a hub, so the `exclude` lines for
     `docs/**`, `CHANGELOG.md`, `.github/**`, `.ade/session.md` and so on go. What stays are the owner's paths inside
     `hub/` (journal, memory, `.ade/context/` of the hub, `hub.conf`).
  5. **A release is applied by its own updater.** A hub's existing updater (1.1.x) expects release files at the
     release root. Against a `hub/` release it must refuse safely, with "this release needs a newer updater", and must
     never read a missing file as a deletion. Then:
     - `ade update` (ade-cli) and `HUB=<hub> <release>/bin/update` run the *new* release's updater against the hub, as
       U2's bootstrap already does;
     - the nightly run does the same, through ade-cli.
     This is a major-shaped change to the release layout. It ships as **ade-brain 2.0.0**, and the CHANGELOG says how
     a 1.x hub reaches it.
- Consequences:
  - A one-time `git mv` of the hub files into `hub/`, with every path in `bin/`, the tests, CI and docs updated.
  - The release diff is large but mechanical.
  - The template's development loses nothing, and new hubs stop carrying template history.
  - Hubs keep their layout.
  - `tests/test_root.sh` checks the client-neutral rule over both halves.
- Stories: **H1** (the hub folder: the move, `bin/init`, the two settings, the two test halves) and **H2**
  (existing hubs reach the `hub/` layout: the release's own updater, the old updater's safe refusal, the 2.0.0
  release notes). H1 before H2; both after U3 and 1.1.1.
