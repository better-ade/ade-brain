# Linked hubs (`bin/link`, story HS3; HS3a built)

The decision record is ADR 0011, `.ade/context/decisions/0011-one-writer-per-hub-sharing-by-read-only-links.md`.
HS3a-2 (the refresh), HS3b (reading) and HS3c (invite, join) add to this file.

- **Commands:** `bin/link <name> <git-url> [--owner <who>] [--own] [--joined] [--member] [--yes|--ref R]` links;
  `bin/link --own <name> [--yes|--ref R]` marks a link as your own; `bin/link --remove <name> [--yes|--ref R]` deletes
  `hubs/<name>/LINK.md` (then `hubs/<name>/` and `hubs/` when empty) and `.local/hubs/<name>/` (fetch and class).
  `--refresh` comes in HS3a-2.
- **Exit codes:** 0 done; 1 no, no answer, no terminal, a `--ref` that is not this call's approved ask, a link to
  another repo under that name, or a failed fetch; 2 bad input or usage, or `--yes`/`--own` in an agent session; 3
  asked (an agent session; nothing linked yet). Messages are one stderr line `link: <reason>`.
- **Input:** name `^[a-z0-9][a-z0-9-]{0,39}$`. URL (`link_url_ok`): `https://<host>/<path>`, `git@<host>:<path>` or
  `ssh://git@<host>[:port]/<path>`; host `[A-Za-z0-9.-]`, path `[A-Za-z0-9._/-]`; no `..`; at most 200 characters; a
  CR is refused, not removed (a caller that reads a URL from text strips CR first). `file:///` only with
  `AGENT_LINK_FILE_OK` set (tests only). Owner `^[A-Za-z0-9._ -]{1,40}$`, default the name.
- **`hubs/<name>/LINK.md`** (tracked, written last, through a temp file): `repo: <url>`, `owner: <who>`,
  `since: <UTC YYYY-MM-DD>`, then `joined: yes` (`--joined`, what `bin/join` passes) and/or `member: yes` (`--member`).
  Never a class: a `class:` line is ignored. A re-link of the same repo keeps `since:`, the flags, and the owner
  unless `--owner` is given; a re-link to another repo is refused (remove first).
- **`.local/hubs/`** (gitignored with `.local/`):
  - `<name>/repo.git`: a bare repo. Origin fetches the URL; its push URL is `/dev/null/no-push` (no push can work, and
    no remote helper is looked up). The fetch is `--depth 1 --no-tags --no-recurse-submodules --filter=blob:limit=1m
    origin '+HEAD:refs/linked/head'`. Never checked out: no file, hook, filter, symlink or submodule of theirs is on
    disk. Its config is git's own; the guards are per call (below).
  - `<name>/class`: `own` or absent. Untracked, per machine, written only by a person (`--own`). `link_class <name>`
    (bin/lib.sh) reads it; nothing reads a class from LINK.md.
  - `<name>/lock/`, `<name>/skipped`: HS3a-2's (the refresh). A link over them leaves them and replaces only
    `repo.git`.
  - `.pending/<ref>`: one per agent ask, holding `git hash-object` of `link\0<args without --ref R>\0...`. Kept while
    the ask is pending or denied; removed by the one run that uses it after the yes. Written only when new (no file or
    symlink there; opened with `set -C`); else exit 1, nothing changed.
  - `.tmp-<name>.XXXXXX/`: a fetch in progress; removed on exit. A failed fetch leaves no LINK.md and no `repo.git`.
- **Every git call on a link** (`link_git_at`, `link_init_at`, `link_fetch_at` in bin/lib.sh): `-c
  core.hooksPath=/dev/null`, `protocol.allow=never` with only https, ssh (and file in tests) allowed, `--git-dir`
  explicit with `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, `GIT_OBJECT_DIRECTORY` and
  `GIT_ALTERNATE_OBJECT_DIRECTORIES` unset, `GIT_TERMINAL_PROMPT=0`, `GIT_SSH_COMMAND=ssh -o BatchMode=yes -o
  ConnectTimeout=15`, `GIT_NO_LAZY_FETCH=1`; init uses `--template=` (no template hooks). The fetch runs under
  `run_timeout` (`AGENT_LINK_TIMEOUT`, default 60 s; exit 124). git's own messages are never shown (they hold the
  remote's text).
- **Who says yes** (`confirm` and `person_only` in bin/lib.sh):
  - `--yes` and `--own` refuse in an agent session (`in_agent_session`), exit 2, before anything is read or written.
  - At a terminal (stdin and stderr a tty): the question on stderr, `[y/N]`, at most `AGENT_CONFIRM_WAIT` seconds
    (default 300); only y or yes is a yes. No tty, no answer or anything else: exit 1.
  - In an agent session with no `--ref`: one `bin/chat ask` (the question on stdin), never a wait. Chat exit 2 (looks
    like a secret) or any other failure: exit 1, no pending file. Else the pending file, `asked <ref>; after the yes,
    run the same command with --ref <ref>` on stdout, exit 3.
  - With `--ref R` (any session): R must match `^[a-z]{5}$`, have a pending file whose hash equals this call's, and
    `bin/chat asked R` must say `approved`; the pending file is removed first (one use). Else exit 1, nothing changed.
  - The link question: `Link hubs/<name> to <url>? This copies all of it (every folder, ACCESS.md, memory) to this
    machine.` plus ` As your own: non-Anthropic providers may read it.` with `--own`. Before it, stdout says `this
    copies all of <url> (every folder, ACCESS.md, memory) to this machine`.
- **The `.gitignore` check** (`hubs_gitignore_ok [name]` in bin/lib.sh, patterns only, `git check-ignore
  --no-index`): `hubs/<name>/x` is ignored and `hubs/<name>/LINK.md` is not. The template's four lines `hubs/*`,
  `!hubs/*/`, `hubs/*/*`, `!hubs/*/LINK.md` pass. `.gitignore` is not updated by bin/update (owned-paths: exclude), so
  an older hub adds the lines by hand. When they are missing, `bin/link` still links and then prints one stderr line
  `link: note: bin/sync skips hubs/ until .gitignore has the lines ... (see .ade/context/linked-hubs.md)`.
- **`bin/sync`** (`--yes` and `--auto`): `hubs` is in PATHS.
  - Any `.git` under `hubs/` (`find hubs -name .git`, dot-named dirs such as `hubs/.x/.git` included): `refused: a
    repo inside hubs/ (<path>); nothing synced`, exit 1, nothing staged.
  - Only when `hubs/` exists or is tracked: without the `.gitignore` lines, one line `skipped hubs/: .gitignore lacks
    ...` per run, and the rest is synced.
  - `hubs` is added alone with `git add -A` (a removed last link is committed); the other paths as before (a deleted
    `docs/` is never committed). Of what is staged under `hubs/`, only `hubs/<name>/LINK.md` is committed, and only
    as one regular-file entry (index mode `100644`, stage 0) or its removal: a symlink (`120000`) or a repo (`160000`)
    LINK.md stays staged, uncommitted.
- **Permissions**, the same rules in both files, nothing allowed:
  - The root's `.claude/settings.json` (paths from the hub root): ask `Bash(*bin/link*)`, `Bash(*bin/invite*)`,
    `Bash(*bin/join*)`, `Bash(*.local/hubs*)`, `Edit(/hubs/**)`, `Write(/hubs/**)`; deny `Read(/.local/hubs/**)`,
    `Edit(/.local/hubs/**)`, `Write(/.local/hubs/**)`.
  - `templates/folder-settings.json` (folder sessions, `projects/<x>` and `ops/<x>`): the same, with `//**/` for `/`
    (`Edit(//**/hubs/**)`, `Read(//**/.local/hubs/**)` and so on).
- **Variables:** `AGENT_CONFIRM_WAIT` (terminal wait, s), `AGENT_LINK_TIMEOUT` (fetch limit, s), `AGENT_LINK_FILE_OK`
  (tests only: file:// URLs). Later slices: `AGENT_LINK_DEADLINE` (HS3a-2), `AGENT_NO_LINKED` (HS3b),
  `HUB_OWNER_EMAILS` (HS3c).

## The test that their code never runs

`tests/test_link.sh hs3a_their_code_never_runs` (HS3 AC 6) covers `bin/link` and `bin/sync --auto` in HS3a. HS3a-2
adds the refresh (`bin/link --refresh`) and HS3b both `bin/context` forms to the same test, each run under the same
hostile HOME (an absolute `core.hooksPath` and a required smudge filter) before its checks. Its control proves that
HOME's hook fires on a plain fetch. The hub's own test remote gets `core.hooksPath=/dev/null`: a real remote is a
server and never reads the person's HOME.

## Checked at build time (HS3a)

- **Check 5, `git fetch --filter` and lazy fetch** (2026-12-09, git 2.50.1 (Apple Git-155), a local bare repo over
  `file://`, a dead origin `http://127.0.0.1:9/x`, no network):
  - With `uploadpack.allowFilter=true` the fetch above exits 0. A 2 MB blob is omitted and a small one is present.
    git itself sets `remote.origin.promisor=true` and `remote.origin.partialclonefilter=blob:limit=1048576`, marks
    the pack `.promisor` and writes `shallow`.
  - With origin then pointed at the dead address, `GIT_NO_LAZY_FETCH=1`: `cat-file -e <omitted>` exits 1 and
    `cat-file -s <omitted>` exits 128 ("could not get object info"); no `git remote-http` runs.
  - Without `GIT_NO_LAZY_FETCH`, `cat-file -s` starts a lazy fetch (`git remote-http` to the dead origin) and exits
    128 ("could not fetch ... from promisor remote"). So the variable is what stops it.
  - `-c remote.origin.promisor=false` does not stop the lazy fetch (the `.promisor` pack still marks the objects).
  - A server without `uploadpack.allowFilter`: "warning: filtering not recognized by server, ignoring", exit 0, the
    whole blob fetched. The filter is then no limit; HS3b's 200 KB read check is.
  - `GIT_NO_LAZY_FETCH` is in git 2.44 and later (as far as known; not checked on older git). An older git would
    lazy-fetch a blob from their origin on a read: data only, no code runs. HS3b notes this.
- **Check 6, channel messages during a blocked Bash call:** not checked at build time; the design does not depend on
  it (an agent never waits: it asks and ends). The answer goes in ADR 0011.
- **Checks 1-4 and 7** are HS3c's.
