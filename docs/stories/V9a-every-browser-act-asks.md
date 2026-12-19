# V9a: every browser act asks

Status: **Approved** (owner, 2026-12-19: "we also need to extend ade-browser to chrome or brave extension", "so it can
control browswrs", "yes please" to writing it, then "ade-browser extension please"). Not built.
Risk: **high** (permissions: what an agent may do in a browser without a yes).
Verification: `bash tests/run.sh`.
After: none. V9 comes after this one.

## Today
The pinned Playwright MCP (`@playwright/mcp@0.0.84`, `browser_mcp_pkg` in `bin/lib.sh`) has 25 tools. Its own
`tools/list` marks 7 as read-only and 18 as acts. Only 7 of the 18 acts ask today. Nothing has ever checked the list
against the package, so a new pin can add an act that nobody notices.

| Acts, ask today (7) | Acts, no rule today (11) | Read-only (7) |
|---|---|---|
| click, type, fill_form, file_upload, press_key, select_option, evaluate | **run_code_unsafe**, drag, drop, hover, handle_dialog, close, resize, emulate_media, navigate, navigate_back, tabs | snapshot, take_screenshot, find, console_messages, network_requests, network_request, wait_for |

## The change
- **`browser_run_code_unsafe` is denied.** It runs code the agent writes inside the MCP server, outside the browser's
  sandbox. If the agent needs it, `browser_evaluate` asks first and runs in the page.
- **drag, drop, hover, handle_dialog, close, resize and emulate_media ask.** People use them rarely, so a prompt costs little.
  Hover can open menus. A dialog can be a "Leave site?" or "Delete?" confirm.
- **navigate, navigate_back and tabs stay free in every folder made today.** That browser is isolated and headless, or the
  folder's own profile. Moving around it is how an agent reads the web. V9 makes these three tools ask in a folder that uses
  the person's own browser.
- **A test reads the tool list of the pinned package**, from a fixture saved from it. Every act must be in `ask` or `deny`,
  except the three free tools above. When the pin moves and the fixture is not saved again, the test fails.

### Source and change
`templates/folder-settings.json:18-24` (`permissions.ask`; lines `25-31` hold the same seven for
`mcp__plugin_browser_playwright__`)
```json
      "mcp__playwright__browser_click",
      "mcp__playwright__browser_type",
      "mcp__playwright__browser_fill_form",
      "mcp__playwright__browser_file_upload",
      "mcp__playwright__browser_press_key",
      "mcp__playwright__browser_select_option",
      "mcp__playwright__browser_evaluate",
```
```diff
       "mcp__playwright__browser_evaluate",
+      "mcp__playwright__browser_drag",
+      "mcp__playwright__browser_drop",
+      "mcp__playwright__browser_hover",
+      "mcp__playwright__browser_handle_dialog",
+      "mcp__playwright__browser_close",
+      "mcp__playwright__browser_resize",
+      "mcp__playwright__browser_emulate_media",
```
The `mcp__plugin_browser_playwright__` block gets the same seven lines.

`templates/folder-settings.json:64-66` (`permissions.deny`)
```json
    "deny": [
      "Read(~/.config/ade/browser/**)",
      "Edit(~/.config/ade/browser/**)",
```
```diff
     "deny": [
+      "mcp__playwright__browser_run_code_unsafe",
+      "mcp__plugin_browser_playwright__browser_run_code_unsafe",
       "Read(~/.config/ade/browser/**)",
       "Edit(~/.config/ade/browser/**)",
```
The hub root's `.claude/settings.json:32-45` gets the same changes, ask and deny.

`tests/test_browser.sh:193-195` (in `ask_first_unchanged`): the hard-coded seven
```python
for t in ("browser_click", "browser_type", "browser_fill_form", "browser_file_upload", "browser_press_key", "browser_select_option", "browser_evaluate"):
    for srv in ("playwright", "plugin_browser_playwright"):
        assert "mcp__%s__%s" % (srv, t) in ask, (srv, t)
```
```diff
-for t in ("browser_click", "browser_type", "browser_fill_form", "browser_file_upload", "browser_press_key", "browser_select_option", "browser_evaluate"):
-    for srv in ("playwright", "plugin_browser_playwright"):
-        assert "mcp__%s__%s" % (srv, t) in ask, (srv, t)
+tools = json.load(open("tests/fixtures/playwright-mcp-tools.json"))   # {"package": ..., "tools": [{"name", "readOnly"}]}
+FREE = {"browser_navigate", "browser_navigate_back", "browser_tabs"}   # ask only in a folder on the person's own browser (V9)
+for t in tools["tools"]:
+    for srv in ("playwright", "plugin_browser_playwright"):
+        rule = "mcp__%s__%s" % (srv, t["name"])
+        if t["readOnly"]: assert rule not in ask, rule              # looking never asks
+        elif t["name"] not in FREE: assert rule in ask or rule in deny, rule
```
`tests/fixtures/playwright-mcp-tools.json` is new: the pinned package's `tools/list`, cut down to name and `readOnlyHint`,
plus the package it came from. A comment at its top gives the command that saves it again.

## Why these limits
- **Asking for every navigate would cost every browse a Telegram yes,** and the browser in today's folders holds no one's
  sign-ins but that folder's. V9's folders use the person's own browser, where it does cost something, so V9 makes them ask
  there.
- **Deny rather than ask for `run_code_unsafe`.** A yes on Telegram shows the code, but the person would have to read
  Playwright code to judge it. `browser_evaluate` covers the need, inside the page.

## Acceptance criteria (`tests/test_browser.sh`)
1. **browser_acts_all_ask**: Every act in the fixture is in `ask` or `deny`, for both server names, in
   `templates/folder-settings.json`, the hub's `.claude/settings.json` and a folder made by `bin/new`. The only exceptions
   are navigate, navigate_back and tabs.
2. **browser_reads_never_ask**: No read-only tool in the fixture is in `ask` or `deny`.
3. **run_code_unsafe_denied**: `browser_run_code_unsafe` is in `deny` for both server names, in all three files.
4. **tools_fixture_matches_pin**: The fixture's package equals `browser_mcp_pkg`, so a new pin without a new fixture fails.
5. **folder_settings_rerendered**: Given a folder whose settings came from today's template, when
   `bin/new --settings <folder>` runs, then the folder has the new rules and a `.bak` of the old file.

## Not in this story
The person's own browser (V9). Making navigation ask in today's folders. Allowed or blocked sites (`--allowed-origins`):
the plugin's rules say the hub never sets them.

## Verification record
Run by the reviewer (a subagent that did not build it), on 9a8aaa8 in the story's worktree. Its only change from the
commit was one untracked story file, `docs/stories/V9-...md`. There was one full run, and it was green the first time.
```
bash tests/run.sh   # 2026-12-19 16:39:20 to 17:41:03 (UTC+8): exit 0, 73 ok, 0 FAIL, 3702 s
...
ok    test_browser.sh
...
ok    test_events.sh
...
ok    test_update.sh
ok    test_work.sh
ok    e2e_adopt.sh
ok    e2e_keys_link.sh
ok    e2e_keys.sh
ok    e2e_share.sh
EXIT=0
```
- **Where it ran:** macOS, with bash 5.3 first on the `PATH`. The whole of `tests/test_browser.sh` also ran on bash
  3.2.57 at 9a8aaa8 and exited 0. The builder's red check (`test_events.sh` `hooks_never_block_or_hang`) passed in this run.
- **The fixture is the real package:** the reviewer saved `tools/list` again from `@playwright/mcp@0.0.84`. It is the same
  as `tests/fixtures/playwright-mcp-tools.json`: 25 tools, 7 read-only, in the same order. The plugin's own arguments
  (`--headless --isolated`, ade-skills `plugins/browser/.mcp.json`, also pinned to 0.0.84) give the same list.
- **Tests**, in `tests/test_browser.sh`. The breaks were made on a scratch copy of 9a8aaa8:

| Criterion | Test | Fails when the change is undone or broken |
|---|---|---|
| 1 | `browser_acts_all_ask` | yes: with ced4ac8's two settings files; with one plugin rule removed from the hub's file only; with navigate made to ask |
| 2 | `browser_reads_never_ask` | yes, when `browser_snapshot` is put in `ask`. With ced4ac8's settings it passes, because this held before V9a |
| 3 | `run_code_unsafe_denied` | yes: with ced4ac8's settings; with the plugin's rule moved from `deny` to `ask` (criterion 1 passes there) |
| 4 | `tools_fixture_matches_pin` | yes, when the pin moves to 0.0.85 and the fixture does not |
| 5 | `folder_settings_rerendered` | yes: with ced4ac8's settings; when `bin/new --settings` makes no `.bak` |

- **Review** (high risk): a thorough pass and one adversarial pass, with no material finding in the change. The JSON is
  valid with no duplicate rules. Both server names are covered, and the plugin's names match those in real Claude Code
  session logs. The read-only tools and navigate, navigate_back and tabs have no rule. The change stays within the story.
  `bin/new --settings` and `bin/update` (owned-paths `settings`, after the owner's yes) carry the rules to existing folders.
- **Not tested:** Linux, CI on this branch, and a live Claude Code session matching the rules.

## Open points (2026-12-19, from the review; found in the package's code, none run in a browser, none fixed here)
1. **Navigate can run page code.** In 0.0.84, `browser_navigate` and `browser_tabs` (`new` with a `url`) accept
   `javascript:` URLs, and only `file:` is blocked (`checkUrlAndNavigate` and `checkUrlAllowed` in playwright-core's
   `coreBundle.js`). So a free tool may do what `browser_evaluate` asks for. It was free before V9a, and this story keeps
   it free. The owner decides on a follow-up, for example a PreToolUse hook that refuses any scheme but http(s).
2. **Read-only tools can write files.** `browser_snapshot`, `browser_find`, `browser_console_messages`,
   `browser_network_requests`, `browser_network_request` and `browser_take_screenshot` take a `filename`, resolved inside
   the MCP server's workspace: the folder, or the hub root for the plugin's server. `browser_network_request` with
   `part: response-body` writes the fetched body as it came. With a free navigate, that can overwrite a folder's
   `.claude/settings.json` or `.mcp.json`. Criterion 2 now keeps these tools free.
3. **The environment can add tools.** `bin/browser run` passes the environment to `npx`. With `PLAYWRIGHT_MCP_CAPS` set
   (or `PLAYWRIGHT_MCP_CONFIG` naming capabilities), 0.0.84 lists 72 tools. Of the 47 extra, 20 act and have no rule:
   `browser_cookie_set`, `browser_route`, `browser_set_storage_state`, `browser_mouse_click_xy` and others.
4. **WebMCP tools (for V9).** Unless `--no-webmcp` is passed, 0.0.84 adds tools that a page registers, as
   `webmcp_<name>`. No fixed rule can name them. Today they stay off, because Chromium is launched without
   `--enable-features=WebMCP`. That check is skipped when Playwright connects to a browser it did not launch, which is V9's
   case.
5. **Nothing ties the plugin's pin to `browser_mcp_pkg`.** If ade-skills moves first, new acts under
   `mcp__plugin_browser_playwright__` have no rule, and no test here fails.
6. **Only the fixture's `package` field is checked.** If a row and its rule are removed together, criteria 1 to 4 still
   pass. Only the count of 16 in criterion 5 catches it.
7. **`bin/doctor` does not warn about a folder made before V9a.** It does warn for CH4's ask rules and for the paste and
   ssh guards. Until `bin/update` or `bin/new --settings` runs, such a folder keeps the seven acts free and
   `run_code_unsafe` allowed.
8. **Facts the owner should know.** `browser_tabs` `close` does what `browser_close` now asks for. Local session logs
   show 65 earlier calls of `mcp__plugin_browser_playwright__browser_run_code_unsafe`, which is now denied.
