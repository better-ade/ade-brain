# BX6: the agent acts in the shared tab

Status: **Approved** (owner picked C on the picker, 2026-12-19: "let's build a chrome extension please", "pick C"; then "yes please" to building BX1 to BX8 in order, one at a time). Not built.
Revised 2026-12-19 after the review (findings E12, E14, E15, E16, A6, A11); the owner sees the diff before the build.
Risk: **high** (the agent clicks and types in the person's own signed-in browser).
Verification: `bash tests/run.sh`.
After: BX5, V9a (its ask rules). BX9 adds the checks on where an act lands, and must be built before BX7 turns this on.

## Today
After BX5 the agent can read the shared tab. It can't act in it.

## The change
Six **act** tools in `bin/browser_mcp.py`, each `readOnlyHint: false`, with Playwright's own names so V9a's rules apply:
- **`browser_click`** (`ref`): scrolls the item into view, finds its centre (`DOM.getBoxModel`), and sends mouse move,
  press and release.
- **`browser_type`** (`ref`, `text`, optional `submit`): focuses the item, inserts the text (`Input.insertText`), and presses
  Enter if `submit`. **A password field is refused**: "the person types passwords". The extension checks with a fixed
  function. BX9 widens this check.
- **`browser_press_key`** (`key`): one key from a fixed table (Enter, Tab, Escape, Backspace, Delete, arrows, Home, End,
  PageUp, PageDown, or one printable character). No modifier combinations.
- **`browser_select_option`** (`ref`, `values`): runs the extension's own fixed function with the values as data.
- **`browser_navigate`** (`url`): checked against the folder's sites (BX2), then `Page.navigate`.
- **`browser_navigate_back`**: goes back one history entry, if that entry's site is on the list. At the first entry it
  answers "no earlier page in this tab".
- **Refs go stale.** A `ref` from an earlier snapshot is refused: "that ref is stale; take a new snapshot". So is a ref
  after the main frame navigates: the extension listens for `Page.frameNavigated` of the main frame and clears every ref.
- **A ref that has no box is refused.** If `DOM.getBoxModel` fails, or the box is zero-sized (a hidden or removed item), the
  answer is "that item is not visible; take a new snapshot", and no event is sent.
- **A dialog stops the page.** While `Page.javascriptDialogOpening` has no matching close, every act answers "the page
  shows a dialog; close it in the browser". The extension never accepts or dismisses one, and none of the commands wait on
  a page that is blocked.
- **Results come from fixed text.** An act's answer is "clicked", "typed", and so on, or a fixed error. If a result has to
  carry something the page wrote, it goes below the data line, as in BX5.
- Every act goes through BX2's guard and BX1's Stop. There is no tool that runs agent-written code.
- The ask-first rules: `browser_click`, `browser_type`, `browser_press_key` and `browser_select_option` are in `ask` already
  (V9a). `browser_navigate` and `browser_navigate_back` are added for folders on the person's own browser in BX7.

### Source and change
New file, as added lines (a sketch).
```diff
+++ extension/commands/act.js
+const KEYS = Object.freeze({ Enter: {...}, Tab: {...}, Escape: {...}, Backspace: {...}, ArrowUp: {...} /* ... */ });
+export async function click(ctx, { ref }) {
+  const node = ctx.refs.get(ref); if (!node) throw new Error("that ref is stale; take a new snapshot");
+  if (ctx.dialogOpen) throw new Error("the page shows a dialog; close it in the browser");
+  await ctx.cdp("DOM.scrollIntoViewIfNeeded", { backendNodeId: node });
+  let model; try { ({ model } = await ctx.cdp("DOM.getBoxModel", { backendNodeId: node })); } catch {}
+  if (!model || !model.width || !model.height) throw new Error("that item is not visible; take a new snapshot");
+  const [x, y] = centre(model.content);
+  for (const type of ["mouseMoved", "mousePressed", "mouseReleased"])
+    await ctx.cdp("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: 1 });
+}
+export async function type(ctx, { ref, text, submit }) {...}    // refuses a password field (fixed function)
+export async function pressKey(ctx, { key }) {...}              // KEYS only
+export async function selectOption(ctx, { ref, values }) {...}  // fixed function, values as a JSON argument
+export async function navigate(ctx, { url }) {...}              // BX2: originOf(url) on the list, else refused before any CDP call
+export async function navigateBack(ctx) {...}                   // Page.getNavigationHistory: currentIndex 0 -> "no earlier page in this tab"
+++ extension/background.js (events)
+  // Page.frameNavigated with no parentId clears ctx.refs; Page.javascriptDialogOpening / Closed set and clear ctx.dialogOpen
```
`bin/browser_mcp.py` gets the six tool entries in `TOOLS`. `.ade/context/browser-extension.md` lists the act commands.
`checkCdp` (BX1) gains `Page.frameNavigated`-style events only as inbound events, never as sent methods; the sent
allowlist gains `DOM.scrollIntoViewIfNeeded`, `DOM.getBoxModel`, `DOM.focus`, `Input.dispatchMouseEvent`,
`Input.dispatchKeyEvent`, `Input.insertText` and `Page.navigate`, and nothing else.

## Why these limits
- **Playwright's names.** One rule list, one place to check, and a test that fails when a tool has no rule.
- **No modifier combinations.** Ctrl or Cmd with a key can run browser commands (copy, close tab, save).
- **No password typing.** A secret the agent holds shouldn't go into a form. The person types it.
- **No file upload, drag, hover or dialog tool.** Each needs its own story and its own ask rule.
- **Refs go stale on purpose.** A click on a ref the page has since replaced would hit the wrong thing.
- **A hidden item gets no click.** A zero box has its centre at the corner of the page; a click there lands on something else.
- **A dialog blocks the page's thread.** CDP calls would hang until the person acts, so the agent is told at once.
- **Where an act lands is BX9's job.** This story sends the events. BX9 checks the target (link, form, frame) before any of them.

## Acceptance criteria (better-ade/ade-browser-extension `tests/run.sh` in node, except 10 in ade-brain `tests/test_browser_mcp.sh`)
1. **click_hits_centre_of_ref**: Given a ref with a known box, then the three mouse events go to its centre, in order. A ref
   from an earlier snapshot is refused and sends no event.
2. **type_inserts_and_submits**: The text goes through `Input.insertText` after `DOM.focus`. With `submit`, Enter follows.
3. **password_field_refused**: Given a password field, then nothing is inserted and the answer says the person types passwords.
4. **press_key_table_only**: A key in the table sends key down and up. `Control+a`, `Meta+w` and a multi-character name are refused.
   At the one CDP door, `checkCdp` refuses `Input.dispatchKeyEvent` with a `commands` field (it can paste the person's
   clipboard) or `modifiers` other than 0 (BX1 review).
5. **select_option_fixed_function**: The call uses the extension's own function, with the values passed as an argument, never
   joined into code. A value like `'); alert(1); ('` is only data.
6. **navigate_checks_the_list**: An off-list or non-http(s) URL is refused with no `Page.navigate`. An allowed one navigates.
   `navigate_back` is refused when the previous entry is off the list, and at the first entry it answers "no earlier page in this tab".
7. **stop_ends_an_act**: Given Stop during a click, then the remaining events are not sent and the answer is "stopped by the person".
8. **navigation_clears_refs**: Given a main-frame `Page.frameNavigated`, then every earlier ref is refused as stale and sends
   no event. A `frameNavigated` of a child frame does not clear them.
9. **unclickable_and_dialog_refused**: Given `DOM.getBoxModel` fails, or returns a zero-sized box, then the answer is "that
   item is not visible; take a new snapshot" and no mouse event is sent. Given an open dialog, every act answers "the page
   shows a dialog; close it in the browser" with no CDP call, and after the dialog closes acts work again.
10. **acts_covered_by_rules**: Every tool in `tools/list` that is not read-only is in `ask` in `templates/folder-settings.json`
    and `.claude/settings.json`, except `browser_navigate` and `browser_navigate_back` (BX7). No read-only tool is in `ask`.

## Not in this story
File upload, drag, hover, dialogs (accepting them), resize, tabs, console and network. Navigation rules (BX7). Checks on the
target of a click, Enter or submit, on frames, and on what a text field is (BX9).

## Verification record
Reviewer: the reviewer agent (a subagent that did not build it), 2026-12-20; risk high: the build's review, the test
check and one adversarial pass, on the stronger model.

**Verdict: Done.**
- better-ade/ade-browser-extension 1430e25, `bash tests/run.sh`: exit 0
  ```
  ok    extension tests (38 top-level)
  ok    gitleaks
  ok
  ```
- better-ade/ade-brain 4da6e56, `bash tests/run.sh`: exit 0, 77 ok, 0 FAIL, 13:15:17 to 14:36:32 PST
  (test_browser_host.sh, test_browser_mcp.sh, test_browser.sh ok; last line "ok    e2e_share.sh").
- CI: ade-brain#176 ci/verify pass, ci-linux/verify pass; ade-browser-extension#5 ci/verify pass, ci-linux/verify pass.
- ACs 1-9: the extension's extension/test/act.test.mjs top-level tests of the same names, checked by tests/run.sh by
  name. AC10: tests/test_browser_mcp.sh acts_covered_by_rules (reads templates/folder-settings.json and
  .claude/settings.json).
- Mutants: extension 14/15 killed (the survivor is equivalent: the ctx.node gen check; refs are cleared on navigation
  and never repeat); hub 8/8 killed.
- Adversarial pass: no material finding; 9 minor, fixed forward in BX6a: a timed-out act can run later (fix before
  BX7); isPassword misses closed shadow roots and XHTML (BX9); the door lets mouse modifiers, buttons and wheel
  through; a dialog open at share time; a same-document navigation keeps refs; refs restart from e1 after a worker
  restart; the known limits are not in the contract; fixed functions need no objectId; a non-string error raises
  TypeError.
