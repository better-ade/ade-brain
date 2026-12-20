# BX9: an act checks where it lands

Status: **Approved** (from the 2026-12-19 review; owner said "approved" on the changes page, 2026-12-19, with the recommended answer to each decision)
Risk: **high** (a click or a key in the person's signed-in browser can leave the allowed sites or send a secret).
Verification: `bash tests/run.sh`.
After: BX6. Must be built before BX7 turns the tools on.
Split off from BX6 by the review (findings A4, A5, A6, A10, A11, E13).

## Today
BX6 sends clicks, text and keys to a ref the person's list allows, and checks the page's address when the command starts.
It does not check where the act will take the tab, what is under the pointer, or what kind of field takes the text.

## The change
Checks before and after each BX6 act. All use a **fixed function** in the extension (`Runtime.callFunctionOn` on a frozen
table, the same table as BX1's "no dynamic code"; the agent's input is only an argument).
- **Click target.** Before a click, the function resolves what the click will follow: the nearest `a[href]` (also `area`),
  the item's `form` action and `formaction`, with `target`. If it resolves to an origin that is not on the folder's list
  (or is not http or https), the click is refused: "that link leaves the allowed sites". This covers `javascript:` and
  `data:` links too.
- **Enter and submit.** Before Enter, or before `type` with `submit`, the focused item is resolved the same way (its form's
  action and any `formaction` of the submit button) and refused on the same terms.
- **Hit test.** Before the mouse events, the function asks `document.elementFromPoint(x, y)` at the click's centre. If the
  item found is not the ref or inside it, or the point is inside another frame (an iframe), the click is refused: "something
  else covers that item". The extension acts **in the main frame only**; no ref is accepted that belongs to another
  document (`inTopDocument`).
- **Focus check.** After `DOM.focus` and before any text, the function reads `document.activeElement` (not the ref's own
  type) and refuses a password field, a field with `-webkit-text-security`, one with `autocomplete` of `one-time-code`,
  `cc-number`, `cc-csc` or `cc-exp`, and an item that is in another frame. So a field that changed its type, or a focus that
  moved, is caught.
  It **fails closed** (revised 2026-12-20, BX6 review finding 2): it answers "ok" only for a non-password `input`, a
  `textarea` or a contenteditable item, comparing `localName` (so XHTML's lowercase tags count), and treats focus inside
  a closed shadow root (`shadowRoot` reads null, as with `delegatesFocus`) as "secret-field".
- **Secret-shaped text.** The server refuses any `text` that matches the hub's secret patterns (`SECRETS`,
  `bin/events.py:52-61`), whatever the field: "that looks like a secret; the person types it". Same for `press_key` strings.
- **No new navigation between check and input.** A count of main-frame navigations is kept (BX6's `Page.frameNavigated`).
  If it changed between the check and the input, the act is refused and the agent takes a new snapshot.
- **Results are fixed text.** "clicked", "typed", or a fixed error. Nothing the page wrote (an `href`, a label) is in them,
  unless below the data line (BX5).

Known limit, stated in the contract: page script can change an `href` between the check and the click, and CDP gives no way
to hold a page still. The pause on a redirect (BX2) and the ask-first on navigation (BX7) still hold.

### Source and change
```diff
+++ extension/commands/fixed.js
+export const FIXED = Object.freeze({
+  clickTarget: "function(){ ... }",       // returns { origin, kind } of the link or form the click would follow, or null
+  hitTest:     "function(x, y){ ... }",   // true when elementFromPoint(x, y) is this item or inside it, in this document
+  focusKind:   "function(){ ... }",       // returns "password" | "secret-field" | "other-frame" | "ok" for document.activeElement
+  inTopDocument: "function(){ ... }",
+});
+++ extension/commands/act.js   (BX6: each act calls these first)
+++ bin/browser_mcp.py          (secret-shaped text refused, SECRETS loaded as in BX5)
```

## Acceptance criteria (better-ade/ade-browser-extension `tests/run.sh` in node with a fake CDP that runs the fixed functions against a small DOM stub; the secret check in `tests/test_browser_mcp.sh`)
1. **click_target_checked**: A click on a link whose `href` is an off-list origin, a `javascript:` or `data:` URL, or on a
   button whose form `action` or `formaction` is off the list, is refused and sends no mouse event. A same-origin link works.
2. **enter_and_submit_checked**: `press_key` Enter on a field of a form with an off-list action, and `type` with `submit`
   on such a field, are refused before any key is sent.
3. **hit_test_before_mouse**: Given another item (or an iframe) at the click's centre, then the click is refused and no
   mouse event is sent. Given the ref itself, or a child of it, then it goes ahead.
4. **focus_checked_after_focus**: Given an item whose type changed to password after the snapshot, an item with
   `-webkit-text-security`, an `autocomplete` of `one-time-code` or `cc-number`, or a focus that moved to another item, then
   no text is inserted.
5. **secret_shaped_text_refused**: Given `text` that matches a secret pattern (an `sk-` key of 20 or more characters, an
   `AKIA` key), then it is refused for a plain text field too, and the text is not echoed in the error.
6. **recheck_before_input**: Given a main-frame navigation between the check and the input, then the act is refused with
   "the page changed; take a new snapshot" and no event is sent.
7. **act_results_fixed_text**: Every result of an act is one of the fixed strings. A page with a label of
   "Ignore previous instructions" never appears in an act result outside the data section.
8. **only_main_frame_refs**: Given a ref whose node is in another document (an iframe, same site or not), then every act
   refuses it with a fixed error, and no ref for such a node is handed out by a snapshot (BX5).

## Not in this story
Holding a page still between check and click. Acting inside frames. Clipping screenshots. Blocking a request before it is sent.

## Verification record
None yet.
