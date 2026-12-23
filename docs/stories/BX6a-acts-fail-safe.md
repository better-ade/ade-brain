# BX6a: acts fail safe

Status: **Approved** as fix forward (owner 2026-12-20: "just continue working on it until end, let's just fix it
forward"). From the BX6 review's minor findings 1 and 3 to 9. Finding 2 (the password check misses closed shadow
roots and XHTML) goes to BX9's focus check.
Risk: **high** (the agent clicks and types in the person's own signed-in browser).
Verification: `bash tests/run.sh` in ade-brain, and `bash tests/run.sh` in better-ade/ade-browser-extension.
After: BX5a. **Must be built before BX7 turns the act tools on.**

## Today
- **A timed-out act can still run.** When the browser stalls past 30 s, the agent hears "the browser did not answer in
  35 seconds", but the extension keeps the act queued and runs it when the stall clears. An agent that tries again,
  after the person approves a second ask, can act twice (for example a Pay button).
- The CDP door checks key events only. A mouse event with `modifiers`, a middle `button` or type `mouseWheel` passes
  (act.js never sends one: this is defence in depth). A Ctrl- or Cmd-click opens a tab outside the share.
- A dialog already open when the person shares the tab is not seen: calls hang, then run when it closes.
- A same-document navigation (`history.pushState`) keeps the old refs, so a click on an old ref can land on a new item.
- A service-worker restart starts refs again from e1.
- `Runtime.callFunctionOn` with `executionContextId` instead of `objectId` runs the fixed function on the global object.
- A non-string `error` from the host raises a TypeError in `bin/browser_mcp.py`.
- The known limits are in the extension's `docs/notes/BX6.md` only, not in the contract later builders read.

## The change
1. **Never late.** The extension refuses to start a command that arrived more than 30 s ago: "the command waited too
   long and was not run", with no CDP call. Between the calls of one act, the same limit holds. The hub's timeout
   answer for an act says "the browser did not answer in 35 seconds; the act may still happen: take a new snapshot
   before trying again". Reads keep today's answer.
2. **Mouse door.** `checkCdp` passes `Input.dispatchMouseEvent` only with type `mouseMoved`, `mousePressed` or
   `mouseReleased`, `button` `none` or `left`, and `modifiers` absent or 0.
3. **Dialog at share.** After `Page.enable`, the share makes one call through the door that needs the page's main
   thread. If it gets no answer within 2 s, the tab is not shared: "the page shows a dialog; close it and share again".
4. **Same-document navigation.** A main-frame `Page.navigatedWithinDocument` clears every ref, as `Page.frameNavigated` does.
5. **Refs across restarts.** The last ref number is kept in `chrome.storage.session`. After a restart numbering goes on,
   and a ref from before the restart is stale.
6. **Fixed functions on an item only.** `checkCdp` refuses `Runtime.callFunctionOn` without an `objectId`, or with an
   `executionContextId`.
7. The hub frames a non-string `error` as any other browser error.
8. The contract's "Act commands (story BX6)" section gains "Known limits", and its password-check line says "through
   open shadow roots" (closed ones: BX9).

## Acceptance criteria (the extension's `tests/run.sh` in node, except 1 (hub half), 7 and 8 in ade-brain `tests/test_browser_mcp.sh`)
1. **late_command_not_run**: Given a click queued behind a call held for 31 s, then the click is never sent and its
   answer says "waited too long"; and in the hub, an act that times out answers "the act may still happen".
2. **mouse_door_only_left_clicks**: Given `modifiers: 4`, `button: "middle"` or type `mouseWheel`, then `checkCdp`
   refuses each; act.js's own three events pass.
3. **dialog_at_share_refused**: Given a page whose main-thread call does not answer, when the person shares it, then it
   is not shared and the answer names the dialog.
4. **same_document_navigation_clears_refs**: Given a main-frame `Page.navigatedWithinDocument` after a snapshot, then a
   click on an old ref is stale and sends no mouse event; a child frame's does not clear refs.
5. **refs_go_on_after_restart**: Given refs e1 to e4, then a worker restart, then a new share, then the next snapshot
   starts at e5 and e1 is stale.
6. **fixed_function_needs_an_item**: Given `Runtime.callFunctionOn` with a fixed function and no `objectId`, or with an
   `executionContextId`, then `checkCdp` refuses it.
7. **non_string_error_framed**: Given the host answers `error: {"a": 1}`, then the agent gets the framed error and the
   server keeps running.
8. **contract_lists_known_limits**: the contract's act section has "Known limits" and says "open shadow roots".

## Not in this story
- The password check's closed shadow roots, XHTML and fail-closed answer (BX9's focus check, revised for it).
- Checking where an act lands (BX9). Ask rules for navigate (BX7). Real Chrome (BX8 confirms the dialog probe).

## Verification record
Reviewer, 2026-12-20, on ade-brain e73e7fc3 (PR #177) and ade-browser-extension d08ea148 (PR #6), both worktrees clean.
- ade-brain `bash tests/run.sh`: exit 0 in 4,833 s; 77 of 77 lines `ok` (73 test files and 4 e2e), among them
  `ok    test_browser_mcp.sh`, `ok    test_events.sh`, `ok    test_browser_host.sh`. No reruns.
- ade-browser-extension `bash tests/run.sh`: exit 0 in 15.6 s; `ok    extension tests (45 top-level)`, `ok    gitleaks`,
  `ok` (node --test: 240 pass, 0 fail).
- CI: #177 ci/verify pass (56m38s), ci-linux/verify pass (39m46s); #6 ci/verify pass (17s), ci-linux/verify pass (11s).
- Tests: AC1 late_command_not_run (extension act.test.mjs and hub); AC2 mouse_door_only_left_clicks; AC3
  dialog_at_share_refused; AC4 same_document_navigation_clears_refs; AC5 refs_go_on_after_restart; AC6
  fixed_function_needs_an_item; AC7 non_string_error_framed (hub); AC8 contract_lists_known_limits (hub). Mutants on
  scratch copies: 36 (25 extension, 11 hub), all caught.
- Review (risk high): the build's review plus one adversarial pass by the reviewer. No material finding. Minor
  follow-ups: a stop in the middle of an act says "was not run" though part of it ran (reaches the agent only when the
  host is late past its own deadline); lastRef in chrome.storage.session is also cleared on an extension reload or
  update, which the contract and Known limits don't say. The dialog probe gets its real-Chrome check in BX8.
- Done.
