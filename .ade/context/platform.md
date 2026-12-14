# The platform layer (contract, story V1)

The same hub runs on macOS and on Linux (Ubuntu, a VPS). Every macOS-only call in `bin/` goes through `bin/lib.sh`;
`tests/test_platform.sh` greps `bin/` (comments aside) for `security `, `launchctl`, `osascript` and `stat -f` outside it.

## Detection
- `platform` prints `macos` or `linux` (`uname -s` Darwin = macos). `AGENT_PLATFORM=macos|linux` overrides it only
  with `AGENT_PLATFORM_TEST=1` (tests: `make_hub` exports both, `macos`, so the suite tests the macOS behaviour with its
  stubs on any machine; `tests/test_platform.sh` sets `linux` with fakes). A stray `AGENT_PLATFORM` alone changes nothing.
- A checkout's `.claude/settings*.json` may not set `AGENT_PLATFORM`, `AGENT_PLATFORM_TEST`, `AGENT_SECRETS_DIR`,
  `PASSWORD_STORE_DIR`, `HUB_SECRET_STORE` or `HUB_OP_VAULT` in `env` (`checkout_gate_vars`, part of `provider_checkout_refusal`).
- On Linux, `bin/schedule install` and `bin/work` refuse to run as root (exit 2, "create a user").
- File facts follow the machine's own `stat` (GNU `-c` or BSD `-f`, probed once): `file_mtime`, `file_inode`,
  `file_mode` (octal bits, `700`), `file_owner` (uid).

## Secrets (`bin/secret`, `bin/keys`, `bin/doctor`)
- `secret_store`: `HUB_SECRET_STORE` from `hub.conf` only (`keychain|pass|file|1password`; unset before `hub.conf` is sourced),
  default `keychain` on macOS and `file` on Linux. It never switches by itself when pass appears. `secret_store_refusal`
  (empty = usable): an unknown value; `keychain` off macOS; `pass` not installed and initialised
  (`${PASSWORD_STORE_DIR:-~/.password-store}/.gpg-id`). `secret_store_label`.
- pass: entries `ade/<service>/<name>` (service = `keychain_service`); set with `pass insert -m -f` on stdin.
- file store: `${AGENT_SECRETS_DIR:-${XDG_CONFIG_HOME:-~/.config}/ade/secrets}/<service>/<name>`; folders made with umask 077
  and `chmod 0700`, values 0600, written through a noclobber (`set -C`) 0600 temp file and `mv`. Refused (exit 1): a store
  folder whose low nine bits are not 700 or that is not the user's (the message says `chmod 00700`, which also clears a
  setgid bit), a value file that is not 0600, and any parent up to `$HOME` (or `/`) that is writable by group or others
  without the sticky bit or owned by someone other than the user or root (`dir_loose`).
- `bin/doctor`: `WARN secrets ... the weaker store` for the file store; with pass, a real `pass show` of a stored entry
  without a terminal (`</dev/null`, no `GPG_TTY`), `WARN` when it cannot decrypt (scheduled jobs would fail); `WARN secrets
  file store` naming the entries left in the file store after a switch to another store.
- `secret_get`, `secret_has`, `secret_put <name> <value>` (a shell function argument, then read back), `secret_forget`,
  `secret_names`. Names outside the Keychain are `[A-Za-z0-9][A-Za-z0-9._-]*` (exit 2 otherwise). A value is never an
  argument of another program, in a child's environment, or in a log.

### The 1password store (story OP1, `tests/test_secret_op.sh`)
- `HUB_SECRET_STORE=1password` and `HUB_OP_VAULT=<vault>`, both from `hub.conf` only (`hub_policy_vars`, unset before
  `hub.conf` is sourced; `.local/hub.conf` and the environment cannot set them). The vault is letters, digits, spaces,
  `. _ -`, at most 128, starting with a letter or digit, not ending in a space (`op_vault_ok`, as ade-secrets S10); a vault
  with another name is named by its id. The hub has its own `op` calls; it does not use ade-secrets.
- An entry is the Password item `ade.<service>.<name>` (service = `keychain_service`; `op_title`), field `password`.
  `secret_get`: `op read "op://<vault>/ade.<service>.<name>/password"`, the value straight to `bin/secret`'s stdout (never
  captured). `secret_has` and `secret_names`: `op item list --vault <vault> --format json`, titles only; `--list` prints
  the bare names of this service. `secret_put` and `secret_forget` return 1 without calling `op`; `bin/secret --set`
  exits 3 ("add the item ade.<service>.<name> in the 1Password app (field password); bin/secret never passes a value to
  op") and `--forget` exits 3 ("delete the item in 1Password; bin/secret never deletes there"), reading no value, so
  `bin/keys set` prints the same line and stores nothing.
- Every `op` call: `timeout HUB_OP_TIMEOUT op ...`, stdin `/dev/null`, `op`'s stderr dropped (`_op`). `HUB_OP_TIMEOUT` is
  whole seconds 1 to 300, default 30 (unset or empty); any other value exits 2 before any `op` call. It may come from the
  environment or `hub.conf`.
- Each command's one check is `op vault list --format json` (`op_check`; never `op whoami`, which says "not signed in"
  even when the desktop-app integration works); the vault matches by name or id, exactly.
- Exits and messages (stderr, never a value, never `op`'s own words): `op` missing 1 "HUB_SECRET_STORE=1password, but the
  op command is not installed"; vault unset or not plain 1 "HUB_SECRET_STORE=1password needs HUB_OP_VAULT in hub.conf";
  a failed `op` call 5 "1Password is locked or not signed in: unlock the app, approve the prompt, run again"; past the
  deadline 5 "1Password did not answer in N s"; vault not listed 1 "no vault named V"; after a failed `op read`, the
  item list decides: missing 1 "<name> not stored (add ade.<service>.<name> in 1Password)", listed 1 "could not read
  <name> from 1Password (...)". `bin/secret <name>` still refuses `ssh.*` (any letter case) in an agent session, and on
  this store any name whose item title, lowercased, is `ade.*.ssh.*` (a service may end in `.ssh`), before any `op` call;
  anything else is read there, and the 1Password approval prompt on the person's screen is the check. `bin/ssh-guard`
  asks before any `op://` and any `ssh.<name>` after a `.` (`.ade/context/access.md`).
- `bin/doctor`: `OK secrets 1Password, vault V (op vault list answered ...)`; `WARN` when `op` is missing, locked, not
  signed in, silent past the deadline or the vault is not listed; `MISSING` when `HUB_OP_VAULT` is unset or not plain.
- `op` facts, confirmed 2026-12-10 against op 2.41.1 from its `--version` and `--help` only (no account call): `op read
  <reference>` prints the value and a newline (`-n` drops it); `op item list` takes `--vault`, `--format json`; `op vault
  list` lists the vaults the user can read; `--format json` is global. Taken from ade-secrets S10 (docs/contract-v2.md) and
  still for the owner's manual check in the story: `op read`'s exit codes for a missing item against a locked app, that
  `op item list --format json` holds no value, what a locked app does with `op vault list`, and whether vault names match
  case-sensitively.

## Scheduled jobs (`bin/schedule`)
- `install` is a person's (story CT2): in an agent session (`in_agent_session`) it exits 2, writing and loading nothing, a
  dry install too. `status` and `uninstall` still answer there.
- macOS: launchd, unchanged (`launchd_bootout`, `launchd_bootstrap`, `launchd_loaded` in `bin/lib.sh`).
- `bin/chat stop` disables the chat job through the layer: `launchd_disable` + `launchd_bootout` on macOS,
  `systemctl --user disable --now ade-<hub>-chat.service` on Linux. The chat job (both platforms) needs `HUB_CHAT=telegram`
  and `hub_name_claim` (this hub owns its name on the machine).
- Linux: systemd **user** units in `${AGENT_SYSTEMD_USER_DIR:-${XDG_CONFIG_HOME:-~/.config}/systemd/user}`:
  `ade-<hub>-<job>.service` (oneshot, `ExecStart=/bin/bash "<hub>/bin/<job>"`, sync with `--auto`, logs appended to
  `$(state_dir)/logs/<job>.log`) and `ade-<hub>-<job>.timer` (briefing `Mon..Fri *-*-* HH:MM:00`, monitor and sync
  `*:0/30`, `Persistent=true`). Values are escaped for systemd (`%` as `%%`, `$` as `$$`; `systemd_escape`), arguments
  and each `Environment=` assignment quoted whole; the hub name must match `^[A-Za-z0-9._-]+$` (exit 2); a unit that fails
  to enable fails the install (exit 1). With `HUB_CHAT=telegram`: `ade-<hub>-chat.service` (`bin/chat start`, `Restart=always`),
  removed on install otherwise; `HUB_AUTO_SYNC=0` removes sync. Install runs `systemctl --user daemon-reload`, turns
  lingering on (`loginctl enable-linger`, once), `enable --now` each unit; uninstall `disable --now` and removes the files;
  status prints `loaded|absent <unit>` from `is-active`.
- ADE Computer (story CT1): a container with no user service manager, marked by `/etc/ade-computer-image` (its image
  writes it; `AGENT_COMPUTER_IMAGE` names another file only with `AGENT_PLATFORM_TEST=1`). When `daemon-reload` fails and
  the marker is there, install removes the units, writes the jobs to `<state dir>/schedule/run` (one name per line, 0600,
  replaced whole), prints `schedule: the ADE Computer runs these jobs: ... (bin/schedule run)`, exit 0, and says in a second
  line when no runner is on. Refused there with exit 2, changing nothing: a briefing time over 23 or 59, and a hub whose
  name another hub has (uninstall too). Exit 1: the record cannot be written or removed. `status` also lists as `absent`
  a job turned on since the install (not chat). Where systemd works, install removes `schedule/run`.
  - `bin/schedule run`: the foreground runner the computer's start script keeps. It reads `schedule/run` every 5 s (known
    names only), so install, `bin/chat stop` and uninstall need no signal. The units' times, commands, PATH, TERM and
    logs, in a clean environment: `clean_env_names`, `TZ`, `AGENT_STATE`, and what the image sets (`DISPLAY`,
    `PLAYWRIGHT_BROWSERS_PATH`, `DISABLE_AUTOUPDATER`, `ADE_NO_AUTO_UPDATE`, `ADE_NO_CLAUDE_UPDATE`).
  - `schedule/last-<job>` keeps a job's last time, written before it starts: none = wait for the next time; older = run
    once (`Persistent=true`); a missed briefing only later that same weekday, never the next day; a job still running
    skips that time. A time or log that cannot be written: no start, said once.
  - Times are in the runner's zone: UTC in a container unless `TZ` is passed to it.
  - One runner per hub (`schedule/lock`, `sync_lock_take`); one that no longer owns the lock ends. Exit 2, one line,
    nothing started: an agent session, root, macOS, another hub's name (`hub-path`), no record, a live runner. Exit 1:
    the state folder cannot be written. Exit 0: TERM, INT, HUP, QUIT, uninstall, or the hub's folder moved or `hub-path`
    names another hub.
  - It ends its children first (TERM, 10 s, then KILL): jobs by process group, with the groups their processes lead
    (`timeout`); chat by its own pid and `chat/lock/session.pid`, as the watcher that deletes the channel's `.env` must
    outlive the session. `schedule/chat.pid` names the runner's session: after a KILL of the runner the next one, or
    uninstall, ends it, and deletes an `.env` whose session is gone (`chat_env_sweep`).
  - For the computer's start script: the hubs are the state folders with a `schedule/run`, each one's folder in its
    `hub-path`. Look for them all the time, as install can come long after the boot, and start a runner as the user, never
    as root. After exit 2 wait before the next try. Stop a runner with TERM and allow it 15 s. Its own lines go to its
    output (say `<state dir>/logs/schedule.log`). It keeps the code it started with until it is started again.
  - `schedule_runs <job>`: a live runner has the job (status, `bin/chat test`); chat counts as absent once it gave up.

## Focus sessions (`bin/work`) in tmux
- `AGENT_TERMINAL=tmux` (default on Linux; any platform on request, ade-cli A6 `ade ui`): the session name is `--name N`,
  else the folder name, with `.` and `:` turned into `_` (`tmux_name`). The hub session is `ade-<hub>` (`tmux_hub_session`).
- When `ade-<hub>` exists: `tmux new-window -d -t =ade-<hub>: -n <name> -c <dir> "bash -l '<launcher>'"` (left in the
  background). Otherwise: `tmux new-session -d -s <name> -c <dir> "bash -l '<launcher>'"`; attach with `tmux attach -t <name>`.
- The command starts with a clean environment: `env -i` with only `HOME PATH TERM LANG LC_ALL USER LOGNAME SHELL TMPDIR
  SSH_AUTH_SOCK XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS` (`tmux_env`), so a caller's variables never reach the session.
- A name starting `ade-` is refused (exit 2); so is a hub whose name another hub on the machine claims (`hub_name_claim`):
  its `ade-<hub>` session would not be this hub's.
- A tmux session `<name>`, or a window `<name>` in `ade-<hub>`, already open: exit 3; `--force` opens `<name>-2`
  (then `-3` ...). tmux
  missing: exit 1 (a dry run still prints the command). `AGENT_TERMINAL=terminal|iterm` on Linux: exit 2.
- `bin/sessions` lists it from the launcher registry, as for any focus session.

## Notifications (`bin/monitor`, `bin/briefing`)
- macOS: `desktop_notify <title> <text>` (osascript), unchanged (`MONITOR_QUIET=1` silences it).
- Linux: a new ALERT is written once as a note event from the monitor's folder to `main` (`bin/notify`, `.ade/context/events.md`),
  text `<the ALERT line> (monitor <script>)`; a chat channel (C5) forwards it. `bin/briefing` shows no notification there.

## CI
- `.github/workflows/ci.yml` runs `bash tests/run.sh` on `macos-latest` and on `ubuntu-latest` (job `ci-linux`), both
  through `better-ade/.github` `verify.yml@v1`.
