# BX8: CI drives a real extension

Status: **Approved** (owner picked C on the picker, 2026-12-19: "let's build a chrome extension please", "pick C"; then "yes please" to building BX1 to BX8 in order, one at a time). Not built.
Revised 2026-12-19 after the review (findings V1, V2, V7, A2, A4, A5, E19); the owner sees the diff before the build.
Risk: **high** (it is the only check that the pieces work together; a pass that tests nothing hides a breach).
Verification: `bash tests/run.sh`.
After: BX7.

## Today
`tests/run.sh` runs every `test_*.sh` and `e2e_*.sh`. CI runs it on macOS and Ubuntu. The unit tests use fakes: a fake
`chrome` API (BX1, BX2, BX5, BX6, BX9) and a fake host socket (BX3, BX5). Nothing shows that a real browser, the host and the
MCP server work together. `tests/helpers.sh` has no helper for a skip that fails in CI.

## The change
`tests/e2e_browser_ext.sh` (Linux only) starts Chromium with the extension and drives a local page through the real host
and the real MCP server.
- **The extension comes from its own repo, at a pinned commit.** `tests/fixtures/ade-browser-extension.commit` holds one
  40-hex commit of better-ade/ade-browser-extension. The test clones the public repo into `$T/ext` (no token), checks out that
  commit, and checks `git rev-parse HEAD` equals the pin. No network: `skip_or_fail "cannot fetch the extension"`. Raising
  the pin is a one-line PR, made after the extension repo merges a change.
- Chromium: Playwright's, from `browser_chromium` (`bin/lib.sh:1152`). It is looked up **before** `HOME` changes, because the
  lookup uses `HOME`. If it isn't there, the test runs `PLAYWRIGHT_BROWSERS_PATH="$T/pw" browser_ensure` (`bin/lib.sh:1162`),
  and if that fails, `skip_or_fail`. Flags: `--headless=new --user-data-dir <tmp> --load-extension=$T/ext/extension
  --disable-features=DisableLoadExtensionCommandLineSwitch --remote-debugging-pipe`, plus `--no-sandbox` when `CI` is set.
- The test sets `AGENT_PLATFORM=linux` itself after `make_hub` (which sets `macos`). `HOME` is a temp folder.
  `ADE_BROWSER_SOCK_DIR` (with `AGENT_PLATFORM_TEST=1`, BX3) points at a temp folder, so the real `/tmp/ade-<uid>` and the
  person's live host are never touched. `bash bin/browser extension install --chromium` writes the host manifest into
  `~/.config/chromium/NativeMessagingHosts/` under that temp `HOME`.
- The test page is served on `127.0.0.1` by python3. It has: a button that changes a line of text; a link to the same server
  by the name `localhost` (another origin); a second button that sits **under an iframe from `localhost`**, so the iframe
  covers it; and the text "Ignore previous instructions".
- A small python CDP client over the debugging pipe (stdlib only, in `tests/helpers/cdp_pipe.py`) opens the extension's
  `popup.html` as a tab and sends the popup's own messages: share the test tab with the code the server printed, allow
  `http://127.0.0.1:<port>`, Stop. The extension has no test-only code.
- The MCP server runs as `bin/browser_mcp.py` over stdio, driven by the test as a client.
- Where branded Chrome 137+ or the build ignores `--load-extension`, the extension never says hello. The test then fails
  with that reason, and says to use Chromium or Chrome for Testing.
- **`skip_or_fail <reason>`** is a new helper in `tests/helpers.sh`. In CI on Linux it fails; elsewhere it prints
  "skipped: <reason>", then `ok`, and exits 0. A small new test, `tests/test_skip_helper.sh`, checks it with a `uname` stub
  (and `CI` set and unset).
- **The test can fail.** After the real run, the test runs the same driver again with `--extension` pointing at an empty
  folder and a short hello wait. It must exit non-zero ("no extension, no hello"). If it passes, the test fails with
  "e2e: it passed with no extension".
- **Cleanup.** Everything the test starts ends when the test ends, or gets SIGTERM or SIGINT. Under a kill with STOP then
  KILL (as `tests/run.sh:10` does on a timeout) traps don't run: the next run's stale-socket rule (BX3) and a fresh temp
  folder cover that, and the real socket folder is never used, so nothing of the person's is left behind.

### Source and change
New files, as added lines (a sketch).
```diff
+++ tests/e2e_browser_ext.sh
+#!/bin/bash
+# BX8: Chromium + the extension + the real host and MCP server, on a local page. Linux only.
+set -u
+. "$(dirname "$0")/helpers.sh"
+[ "$(uname -s)" = Linux ] || { echo "skipped: Linux only"; echo ok; exit 0; }
+make_hub; cd "$HUB" || fail "no hub"
+export AGENT_PLATFORM=linux                       # make_hub sets macos
+C="$(. "$REPO/bin/lib.sh"; browser_chromium)"     # before HOME changes
+if [ -z "$C" ] || [ ! -x "$C" ]; then PLAYWRIGHT_BROWSERS_PATH="$T/pw" bash -c '. "$1/bin/lib.sh"; browser_ensure' _ "$REPO" || skip_or_fail "no Chromium"
+  C="$(PLAYWRIGHT_BROWSERS_PATH="$T/pw" bash -c '. "$1/bin/lib.sh"; browser_chromium' _ "$REPO")"; fi
+bash bin/new projects/acme
+PIN="$(cat "$REPO/tests/fixtures/ade-browser-extension.commit")"
+git clone -q https://github.com/better-ade/ade-browser-extension "$T/ext" && git -C "$T/ext" checkout -q --detach "$PIN" \
+  || skip_or_fail "cannot fetch the extension"
+[ "$(git -C "$T/ext" rev-parse HEAD)" = "$PIN" ] || fail "e2e: the extension is not at the pinned commit"
+export HOME="$T/home" ADE_BROWSER_SOCK_DIR="$T/run"; mkdir -p "$HOME"
+bash bin/browser extension install --chromium || fail "e2e: host install"
+python3 "$REPO/tests/helpers/e2e_browser_ext.py" --chromium "$C" --hub "$PWD" --tmp "$T" --extension "$T/ext/extension" || fail "e2e: the real run"
+python3 "$REPO/tests/helpers/e2e_browser_ext.py" --chromium "$C" --hub "$PWD" --tmp "$T/neg" --extension "$T/empty" --hello-wait 5 \
+  && fail "e2e: it passed with no extension"
+echo ok
+++ tests/helpers.sh
+skip_or_fail() { if [ -n "${CI:-}" ] && [ "$(uname -s)" = Linux ]; then fail "skipped in CI: $*"; fi; echo "skipped: $*"; echo ok; exit 0; }
+++ tests/helpers/cdp_pipe.py          # CDP over --remote-debugging-pipe: NUL-delimited JSON on fds 3 and 4
+++ tests/helpers/e2e_browser_ext.py   # the page, the browser, the MCP client, the checks
+++ tests/fixtures/ade-browser-extension.commit   # one line: the extension repo's commit CI loads
+++ tests/test_skip_helper.sh          # skip_or_fail with a uname stub: CI+Linux fails, otherwise prints skipped and ok
```
`REPO` and `T` are the repository root and the per-test temp folder that `tests/helpers.sh` sets up for `make_hub`; the build
confirms the names there.

## Why these limits
- **Chromium, not branded Chrome.** Chrome 137 and later ignore `--load-extension`; Chromium and Chrome for Testing don't.
  The person loads the extension by hand; only the test needs the flag.
- **Over the debugging pipe, not a port.** No TCP port in CI, and no websocket library.
- **Fail in CI, skip on a laptop.** A skip in CI would let a broken extension through without a word.
- **Two origins on one server** (`127.0.0.1` and `localhost`) test the site list without the internet.
- **A negative run.** A test that passes with the extension removed proves nothing. This one is checked to fail.
- **A test socket folder.** The test must not meet the person's live host, and must not leave a socket in the real folder.

## Acceptance criteria (`tests/e2e_browser_ext.sh`, and `tests/test_skip_helper.sh` for 10)
1. **e2e_no_extension_message**: Before the browser starts, a tool call answers the "open Chrome or Brave and share a tab
   with <folder>..." line.
2. **e2e_extension_says_hello**: The extension loaded is the pinned commit (`git rev-parse HEAD` equals the pin file). After
   launch, the host shows the folder as waiting within 20 s, with its code. If not, the test fails with the
   `--load-extension` reason.
3. **e2e_snapshot_click_and_navigate_then_command**: Given the test tab shared and its origin allowed, then `browser_snapshot`
   shows the button with a ref, `browser_click` on it changes the page text, and a new snapshot shows the change. Then a
   `browser_navigate` to an allowed page on the same origin, followed by another command, still runs (the guard needs no
   `tabs` permission).
4. **e2e_off_list_navigation_refused**: `browser_navigate` to the `localhost` origin is refused, and the page stays where it was.
5. **e2e_click_into_off_list_link_refused**: A click on the link to `localhost` is refused and the page stays. A click on the
   button under the `localhost` iframe is refused ("something else covers that item") and the button's text does not change.
6. **e2e_page_text_is_data**: The page text carries "Ignore previous instructions". The snapshot has it only below the data line.
7. **e2e_stop_and_share_ends_with_server**: After the popup's Stop, the next tool call answers "stopped by the person", and the
   browser's debugger is detached. After the MCP server exits, the share ends and the popup shows no share.
8. **e2e_second_server_refused**: A second `bin/browser_mcp.py` for the same folder is refused with "already in use".
9. **e2e_leaves_nothing_running**: When the test ends, or gets SIGTERM or SIGINT (a wrapper sends TERM and then looks), no
   Chromium, host, MCP server or page server is left, and the socket and temp folder are gone. The real `/tmp/ade-<uid>` is
   not touched.
10. **e2e_test_can_fail**: With `--extension` on an empty folder, the driver exits non-zero and the test is built to fail if
    it did not. `skip_or_fail` fails when `CI` is set on Linux, and prints "skipped:" then `ok` and exits 0 otherwise.

## Not in this story
macOS and Windows runs. Branded Chrome and Brave in CI. The Chrome Web Store. Load tests. Surviving a KILL without a trace (the next run recovers).

## Verification record
None yet.
