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
None yet.
