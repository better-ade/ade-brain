# BX20: automation mode in the hub, one tool with no prompt

Status: **Approved** (owner, 2026-12-24, "yes please"; local build only, no push or PR).
Risk: **high** (a tool that acts is allowed without asking).
Verification: `bash tests/run.sh`.
After: BX19, BX7.
Replaces: BX14's tab listing and naming (draft PR ade-brain#185), for folders in automation mode.

## The change
- `bin/browser_mcp.py` gains one tool, `browser_auto`, with an `action`. It sends only `auto_` commands, which the
  extension refuses unless the person switched the folder on (BX19).
- `templates/folder-settings.json` allows `mcp__playwright__browser_auto`. Every ask rule stays, so the other tools ask
  as before. The rule does nothing while the switch is off.
- The switch exists only in the extension. The hub has no file, setting or command that turns it on. Editing the
  extension's storage or the host files from an agent session already asks (BX10).
- An existing folder gets the rule when the person runs `bin/new --settings <folder>`; until then each call asks.

## Acceptance criteria
1. **auto_tool**: `browser_auto` takes snapshot, screenshot, wait_for, click, type, press_key, select_option, navigate,
   navigate_back, tabs, tab_open, tab_switch and tab_close, and every command it sends starts with `auto_`
   (`tests/test_browser_mcp.sh`).
2. **auto_checks**: the same argument checks and secret patterns as the other tools; nothing is sent when one fails
   (`tests/test_browser_mcp.sh`).
3. **auto_refused**: the extension's refusal when the mode is off is shown as it is (`tests/test_browser_mcp.sh`).
4. **auto_allow**: a rendered folder allows `browser_auto` and nothing else of the browser; every ask rule is still there
   (`tests/test_new.sh`).

## Limits
- Policy, not a boundary: a process of this user that can drive the screen can press the popup's switch.

## Verification record
None yet.
