# Linked hubs (`bin/link`, story HS3; HS3a and HS3a-2 built)

The decision record is ADR 0011, `.ade/context/decisions/0011-one-writer-per-hub-sharing-by-read-only-links.md`.
HS3b (reading) and HS3c (invite, join) add to this file.

- **Commands:** `bin/link <name> <git-url> [--owner <who>] [--own] [--joined] [--member] [--yes|--ref R]` links;
  `bin/link --own <name> [--yes|--ref R]` marks a link as your own; `bin/link --remove <name> [--yes|--ref R]` deletes
  `hubs/<name>/LINK.md` (then `hubs/<name>/` and `hubs/` when empty) and `.local/hubs/<name>/` (fetch and class).
  `bin/link --refresh [--auto]` fetches every link again (below); no question, any session, always exit 0.
- **Exit codes:** 0 done; 1 no, no answer, no terminal, a `--ref` that is not this call's approved ask, a link to
  another repo under that name, a failed fetch (`could not fetch <url>: timed out`, `...: over the size cap (<N> KB,
  AGENT_LINK_MAX_KB)`, else `... (check the URL and that you can read it)`), or a lock still busy after
  `AGENT_LOCK_WAIT` (`another sync is running; nothing changed`, `hubs/<name> is being refreshed; nothing changed`);
  2 bad input or usage, or `--yes`/`--own` in an agent session; 3 asked (an agent session; nothing linked yet).
  Messages are one stderr line `link: <reason>`.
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
  - `<name>/lock/`: the link's lock, a `sync_lock_take` lock (`pid`, `start`; stale when its pid is gone or reused, or
    with no pid after 10 s). Held by a refresh while it fetches that link, and by a link, re-link, `--own` or
    `--remove` while it changes it. A link over a stale one takes it; nothing is left after.
  - `<name>/skipped`: one line, why the last refresh did not fetch: `offline` (the fetch timed out: exit 124),
    `budget` (under 2 s left before the deadline, and less than `AGENT_LINK_TIMEOUT`: not tried), `over the size cap
    (<N> KB, AGENT_LINK_MAX_KB)`, `failed: offline or refused (check the URL and that you can read it)` (any other
    failure), `refused: the repo: line of hubs/<name>/LINK.md is not a URL bin/link takes` (no fetch), `failed: could
    not set up <dir>/repo.git`. Fixed words only, picked by exit code, never from git's words (see the refresh below).
    Removed by the next good fetch. A link leaves it.
  - `<name>/fetched`: the UTC time (`YYYY-MM-DDTHH:MM:SSZ`) of the last good refresh fetch.
  - `<name>/tried`: epoch seconds when a refresh fetch of the link last started, whatever came of it (the refresh's
    order). Not written for a link skipped without a fetch.
  - `.refresh/`: the refresh's own lock (one refresh at a time; a second one does nothing, so each link is fetched
    once; a killed refresh's lock, its pid gone, is cleared by the next). `.last-refresh`: epoch seconds of the end of
    the last refresh that skipped no link for the budget (the `--auto` throttle).
  - `.pending/<ref>`: one per agent ask, holding `git hash-object` of `link\0<args without --ref R>\0...`. Kept while
    the ask is pending or denied; removed by the one run that uses it after the yes. Written only when new (no file or
    symlink there; opened with `set -C`); else exit 1, nothing changed.
  - `.tmp-<name>.XXXXXX/`: a fetch in progress; removed on exit. A failed fetch leaves no LINK.md and no `repo.git`.
- **Every git call on a link** (`link_git_at`, `link_init_at`, `link_fetch_at` in bin/lib.sh): `-c
  core.hooksPath=/dev/null`, `protocol.allow=never` with only https, ssh (and file in tests) allowed, `--git-dir`
  explicit with `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, `GIT_OBJECT_DIRECTORY` and
  `GIT_ALTERNATE_OBJECT_DIRECTORIES` unset, `GIT_TERMINAL_PROMPT=0`, `GIT_SSH_COMMAND=ssh -o BatchMode=yes -o
  ConnectTimeout=15`, `GIT_NO_LAZY_FETCH=1`; init uses `--template=` (no template hooks). The fetch runs under
  `run_timeout` (`AGENT_LINK_TIMEOUT`, default 60 s; exit 124), an external `timeout` running `env ... git` (never a
  shell function), and under the size cap (below). git's own messages are never shown (they hold the remote's text).
- **The size cap** (`link_fetch_at`, story HS3a-2): `AGENT_LINK_MAX_KB` KB (default 102400, 100 MB; at least 1, so 0
  reads as 1) for the add's fetch and the refresh's. git has no fetch-side input limit, so the fetch runs in a subshell
  under `ulimit -f <KB>` with `-c fetch.unpackLimit=1` (all it gets is kept as one pack, never as loose objects).
  - The limit is per file: the pack, its `.idx` and its `.rev` may each reach the cap, so a fetch writes at most about
    3 times the cap on disk.
  - The pack over it: index-pack is stopped by SIGXFSZ before any ref moves; the fetch returns 3 when an
    `objects/pack/tmp_pack_*` of the full cap is on disk (measured, never read from git's words). Every `tmp_*` there
    is removed before the fetch (a cut pack a killed fetch left would read as this one's) and after it. The previous
    `refs/linked/head` and its objects stay. git's own exit 3 is read as 1.
  - An index file over the cap is not measured: that fetch fails as `failed: offline or refused (...)`.
  - The cap bounds disk only. CPU and memory (a delta bomb: a small pack that expands hugely) are bounded only by the
    fetch's timeout (`AGENT_LINK_TIMEOUT`, default 60 s).
- **The refresh** (`bin/link --refresh [--auto]`; `bin/sync --auto` runs it with `--auto`):
  - With no `hubs/*/LINK.md` it writes nothing and says nothing. A symlinked `hubs`, `.local` or `.local/hubs`: one
    `refused` line, nothing done.
  - Deadline: `AGENT_LINK_DEADLINE` (epoch seconds) when set, else now + `AGENT_LINK_BUDGET` (s, default 90). Each
    fetch gets `left <AGENT_LINK_TIMEOUT>` (`left` in bin/lib.sh: the smaller of that and the time to the deadline).
    A link the deadline leaves under 2 s, and less than its full `AGENT_LINK_TIMEOUT`, is skipped as `budget`, not
    tried (a fetch cut that short tells nothing); so is each remaining link, not only the first.
  - Order: the links tried longest ago first (`tried`; never tried: first; then by name), so one that hangs goes last
    the next time and cannot starve the others.
  - `--auto` only: nothing when `.last-refresh` is under 1500 s (25 minutes) old; a time in the future counts as none.
    A run that skipped a link for the budget writes no `.last-refresh`, so the next `--auto` run refreshes again. By
    hand it always runs.
  - One refresh at a time (`.local/hubs/.refresh`, never waited for). For each `hubs/<name>/LINK.md` (a valid name, a
    regular file, no symlink): the link's lock, never waited for (a live holder: `skipped link <name>: busy` by hand,
    nothing under `--auto`); LINK.md looked at again under the lock (gone: nothing, its emptied dir removed). The
    `repo:` line must pass `link_url_ok`. A `repo.git` whose origin is not that URL (LINK.md re-linked on another
    machine) is removed with this machine's `class`, then made again from LINK.md, as on a machine with no `repo.git`
    yet (a LINK.md that came with a sync).
  - Nothing is written through a symlink in `.local/hubs/`: a symlinked `<name>` dir or `<name>/lock` skips the link
    (`refused: a symlink in .local/hubs/<name>` by hand); a symlinked `repo.git` is removed (the link only) and made
    again; `fetched` and `.last-refresh` are removed before they are written.
  - It writes only in `.local/hubs/`, never under `hubs/`, and never takes the hub's sync lock.
  - The reason a fetch failed comes from its exit code only: 124 (the timeout) is `offline`, 3 the size cap, anything
    else `failed: offline or refused (...)`. git's stderr goes to /dev/null, never read. Its words cannot pick the
    reason: over ssh the server's stderr reaches git unprefixed, and its disconnect text reaches ssh's own log; a
    server's error line may hold a newline, so a line that looks like git's own can be the server's. The local
    client's words cannot be told from the server's, so a fast local failure (the host does not resolve) reads
    `failed: offline or refused`, not `offline`.
  - Output: by hand `fetched hubs/<name> at <short sha>` or `skipped link <name>: <reason>` per link. Under `--auto`
    (into the sync log) only `<UTC time> skipped link <name>: <reason>`, and only when `skipped` did not already hold
    that reason (so an offline link is logged once, not every run).
- **The lock race** (story HS3a-2): a link and `--remove` take the hub's sync lock (`sync_lock_path`), then the link's
  lock; `--own` the link's lock only; each waits at most `AGENT_LOCK_WAIT` (default 30) seconds, else exit 1 with
  nothing changed. So `bin/sync` never stages, commits or rebases (`--autostash`) in the middle of a change to
  `hubs/<name>/`, and a refresh never fetches into a link being changed. The refresh takes `.refresh` then a link's
  lock; bin/link the sync lock then a link's lock; bin/sync runs the refresh before taking its own lock: no cycle.
  `LINK.md` is still written through a temp file and `mv` (never half there), and `bin/sync` commits with `--only`
  (the worktree as it is, so a removal is never lost).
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
  - `--auto` only, after the `HUB_AUTO_SYNC=0` exit and before its lock: `export AGENT_LINK_DEADLINE=now +
    AGENT_LINK_BUDGET` (default 90 s, one deadline for every network step of the run; HS3c's `bin/join --requests`
    reads the same), then `bin/link --refresh --auto` with its output appended to the sync log. Its exit is ignored: a
    refresh never fails the sync. With `HUB_AUTO_SYNC=0` nothing refreshes; `bin/doctor` then says `WARN linked hubs
    links are not refreshed: auto sync is off (HUB_AUTO_SYNC=0); run bin/link --refresh by hand` (only when a
    `hubs/*/LINK.md` exists; it needs no network).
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
- **Variables:** `AGENT_CONFIRM_WAIT` (terminal wait, s), `AGENT_LINK_TIMEOUT` (one fetch, s, default 60),
  `AGENT_LINK_DEADLINE` (epoch s; bin/sync --auto exports it), `AGENT_LINK_BUDGET` (s from now to that deadline,
  default 90), `AGENT_LINK_MAX_KB` (the size cap, KB, default 102400), `AGENT_LOCK_WAIT` (the lock waits above, s,
  default 30), `AGENT_LINK_FILE_OK` (tests only: file:// URLs). Each number is read only when it is digits (at most
  10; `link_num` in bin/lib.sh), else its default. Later slices: `AGENT_NO_LINKED` (HS3b), `HUB_OWNER_EMAILS` (HS3c).

## The test that their code never runs

`tests/test_link.sh hs3a_their_code_never_runs` (HS3 AC 6) covers `bin/link` and `bin/sync --auto` (HS3a) and
`bin/link --refresh` with a new commit of theirs to fetch (HS3a-2). HS3b adds both `bin/context` forms to the same
test, each run under the same hostile HOME (an absolute `core.hooksPath` and a required smudge filter) before its checks. Its control proves that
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

## Checked at build time (HS3a-2)

- **A fetch-side size limit** (2026-12-09, git 2.50.1 (Apple Git-155), bash, `file://` repos, no network): git has
  none (`receive.maxInputSize` is the push side only; `transfer.unpackLimit`/`fetch.unpackLimit` only choose a pack
  or loose objects). Under `ulimit -f <KB>` (bash counts 1024-byte blocks; zsh 512) with `fetch.unpackLimit=1`, a
  fetch over the limit exits 128, `refs/linked/head` does not move, and `objects/pack/tmp_pack_*` is left cut at
  exactly `<KB> * 1024` bytes. Under the limit it exits 0 and leaves no `tmp_*`.
