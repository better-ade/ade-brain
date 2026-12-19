# BX4: `bin/browser extension install` puts the host in place

Status: **Approved** (owner picked C on the picker, 2026-12-19: "let's build a chrome extension please", "pick C"; then "yes please" to building BX1 to BX8 in order, one at a time). Not built.
Revised 2026-12-19 after the review (findings E18, V5); the owner sees the diff before the build.
Risk: **high** (it writes a file that lets a browser start a program on this machine).
Verification: `bash tests/run.sh`.
After: BX1 (the extension), BX3 (the host and `bin/browser-extension-ids`).

## Today
`bin/browser` has `run`, `mcp`, `login`, `forget`, `install` (Chromium) and `status`. Nothing installs a native messaging host.

## The change
`bin/browser extension install` writes the host manifest `dev.ade.browser.json`:
```json
{ "name": "dev.ade.browser", "description": "ADE Browser", "path": "<hub>/bin/browser-host", "type": "stdio",
  "allowed_origins": ["chrome-extension://<id>/"] }
```
- `<id>` is each id in `bin/browser-extension-ids` (BX3): one `allowed_origins` entry per id, each exact. No wildcard.
  The extension and its key live in better-ade/ade-browser-extension; the hub has neither.
- It goes into each per-user folder whose browser is present:
  - macOS: `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/` and
    `~/Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts/`;
  - Linux: `<config>/google-chrome/NativeMessagingHosts/` and `<config>/BraveSoftware/Brave-Browser/NativeMessagingHosts/`,
    where `<config>` is `${XDG_CONFIG_HOME:-$HOME/.config}` (as `browser_root` does, `bin/lib.sh:1122`);
  - Linux `<config>/chromium/NativeMessagingHosts/` only with `--chromium` (CI).
- "Present" means the browser's own config folder exists. The command makes the `NativeMessagingHosts` folder, not the browser's.
- **Browsers it does not serve are named, not skipped silently.** Chrome Beta, Chrome Canary and Chromium on macOS are not
  supported in this story. Flatpak and Snap browsers (`~/.var/app/com.google.Chrome`, `~/.var/app/com.brave.Browser`,
  `~/snap/chromium`, `~/snap/brave`) run in a sandbox that cannot start a host from the hub, so the command writes nothing
  for them and says why. If it wrote nothing at all, it exits 1 with "no supported browser found".
- **The platform comes from bash.** `bin/browser` passes `--platform "$(platform)"` (`bin/lib.sh:780`), which honors
  `AGENT_PLATFORM` only with `AGENT_PLATFORM_TEST=1` (`bin/lib.sh:778-781`). `bin/browser_host.py` never reads
  `AGENT_PLATFORM` itself, and without `--platform` it uses `sys.platform`.
- **One name per machine: the last hub installed wins.** Running it again from another hub points the manifest there.
  The extension's site lists are keyed by hub (BX2), so the new hub starts with none of the old hub's sites.
- `bin/browser extension status` lists each folder: none, this hub, or another hub (its path).
- It then prints the steps the person does: clone https://github.com/better-ade/ade-browser-extension, open `chrome://extensions`
  (or `brave://extensions`), turn on Developer mode, choose Load unpacked, pick the clone's `extension` folder. There is
  no store listing yet (BX11).

### Source and change
`bin/browser:25` (USAGE)
```bash
USAGE="usage: bin/browser run <folder> | mcp <folder> | login <folder> <url> | forget <folder> | install | status"
```
```diff
-USAGE="usage: bin/browser run <folder> | mcp <folder> | login <folder> <url> | forget <folder> | install | status"
+USAGE="usage: bin/browser run <folder> | mcp <folder> | login <folder> <url> | forget <folder> | install | status | extension install [--chromium] | extension status"
```
The case at `bin/browser:60` gets one new branch, shown as added lines.
```diff
+  extension) shift; python3 "$H/bin/browser_host.py" --extension --platform "$(platform)" "$@" || exit $? ;;   # story BX4: install | status
```
`bin/browser_host.py` gets `--extension install|status`, `--platform macos|linux` and `--id` (prints the id). The id function
are BX3's `extension_ids`.

## Why these limits
- **One origin per pinned id.** Another extension, or a copy with a different key, can't start the host.
- **Only folders of browsers that are there.** The command never creates `~/.config/google-chrome` for a browser the person
  doesn't have.
- **Last install wins.** Chrome allows one manifest per name. `bin/doctor` (BX7) warns when it points to another hub.
- **No silent success.** An install that writes into a folder the browser never reads would look done. A browser it can't
  serve is named, with the reason.
- **No uninstall in this story.** Removing a file outside the hub needs the owner's yes each time.
- **Asks.** Running this command and editing the manifests ask first in agent sessions (BX10).

## Acceptance criteria (`tests/test_browser.sh`, with `HOME` in a temp folder)
1. **manifest_content**: The file has `name`, `type` `stdio`, an absolute `path` to an executable `bin/browser-host`, and one
   `allowed_origins` entry per id in `bin/browser-extension-ids`.
2. **ids_pinned**: Given a malformed line in a copy of `bin/browser-extension-ids` (not 32 letters a-p), install exits 1
   and writes nothing. The shipped file's first id equals the one in `.ade/context/browser-extension.md`.
3. **paths_per_platform**: With `AGENT_PLATFORM=macos` it writes the two Mac folders, and with `linux` the two Linux folders,
   only where the browser's config folder exists. On Linux with `XDG_CONFIG_HOME` set, it writes under that folder and
   not under `~/.config`. Chromium's folder only with `--chromium`.
4. **last_install_wins_and_status**: Given a manifest that points to another hub, install replaces it and says so. Install
   twice from one hub changes nothing. `status` names this hub, another hub, or none, for each folder.
5. **refuses_links**: Given a `NativeMessagingHosts` folder or an old manifest that is a link, then it writes nothing and exits 1.
6. **needs_host_and_ids**: With no `bin/browser-extension-ids`, or a host that isn't executable, it exits 1 and writes nothing.
7. **steps_printed**: The output names the extension repo's address, its `extension` folder, Developer mode and Load
   unpacked, and says there is no store listing yet.
8. **unsupported_platform**: On any other platform it exits 1 with "macOS and Linux only".
9. **unserved_browsers_named**: Given a Flatpak or Snap config folder, or Chrome Beta, Canary or macOS Chromium, then
   nothing is written for it and the output names it with the reason. With no supported browser present the command
   exits 1 with "no supported browser found".
10. **platform_comes_from_bash**: On a Linux test run, `AGENT_PLATFORM=macos` without `AGENT_PLATFORM_TEST=1` still writes
    the Linux folders. Running `bin/browser_host.py --extension install` directly with `AGENT_PLATFORM=macos` set does not
    switch it; only `--platform` does.

## Not in this story
Uninstall. Doctor lines (BX7). The Chrome Web Store. The ask rules (BX10).

## Verification record
Reviewer: the reviewer agent (a subagent that did not build it), 2026-12-20, on 74b0736 (on BX3's 752ed06) in the
story's worktree, clean. Risk high: the build's own review, then this test check and one adversarial pass with the
`security-reviewer` role from ade-agent-registry (the manifest gives access: it lets a browser start a program).

**Verdict: Ready.** The full run was red once (run 1: `test_chat.sh`, a timing check BX4 does not touch) and green
on the second run on the same commit (run 2). CI passes on both jobs. No blocking finding.

### Verification command: `bash tests/run.sh`
Run 1, 00:40:41 to 01:36:57, 3376 s: **red, exit 1**, 74 files ok, 1 FAIL. Verbatim, every line that is not `ok`, then the tail:
```
FAIL  test_chat.sh
Terminated: 15             env PATH="$FAKE/clock:$PATH" FAKE_TICKS="$FAKE/ticks" AGENT_CHAT_FORWARD_EVERY=0 "$@" bin/chat start < /dev/null > /dev/null 2>&1
FAIL: the session did not start
...
ok    test_work.sh
ok    e2e_adopt.sh
ok    e2e_keys_link.sh
ok    e2e_keys.sh
ok    e2e_share.sh
EXIT=1
```
`test_events.sh` (hook_deadline) passed in run 1. The failed check waits 10 s for a fake session to start
(`tests/test_chat.sh:48`); load average during run 1 was 21 to 36. BX4 changes no file `test_chat.sh` uses. `bash tests/test_chat.sh`
alone, three times on each commit, alternating: 74b0736 ok, ok, ok (195 s, 194 s, 195 s); 752ed06 ok, ok, ok (194 s,
198 s, 194 s); load average 15 to 38.

Run 2, same commit, 01:58:34 to 02:57:13, 3519 s: **green, exit 0**, 75 files ok, 0 FAIL (`test_chat.sh` and
`test_events.sh` ok). Verbatim tail:
```
ok    test_update.sh
ok    test_work.sh
ok    e2e_adopt.sh
ok    e2e_keys_link.sh
ok    e2e_keys.sh
ok    e2e_share.sh
EXIT=0
```

### CI, PR #174 (run 50507853899, head 74b0736)
```
ci / verify	pass	52m13s	https://github.com/better-ade/ade-brain/actions/runs/50507853899/job/155845295500
ci-linux / verify	pass	31m44s	https://github.com/better-ade/ade-brain/actions/runs/50507853899/job/155845295303
```
Both jobs `completed` with conclusion `success`; none cancelled.

### Tests: each criterion has a named test the runner calls
`tests/run.sh` runs `tests/test_browser.sh`, whose `ALL` names all ten: AC1 `manifest_content`, AC2 `ids_pinned`, AC3
`paths_per_platform`, AC4 `last_install_wins_and_status`, AC5 `refuses_links`, AC6 `needs_host_and_ids`, AC7
`steps_printed`, AC8 `unsupported_platform`, AC9 `unserved_browsers_named`, AC10 `platform_comes_from_bash`. The ten
alone: ok in 24 s.

Mutation check in a scratch copy (never the worktree), each mutant run against its criterion's test: **28 of 31
caught**. Caught: a `/*` origin; an extra `chrome-extension://*/` origin; the first id only; ids `[a-z]`; `match`,
`search` or ignore-case for `fullmatch`; `strip()` for `rstrip("\n")`; the NativeMessagingHosts link check off; the
manifest link check off; writing before every check is done; making the browser's own folder; Chromium without
`--chromium`; XDG_CONFIG_HOME ignored; python reading AGENT_PLATFORM (name split so the grep misses it); AGENT_PLATFORM
beating `--platform`; `bin/browser` without `--platform`; `bin/browser` passing a raw AGENT_PLATFORM (the grep string
kept in a comment); the host check off; the executable check off; a built-in id when the ids file is missing; the "not
served" lines off; Brave Snap dropped; Chrome Canary dropped; "no supported browser" exiting 0; the "replaced" line
off; rewriting an identical file; status calling another hub "none". Survived, none of them a criterion: the manifest
written 0666; no `O_NOFOLLOW` on the folder open (the race guard); a relative HOME accepted.

### Adversarial pass
Every repro used a temp HOME in the scratch folder; nothing was written to the real `~/Library` or `~/.config`.
- **Links.** A link as NativeMessagingHosts or as the manifest: refused before any write, exit 1 (AC5). Swapped in
  between the check and the write (manifest_state patched to do it): the `O_NOFOLLOW` open fails, nothing goes through
  the link, exit 1; Chrome's manifest, written first, stays, as the builder said. The browser's own folder swapped
  for a link in that window is followed (`O_NOFOLLOW` covers the last part only); that needs the same account, and a
  link there is also what the browser reads.
- **Hub path** `hub q"uo'te \ back<newline>newline $(id) é`: valid JSON; `path` reads back as the exact real path,
  executable; status says "this hub".
- **Origins**: one exact origin per id; the ids file refuses `*`, the origin form, upper case, 31 or 33 letters, a
  trailing space (AC2 and the mutants).
- **Folders**: a browser folder that is not there is never made (AC3); removed between check and write, mkdir fails,
  exit 1. A FIFO as the manifest, or a file as NativeMessagingHosts: refused, nothing written.
- **Platform**: AGENT_PLATFORM without AGENT_PLATFORM_TEST=1 changes nothing (AC10). `bin/browser extension install
  --platform linux` on this Mac wrote `.config/google-chrome/NativeMessagingHosts/dev.ade.browser.json`: a later
  `--platform` in the person's arguments wins over bash's (minor 1).
- **Another hub's manifest**: replaced, with its path named (AC4). An unreadable one (mode 000) shows as "another hub
  (no path in it)", passes the checks, then fails at the write after Chrome's was written, exit 1 (minor 2). Another
  hub's install landing between check and write is replaced with "wrote", not "replaced".
- **Modes**: a new manifest is 0644 under umask 000 and 077; NativeMessagingHosts is made 0755 or 0700. An identical
  manifest already 0666 is left so ("already in place"); a world-writable NativeMessagingHosts that is already there is
  used without a word (minor 3).
- **Template**: no client, person, host or account name, and no secret, in the diff.

### Findings
Blocking: none.
Minor, one line each:
1. `bin/browser_host.py:831-832`: a repeated `--platform` overrides the first, so `bin/browser extension install
   --platform linux` switches the platform; refuse a repeated `--platform` (or `bin/browser` refuses it in `"$@"`).
2. `bin/browser_host.py:708`: an unreadable manifest is "another hub (no path in it)", not "unreadable", and install
   then stops part way; return `("bad", ex.strerror)` for an OSError there.
3. `bin/browser_host.py:725`: "already in place" ignores the file's mode; set 0644 when it differs, and warn on a
   group- or world-writable NativeMessagingHosts.
4. No test pins mode 0644, the `O_NOFOLLOW` race guard or the relative-HOME refusal (their mutants survive).
5. A write error after the first browser leaves that browser's manifest written (the builder's note).
6. Story drift, benign: `bin/browser` runs `python3 -I` (the story shows `python3`); Linux Chrome Beta and Chromium
   without `--chromium` are named beyond the story; the contract records both.
Left behind: one host start in the adversarial pass made `/tmp/ade-504/browser.lock` (empty, 0600) if it was not
there; not removed (no delete without the owner).
