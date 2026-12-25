# BX20: automation mode in the hub, one tool with no prompt

Status: **Approved** (owner, 2026-12-24, "yes please"; local build only, no push or PR; per-folder
opt-in chosen 2026-12-25, relayed by the coordinator).
Risk: **high** (a tool that acts is allowed without asking).
Verification: `bash tests/run.sh`.
After: BX19, BX7.
Replaces: BX14's tab listing and naming (draft PR ade-brain#185), for folders in automation mode.

## The change
- `bin/browser_mcp.py` gains one tool, `browser_auto`, with an `action`. It sends only `auto_` commands, which the
  extension refuses unless the person switched the folder on (BX19).
- The person opts a folder in with `HUB_BROWSER_AUTO_<FOLDER>=1` in the committed `hub.conf` (folder path upper-case,
  `/` and `-` as `_`), which agents already have to ask to edit. `bin/new --settings <folder>` then adds
  `mcp__playwright__browser_auto` to that folder's `permissions.allow`. No shared template holds it. Every ask rule
  stays. The rule does nothing while the popup switch is off.
- The switch exists only in the extension. The hub has no file, setting or command that turns it on. Editing the
  extension's storage or the host files from an agent session already asks (BX10).
## Acceptance criteria
1. **auto_tool**: `browser_auto` takes snapshot, screenshot, wait_for, click, type, press_key, select_option, navigate,
   navigate_back, tabs, tab_open, tab_switch and tab_close, and every command it sends starts with `auto_`
   (`tests/test_browser_mcp.sh`).
2. **auto_checks**: the same argument checks and secret patterns as the other tools; nothing is sent when one fails
   (`tests/test_browser_mcp.sh`).
3. **auto_refused**: the extension's refusal when the mode is off is shown as it is (`tests/test_browser_mcp.sh`).
4. **auto_off_by_default**: no template and no folder allows `browser_auto` without the person's line
   (`tests/test_new.sh`, `tests/test_browser_mcp.sh`).
5. **auto_opted_in / auto_per_folder / auto_opted_out**: the line adds the rule once, to that folder only; removing it
   and re-running `--settings` takes it out (`tests/test_new.sh`).
6. **auto_env_ignored / auto_local_ignored / auto_switch_guarded**: the environment and `.local/hub.conf` never add it;
   edits to `hub.conf`, to a folder's `.claude/settings*.json` and shell commands naming the extension's storage ask
   (`tests/test_new.sh`).
7. **auto_off_asks**: a folder that is not opted in asks before every `browser_auto` call, also after opting out
   (`tests/test_new.sh`, `tests/test_browser_mcp.sh`); `bin/doctor` reports an allow left without the line, and a folder
   without the ask (`tests/test_doctor.sh`).

## Limits
- Policy, not a boundary: a process of this user that can drive the screen can press the popup's switch.

## Verification record
None yet.
