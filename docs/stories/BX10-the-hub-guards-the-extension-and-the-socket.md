# BX10: the hub guards the extension's files and the socket

Status: **Approved** (from the 2026-12-19 review; owner said "approved" on the changes page, 2026-12-19, with the recommended answer to each decision)
Risk: **high** (access: an agent that edits the extension or talks to the socket gets the person's signed-in browser).
Verification: `bash tests/run.sh`.
After: BX3, BX4. Must be built before BX7.
Split off from the epic by the review (findings A1, A2).

## Today
Nothing in the hub's settings asks before an agent edits the host files or the pinned extension id, runs `bin/browser extension install`,
or opens the host's socket from Bash. Claude Code's ask rules for the `playwright` tool names (V9a) cover the MCP path only.

## The change
Ask rules (not deny, so the owner can still work on these files) in `templates/folder-settings.json` and in the hub root
`.claude/settings.json`. Each file keeps its own pattern style (the root uses `/path`, the folder file uses `//**/path`).
- **Edit and Write:** `bin/browser-extension-ids`, `bin/browser-host`, `bin/browser_host.py`, `bin/browser_mcp.py`, and any path with
  `NativeMessagingHosts` or `Local Extension Settings`.
- **Bash:** a command containing `bin/browser extension`, `NativeMessagingHosts`, `browser_mcp`, `browser_host`,
  `browser.sock`, `.ade-run` or `/tmp/ade-`.
- **`bin/doctor`** compares a hash of `bin/browser-extension-ids` and the three host files with the committed tree (`git ls-tree HEAD` and the
  working tree) and warns when they differ: "the browser extension files changed since the last commit". It only warns.
- **The contract says plainly** (`.ade/context/browser-extension.md`): this is policy, not a Unix boundary; the agent runs as
  the person and could in principle reach the socket another way. Ask-first holds only on the MCP path; a Bash call to the
  socket is caught by the ask rule above, and by the share being bound to its server and showing a code (BX3), and by Stop.

## Why these limits
- **Ask, not deny.** The owner builds and fixes these files from the same session.
- **Warn, not block, in doctor.** An unsaved edit is normal during work. A change nobody committed, found later, is the thing to see.

## Acceptance criteria (`tests/test_new.sh`, `tests/test_doctor.sh`, `tests/test_root.sh`)
1. **ask_rules_present**: Both settings files hold every rule above in `ask`, and none of them in `allow` or `deny`.
2. **both_files_agree**: The set of subjects covered (paths and Bash fragments) is the same in both files, each in its own style.
3. **doctor_warns_on_changed_files**: With `bin/browser-extension-ids` or a host file edited and not committed, `bin/doctor` warns. Clean, it does not.
4. **contract_states_policy**: `.ade/context/browser-extension.md` says the isolation is policy, not a boundary, and that
   ask-first holds only on the MCP path.
5. **client_neutral**: The rules and tests contain no client, person or host names (`tests/test_root.sh`).

## Not in this story
A sandbox or a separate user for the agent. Denying these paths.

## Verification record
None yet.
