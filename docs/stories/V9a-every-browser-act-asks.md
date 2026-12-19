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
None yet.
