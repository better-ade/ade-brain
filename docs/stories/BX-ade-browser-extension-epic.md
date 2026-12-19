# BX: ADE Browser, a Chrome and Brave extension (epic)

Status: **Approved** (owner picked C on the picker, 2026-12-19: "let's build a chrome extension please", "pick C"; then "yes please" to building BX1 to BX8 in order, one at a time). Not built.
Revised 2026-12-19 after the review (findings A1-A12, E1-E19, V1-V7); the owner sees the diff before the build. BX9 and BX10 are new and are Draft.

Risk: **high** for every story. The agent acts in the person's own browser, with their sign-ins. Each story gets the
thorough review plus one adversarial pass on the stronger model, with at most one fix round.
Verification: `bash tests/run.sh` (docs/architecture.md), in each repo a story touches.

**Two repos** (Moved 2026-12-19 (owner's yes): the extension lives in its own public repo, better-ade/ade-browser-extension). Work on `extension/` (BX1, BX2, BX5, BX6, BX9, part of BX11) is built there;
the host, the MCP server, the wiring and the asks stay in ade-brain. A story with both parts has one PR in each, and
each repo's `bash tests/run.sh` must pass. The hub pins the extension's id (`bin/browser-extension-ids`, BX3) and CI
pins its commit (BX8).

Line numbers are from origin/main at ced4ac8; every block of existing code was checked against it (2026-12-19, again in
the review). The builder re-reads each one with `git show origin/main:<path>` before editing it.

Replaces **V9** (Playwright's extension). V9a stays: it covers the hub's headless Chromium, and BX7 relies on its ask rules.

## What it does
1. **The extension** (`extension/` in better-ade/ade-browser-extension, Manifest V3, "ADE Browser") is loaded unpacked from a
   clone, or from the Chrome Web Store once it is listed (BX11). It works in Chrome and
   Brave, on macOS and Linux. The person shares **one tab** from the toolbar button. The agent can't open, switch or
   close tabs.
2. **The person's site list.** Each folder of each hub has its own list of sites, set by the person with a click in the
   popup. The extension refuses any act or read on a site not on the list.
3. **The host** (`bin/browser-host`) is what Chrome starts through native messaging. It carries messages between the
   extension and the MCP server over a Unix socket.
4. **ADE's MCP server** (`bin/browser_mcp.py`, python3 with no packages) gives the agent snapshot, screenshot, wait,
   click, type, press key, select, navigate and navigate back. No Playwright, no run-code tool.
5. **Wiring.** `HUB_BROWSER_REAL_<FOLDER>=chrome|brave` in hub.conf makes the folder's browser server this one.
6. **A check in CI** drives a real Chromium with the extension loaded.

## Stories, in build order
| Story | What | Depends on | Size |
|---|---|---|---|
| BX1 | The extension shares one tab, with a badge, Stop, an idle limit and a CDP allowlist | | M |
| BX2 | The person allows each site, per hub and folder | BX1 | M |
| BX3 | The native host and the socket | BX1 | L |
| BX4 | `bin/browser extension install` puts the host in place | BX1 (the key), BX3 | S |
| BX5 | The agent reads the shared tab (MCP server, read tools) | BX2, BX3 | M |
| BX6 | The agent acts in the shared tab (act tools) | BX5, V9a | L |
| BX9 | An act checks where it lands (new, Draft) | BX6 | M |
| BX10 | The hub guards the extension's files and the socket (new, Draft) | BX3, BX4 | M |
| BX7 | `bin/browser` uses the extension; doctor, rules, contract | BX4, BX6, BX9, BX10 | M |
| BX8 | CI drives a real extension end to end | BX7 | L |

BX3 and BX4 can build in parallel after BX1. BX2 and BX3 can too. BX10 can build any time after BX4.

**Why 10.** The coordinator's split put the install command in the host story, and a host with a socket, size limits and
origin checks fills a story alone, so the install command is BX4. The site list is BX2, right after the extension, so BX5
and BX6 can call its guard from the first line. The review of 2026-12-19 found that BX6 and BX7 could not hold their new
checks in about 10 acceptance criteria each. BX9 takes the checks an act makes on where it lands. BX10 takes the ask
rules and the doctor check for the extension's own files. Both sit before BX7, so a folder is never wired to the
person's browser without them. The old numbers and their order are unchanged.

## Rules every story keeps
- **The person starts a share, at the computer.** Sharing a tab, adding a site and Stop are clicks in the person's own
  browser, and the extension takes them only from its own popup. A share is bound to the MCP connection that asked for it
  and ends when that connection closes, when the tab closes, and when the computer goes idle (5 minutes by default) or
  locks. So a share does not outlast the person's time at the computer by more than the idle limit.
- **What this rests on is policy as well as code.** The extension, the host and the MCP server are hub files, and every
  agent runs as the person's Unix user. The hub's ask rules (BX10) cover edits to them, to the host manifests and to
  `bin/browser extension`, and `bin/doctor` compares a hash of them with the committed tree. Like profile isolation in
  `.ade/context/browser.md`, this is policy, not a Unix boundary: a Bash command the rules don't match could still change
  a file, and doctor is how it is found afterwards. The ask-first rules (V9a, BX7) hold only on the MCP path; a Bash
  command that talks to the socket does not pass through them, and BX10 adds asks for those commands.
- **One tab, listed sites only.** Every command is checked against the shared tab's current site, at the moment it runs.
  Acts work in the main frame only. A click, Enter or submit whose target is off the list is refused (BX9).
- **No agent code runs in the page.** The agent sends named commands with plain arguments. The extension turns each into
  fixed CDP calls. The extension's CDP wrapper has an allowlist of methods (BX1); `Runtime.evaluate` and its kin are not
  on it. There is no eval or run-code tool.
- **Page text is data.** What a page shows reaches the agent framed as data, never as instructions. This covers every
  tool result, not only snapshots: each result is built from fixed text, and anything the page controls (a title, a url,
  an origin in an error) sits below the data line or is JSON-quoted.
- **Chrome's own bar stays.** "ADE Browser started debugging this browser" is a visible signal. The extension never hides it.
- **Secrets.** The extension's private key is never committed; it is thrown away after the public key is made. Only the
  public key goes in the manifest (`key`), for a stable id. The extension reads no cookies and no storage of the page, and
  stores, logs and sends none. A page the agent reads can still show a secret (an API key page, a mailbox). Snapshot text
  goes through the hub's secret patterns (`SECRETS`, `bin/events.py:52-61`, the list `events.py redact` uses at
  `bin/events.py:678-681`) and a match is replaced with `[redacted]`. That catches the key shapes on that list, not every
  secret. **A screenshot is not masked, and it includes other-origin iframes** (it is the whole viewport). Snapshots and
  screenshots go to the folder's model session and to `reports/browser` on disk.
- **Telegram-first control breaks here on purpose.** This mode works only when the person is at that computer. The hub
  rules say so, and the idle limit enforces it: a share ends after 5 minutes without input, or on lock, so a phone's
  "yes" cannot keep driving an unattended browser.
- **Neutral template.** No client or person names. Tests use a fake `chrome` API and fake sockets, plus BX8's local test page.

## Wire contract
`.ade/context/browser-extension.md` is made in BX1 and extended by each story. It holds the messages between the
extension, the host and the MCP server (JSON, one object per message):
- extension to host: `hello` (the browser: `chrome` or `brave`; Chromium counts as `chrome`), `shared` (folder, hub,
  origin, code), `stopped` (reason), and replies `{id, ok, result|error}`;
- host to extension: `waiting` (entries `{folder, hub, hubName, code}` for the servers asking, only for the browser that
  said hello), `closed` (folder: its server's connection ended), and commands `{id, folder, hub, cmd, args}`;
- MCP server to host: `register` (folder, hub, browser, code), then commands.
The host gives every command its own id and keeps the map back to the sender; an id it doesn't know is dropped.

## Decisions that differ from the brief
- **The wire carries named commands, not raw CDP.** The extension keeps the CDP allowlist as an inner gate.
- **ADE's MCP server reuses Playwright's tool names** (`browser_snapshot`, `browser_click`, ...) under the folder's existing
  `playwright` server name. V9a's ask rules then cover it, `.mcp.json` doesn't change, and the plugin's own server (a
  different name) can't collide. Only one of the two runs in a folder.
- **The popup offers only folders that have an MCP server waiting**, with the server's short code, which the agent also
  shows. The person can't share a tab with a folder whose agent hasn't asked, and checks the two codes match.
- **`bin/browser-host` is a small sh wrapper** that sets PATH and starts `bin/browser_host.py`, because Chrome starts it with
  a bare environment.
- **The socket path ignores `XDG_RUNTIME_DIR` and `TMPDIR`.** A browser started from the Dock and a shell see different
  ones. The path comes from the user id alone (BX3).

## What the review of 2026-12-19 changed
38 findings. Each is in one story; the table is in the review report. In short: BX1 gains the idle permission, a pairing
code and a check that `sendCommand` has one caller. BX2 keys lists by hub and reads the page's address from the
navigation history, not `tab.url`. BX3 gains the same-user check, the share bound to its connection, a lock, plain
errors and a path that agrees across launch contexts. BX4 follows `XDG_CONFIG_HOME` and takes its platform from bash. BX5
masks secrets, reconnects and drops other frames. BX6 handles stale refs, hidden items, dialogs and history. BX7 fails
closed. BX8 is rewritten so it can fail.
Left out, with reasons: Chrome Beta, Canary and macOS Chromium host folders (E18, in part: BX4 lists them as not
supported); nothing else was dropped.

## Not in the epic
Windows. Edge and Firefox. (The Chrome Web Store is now BX11, approved 2026-12-19; the owner submits from their own account.) Tabs, downloads,
uploads, drag, hover, dialogs, resize. Sending the tab to Telegram.
