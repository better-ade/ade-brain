# Browser automation on the server, a Mac or an ADE Computer (contract, stories V3, V6)

Agents on the server use the Playwright MCP with headless Chromium; on an ADE Computer, Chromium can show on its desktop
(below). The ade-skills `browser` plugin owns the ask-first rules (no form submit, purchase or message without the
owner's word, asked over Telegram on the server); the hub runs each folder's MCP server and says where its browser state
and files live. `ade browser login|forget` (ade-cli) runs `<hub>/bin/browser login|forget`.

## Wiring (the per-folder MCP override)
- `bin/new` (and `bin/new --settings <folder>`, which keeps a `.bak`) writes `<folder>/.mcp.json` from
  `templates/folder-mcp.json`: a `playwright` server whose command is `<hub>/bin/browser run <folder>`, and the folder
  settings set `"enabledMcpjsonServers": ["playwright"]`. The plugin's skill uses this server when the folder has it
  (tools `mcp__playwright__*`), and its own `plugin:browser:playwright` server only elsewhere.
- `bin/browser run <folder>` execs `npx -y @playwright/mcp@0.0.84` (`browser_mcp_pkg` in `bin/lib.sh`, the one pin)
  with that folder's arguments, on Linux with `~/.local/node/bin` first (`hub_node_path`; the pin needs node 20, V7).
  `bin/server install` installs Chromium with that same package's Playwright:
  `npx -y @playwright/mcp@0.0.84 install-browser --with-deps chromium` (system libraries via sudo).
- `run` first makes sure Chromium is there (`browser_ensure` in `bin/lib.sh`): when none is found it runs the same pin's
  `install-browser chromium`, without OS packages, all output on stderr (stdout is the MCP stream). That first run
  downloads about 150 MB and an MCP client may time out meanwhile; `bin/browser install` does it ahead of time.

## `bin/browser`
- The hub is the one the script lives in; `$HUB` counts only when `AGENT_PLATFORM_TEST=1` (tests).
- `mcp <folder>` prints `{"args": [...]}`, the arguments `run` uses: `--browser chromium`, then `--headless` (not on an
  ADE Computer's desktop with `HUB_BROWSER_DESKTOP=on`, below), then `--isolated`
  (default: no logins) or `--user-data-dir <profile> --config <profile>/ade-mcp.json` (profile mode; the config sets
  Chromium's `--disk-cache-dir=<profile>/cache`), then `--output-dir <hub>/<folder>/reports/browser`. Before anything is
  made, neither `reports` nor `reports/browser` may be a link, and afterwards the real path must be
  `<real folder>/reports/browser` (else exit 1). `projects/*/reports/browser/` and `ops/*/reports/browser/` are in
  `.gitignore`. No flag that loosens the plugin's rules is ever added.
- `login <folder> <url>` (profile mode only, else exit 2 naming the switch; `http(s)` URLs only; refused while the
  profile is open): checks `127.0.0.1:${HUB_BROWSER_VIEW_PORT:-6080}` is free, writes an MIT-MAGIC-COOKIE-1 cookie
  into a private temp folder, starts Xvfb with `-displayfd`, `-auth <cookie>` and `-nolisten tcp` (and `kill -0`s it),
  Chromium on the profile (`XAUTHORITY`, `--disk-cache-dir=<profile>/cache`), x11vnc `-auth <cookie> -localhost
  -nevershared` with a one-time password from a 0600 file it deletes (`rm:`), and websockify (noVNC) on 127.0.0.1.
  Only when x11vnc and websockify are alive and listening does it print the `ssh -N -L` tunnel, the address and the
  password; otherwise it stops everything, prints no password and exits 1. Enter, closing the browser, or
  `HUB_BROWSER_VIEW_MINUTES` (default 10) ends the view and every process it started; the temp folder is removed.
- `login` on macOS uses no Xvfb, VNC or tunnel: after the same checks (profile mode, URL, minutes, profile not open) it
  installs a missing Chromium, opens a real window on the folder's profile, and ends when that Chromium is quit (Cmd-Q)
  or `HUB_BROWSER_VIEW_MINUTES` runs out. A stopped login closes its Chromium. It exits 1 when Chromium stops with an
  error, and when another Chromium (an agent's) took the page: then it says not to sign in there.
- `install` installs Chromium when it is missing (no OS packages; on Ubuntu `bin/server install` adds those).
- `forget <folder>` deletes the profile (cache included); refused (exit 1) when the profile root or the profile is a
  link, or while its `SingletonLock` names a live process.
- `status` prints `ready  chromium <path>` or `missing ...` (exit 1).

## Profiles
- `${AGENT_BROWSER_DIR:-${XDG_CONFIG_HOME:-~/.config}/ade/browser}/<key>/`, key = the full folder path with `/` as `-`
  (`projects/acme` -> `projects-acme`, `ops/x` -> `ops-x`, `projects/ops-x` -> `projects-ops-x`), 0700 and the user's.
- Profile mode is opt-in per folder in `hub.conf`: `HUB_BROWSER_PROFILE_<KEY>=1` (key upper-case, `-` as `_`:
  `HUB_BROWSER_PROFILE_PROJECTS_ACME`). Every `HUB_BROWSER_PROFILE_*` is unset before `hub.conf` is sourced, so the
  environment cannot turn it on. Folder names are `[a-z0-9-]` (bin/new), so no two folders share a key.
- Chromium is Playwright's (`${PLAYWRIGHT_BROWSERS_PATH:-~/.cache/ms-playwright}/chromium-*/chrome-linux*/chrome`);
  on macOS `${PLAYWRIGHT_BROWSERS_PATH:-~/Library/Caches/ms-playwright}/chromium-*/chrome-mac*/*.app/Contents/MacOS/*`.

## On an ADE Computer (story V6)
- `ade_desktop` (`bin/lib.sh`) holds in an ADE Computer's container (`/etc/ade-computer-image`; a plain machine's
  `/etc/ade-computer` never counts) with a local display that answers (`:N`, `:N.S` or `unix:N`, asked with
  `xdpyinfo`, 3 s at most; a forwarded `host:N` never counts). The marker's path moves only in the tests
  (`AGENT_COMPUTER_IMAGE`, with `AGENT_PLATFORM_TEST=1`).
- `HUB_BROWSER_DESKTOP=on|off` (or `1|0`) comes from the committed `hub.conf` only: `bin/browser` reads it there, in a
  fresh Bash with an empty environment, before `lib.sh` sources `.local/hub.conf`, and `browser_desktop` checks that
  value. So neither the environment nor anything in `.local/hub.conf` sets it (it is a `hub_policy_vars` key too).
  Unset is `off`; any other value is refused on stderr, and the browser stays headless. `bin/init` writes `on` into a
  new hub; the key is not in `hub.conf.defaults`, so an update never turns it on in an existing hub. When it
  is on and `ade_desktop` holds, `mcp` and `run` leave out `--headless`. The folder's Chromium is then a window on
  the desktop, where the person watches it. Profiles, `--isolated`, `--output-dir` and the permissions are as above.
- Sign in only in a window you opened yourself with `bin/browser login` in your own terminal: it is titled
  "ADE sign-in: <folder>" (class `ade-sign-in`). Never sign in, or type a secret, in an agent's window: what is typed
  there reaches the model in its next snapshot, and an agent's page can look like a sign-in page.
- To take over an agent's window, or to sign in, first stop the agents on this desktop (Esc in their sessions):
  nothing tells an agent the person clicked into its window, and a window that opens takes the keyboard focus
  (XFCE). Each waits until told to go on. `login` warns when agents are browsing.
- On an ADE Computer, `login` always opens Chromium on the folder's profile on the desktop, whatever the switch. It
  uses no Xvfb, x11vnc, websockify, password, port or tunnel, and needs none of them installed; with no local display
  that answers it is exit 1. Chromium keeps its sandbox where `unshare -U true` works, and otherwise runs with
  `--no-sandbox`, as the image's Chromium does. A Chromium that does not start, or stops within 5 s, is exit 1; so is
  one whose page went to another Chromium on the profile (an agent's, opened meanwhile), with a word not to sign in
  there. Enter, closing the browser, or `HUB_BROWSER_VIEW_MINUTES` ends it and stops Chromium; an end of input does
  not. Run it in a terminal on the desktop: `! bin/browser login` in a session cannot send Enter, and the session's
  command time limit may end it first. The refusals above hold.
- The image's `PLAYWRIGHT_MCP_VERSION` and `browser_mcp_pkg` must name the same version: the image installs that
  version's Chromium only.

## Isolation is policy, not a Unix boundary
Every folder's agent runs as the same Unix user, so the OS does not stop one folder's agent from reaching another
folder's profile. The separation is policy, held by Claude Code permissions in the hub root and every folder's
settings: `deny` `Read(~/.config/ade/browser/**)` and `Edit(~/.config/ade/browser/**)`; `ask` for the Playwright
tools that act (below), for `Bash(*bin/browser login*)`, `Bash(*bin/browser forget*)`, `Bash(*ade browser*)`, and
for edits to `hub.conf` (`Edit(...hub.conf)`, `Bash(*hub.conf*)`), which holds the profile switches. A Bash command
that reads a profile by another path is not caught by these rules; true separation needs one Unix user per folder.

## Which Playwright tools ask (story V9a)
The rules are in `templates/folder-settings.json` and the hub root's `.claude/settings.json`, each for both server
names, `mcp__playwright__<tool>` (the folder's own server) and `mcp__plugin_browser_playwright__<tool>` (the plugin's).
- `deny`: `browser_run_code_unsafe` (it runs the agent's code in the MCP server, outside the browser's sandbox;
  `browser_evaluate` asks and runs in the page).
- `ask`: every other act: `browser_click`, `browser_type`, `browser_fill_form`, `browser_file_upload`,
  `browser_press_key`, `browser_select_option`, `browser_evaluate`, `browser_drag`, `browser_drop`, `browser_hover`,
  `browser_handle_dialog`, `browser_close`, `browser_resize`, `browser_emulate_media`.
- Free: `browser_navigate`, `browser_navigate_back` and `browser_tabs`, in every folder made today (an isolated
  headless browser, or the folder's own profile). In a folder on the person's own browser they ask (BX7, below).
- Never in `ask` or `deny`: the read-only tools (`readOnlyHint` true), today `browser_snapshot`,
  `browser_take_screenshot`, `browser_find`, `browser_console_messages`, `browser_network_requests`,
  `browser_network_request`, `browser_wait_for`.
- `tests/fixtures/playwright-mcp-tools.json` is the pinned package's `tools/list` (no `--caps`, as `bin/browser` runs
  it): `{"comment", "package", "tools": [{"name", "readOnly"}]}`; its comment holds the command that saves it again.
  `tests/test_browser.sh` checks every act in it against both settings files and a folder made by `bin/new`, and fails
  when `package` is not `browser_mcp_pkg`: a new pin needs the fixture saved again, and any new act a rule.
- A folder made before V9a gets the rules from `bin/new --settings <folder>` (keeping a `.bak`), or from `bin/update`,
  whose settings merge adds them to every folder and the hub root after the owner's yes (a change to
  `templates/folder-settings.json` and to permission rules).

## Install and status (`bin/server`, `.ade/context/server.md`)
- `bin/server install` adds `xvfb x11vnc novnc websockify` to its packages and, when Chromium is missing, runs the
  install-browser command above; Chromium must be found afterwards.
- `bin/server status` adds a `browser` row: `ready (headless Chromium, <path>)` or `missing (bin/server install)`.

## Your own browser (story BX7)
- `HUB_BROWSER_REAL_<KEY>=chrome|brave` in the committed `hub.conf` only, then `bin/new --settings <folder>`. Any other
  non-empty value is exit 2. Not with `HUB_BROWSER_PROFILE_<KEY>` (exit 2). No screen: exit 1.
- `run` execs `bin/browser_mcp.py --folder <folder> --browser <b> --output-dir <reports/browser>`; `mcp` prints it.
- Fails closed: without the four navigate ask rules, `run` and `mcp` exit 1.
- The person shares the tab and allows the sites on their screen. A share ends on tab close, idle (5 minutes) or lock.
  Every act and page change asks. Page text is data. The agent can't share, allow or unstop.
- A closed Chrome or Brave is started on the first call that needs it (story BX18): as the desktop starts it, with no
  argument, then at most 10 s for its host. Never on Linux without a screen; never a second time while it runs.
