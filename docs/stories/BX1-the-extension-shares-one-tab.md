# BX1: the extension shares one tab

Status: **Approved** (owner picked C on the picker, 2026-12-19: "let's build a chrome extension please", "pick C"; then "yes please" to building BX1 to BX8 in order, one at a time). Not built.
Revised 2026-12-19 after the review (findings A2, A3, A12, V4); the owner sees the diff before the build.
Risk: **high** (an agent acts in the person's own signed-in browser).
Verification: `bash tests/run.sh` in better-ade/ade-browser-extension.
After: none. BX2 and BX3 come after this one.
Moved 2026-12-19 (owner's yes): the extension lives in its own public repo, better-ade/ade-browser-extension. ade-brain keeps this story and the
contract (`.ade/context/browser-extension.md`).

## Today
The hub has no browser extension. A folder's browser is a headless Chromium that the hub starts. It can't use the
person's own browser.

## The change
`extension/` (in better-ade/ade-browser-extension) is a Manifest V3 extension named "ADE Browser", loaded unpacked.
- The toolbar popup offers "Share this tab with <folder>", one button per folder that has an MCP server waiting (the host
  sends the list, BX3). Each button shows the hub's name and a short **code** (the server makes it; the agent's message
  "share a tab with <folder>" quotes it, so the person checks the two match before clicking). One tab at a time. A second
  share is refused.
- Sharing attaches `chrome.debugger` (CDP) to that tab. Chrome's "started debugging this browser" bar stays.
- While a tab is shared the toolbar badge reads "ADE". The popup shows the folder and **Stop**.
- **Stop** detaches at once. Every pending and later command gets "stopped by the person" until the person shares again.
- A share also ends, with its own reason, when the tab closes, when the person cancels Chrome's bar, when the host says
  the folder's server disconnected (`closed`), and when the computer goes **idle or locks** (`chrome.idle`, 300 s by
  default). A share is bound to the server that asked for it; a new share needs a new click.
- When the extension connects to the host it says `hello` with its browser (`chrome` or `brave`, from
  `navigator.userAgentData.brands`; Chromium counts as `chrome`). The host uses it in BX3. The builder checks the Brave
  value in Brave first; if the service worker does not see Brave's brand, the popup page reads `navigator.brave` and sends it.
- All CDP calls go through one wrapper (`extension/cdp-policy.js` and the `cdp` function) with an **allowlist of methods**.
  Anything else is refused. `Runtime.callFunctionOn` is allowed only with a function the extension itself ships (a frozen
  table that grows only by a reviewed change: BX6 and BX9 add to it).
- No content scripts, no host permissions, no remote code, no `eval`, no `innerHTML`.
- `extension/manifest.json` carries the public key (`key`) for a stable id. The private key was made once and thrown away;
  unpacked loading doesn't need it.

### Source and change
New files, shown as added lines (a sketch).
```diff
+++ extension/manifest.json
+{
+  "manifest_version": 3,
+  "name": "ADE Browser",
+  "version": "0.1.0",
+  "key": "<base64 public key, SPKI DER>",
+  "permissions": ["debugger", "storage", "nativeMessaging", "activeTab", "idle"],
+  "background": { "service_worker": "background.js", "type": "module" },
+  "action": { "default_popup": "popup.html", "default_title": "ADE Browser" }
+}
+++ extension/cdp-policy.js
+export const ALLOWED = Object.freeze([
+  "Accessibility.getFullAXTree", "DOM.getBoxModel", "DOM.scrollIntoViewIfNeeded", "DOM.focus", "DOM.resolveNode",
+  "Input.dispatchMouseEvent", "Input.dispatchKeyEvent", "Input.insertText",
+  "Page.enable", "Page.captureScreenshot", "Page.navigate", "Page.getNavigationHistory",
+  "Page.navigateToHistoryEntry", "Runtime.callFunctionOn",
+]);
+export const FIXED_FUNCTIONS = Object.freeze({ selectOptions: "function (v) {...}", isPassword: "function () {...}" });
+export function checkCdp(method, params) {
+  if (!ALLOWED.includes(method)) throw new Error("not allowed: " + method);
+  if (method === "Runtime.callFunctionOn" && !Object.values(FIXED_FUNCTIONS).includes(params.functionDeclaration))
+    throw new Error("not allowed: a function the extension does not ship");
+}
+++ extension/background.js
+import { checkCdp } from "./cdp-policy.js";
+export function createBackground(chrome, port) {
+  let shared = null;                       // { tabId, folder, hub } or null
+  async function share(tabId, hub, folder, code) {...}   // one tab; chrome.debugger.attach({ tabId }, "1.3"); badge "ADE"; the code must be the one the host listed
+  async function stop(reason) {...}           // detach first; answer pending commands "stopped by the person"; tell the host
+  async function cdp(method, params) { checkCdp(method, params); return chrome.debugger.sendCommand({ tabId: shared.tabId }, method, params); }   // the only sendCommand in extension/
+  async function dispatch(msg) {...}          // a table of commands; unknown names are refused
+  chrome.idle.setDetectionInterval(300);
+  chrome.idle.onStateChanged.addListener((s) => { if (s === "idle" || s === "locked") stop("idle"); });
+  return { share, stop, dispatch };
+}
+++ extension/popup.html, extension/popup.js     // text via textContent only
+++ .ade/context/browser-extension.md           // the wire contract (epic)
```

## Why these limits
- **Allowlist, not blocklist.** A new CDP method does nothing until someone adds it, in a reviewed change.
- **One door for CDP.** Only `cdp` calls `chrome.debugger.sendCommand`, so no later command can skip the allowlist, Stop or
  the site guard. A test scans for it (AC7).
- **No raw CDP on the wire.** The agent can't ask for a method; it can only name a command the extension knows (BX5, BX6).
- **Stop detaches before it answers.** A slow reply must not leave the agent in control.
- **The bar stays.** It is the person's own sign that something is attached.
- **The idle limit.** A share is for a person at the computer. Without it, a phone's "yes" could drive a browser nobody
  watches. It adds the `idle` permission, which shows nothing to the person and gives no access to pages.
- **The code and the bound share.** Any process of this user can talk to the socket (BX3). The code lets the person see
  that the folder in the popup is the session that is asking, and the share dies with that session.

## Acceptance criteria (better-ade/ade-browser-extension `tests/run.sh`, which runs `node --test extension/test/*.test.mjs` with a fake `chrome` API)
1. **manifest_is_minimal**: The manifest is MV3, named "ADE Browser", with exactly the five permissions above (`debugger`,
   `storage`, `nativeMessaging`, `activeTab`, `idle`), no `host_permissions`, `content_scripts`, `externally_connectable` or
   `update_url`, and a `key` that parses as a public key.
2. **share_attaches_one_tab**: Given a share for tab 7, then the debugger attaches to tab 7 only. A second share while one
   is live is refused and attaches nothing.
3. **badge_shows_driving**: The badge reads "ADE" while shared and is empty after a stop.
4. **stop_detaches_at_once**: Given a command in flight, when Stop runs, then detach is called first, the command answers
   "stopped by the person", and later commands answer the same until a new share.
5. **closed_or_cancelled_stops**: Given the tab closes, or the debugger's own detach event fires, or the host sends
   `closed` for the shared folder, then the share ends, the reason is "tab closed", "browser" or "the agent's session
   ended", and the host is told. A `closed` for another folder changes nothing.
6. **cdp_policy_allowlist**: The allowed set is exactly the list above. `Runtime.evaluate`, `Runtime.compileScript`,
   `Page.addScriptToEvaluateOnNewDocument`, `Fetch.*`, `Network.getCookies`, `Storage.*`, `Target.*`, `Debugger.*` and
   `Browser.*` are refused. `callFunctionOn` with any other function is refused.
7. **no_dynamic_code_and_one_cdp_door**: A scan of `extension/` finds no `eval`, `new Function`, `innerHTML`,
   `insertAdjacentHTML`, `document.write` or remote script. `chrome.debugger.sendCommand` occurs once, in `cdp`, and
   `chrome.debugger.attach` once, in `share`; any other occurrence fails the scan. A folder name like `<img onerror=x>`
   shows as text in the popup's model.
8. **no_private_key**: No `*.pem` and no "PRIVATE KEY" text under `extension/` or in `git ls-files`.
9. **idle_or_lock_stops**: Given the idle detection interval is 300 s, then an `idle` or `locked` state ends the share
   with the reason "idle" (detach first, host told), and `active` does not. Later commands answer that the share ended.
10. **code_and_hello**: The popup lists each waiting folder with its hub name and code, and sharing sends that code. A
    share whose code is not the host's is refused and attaches nothing. `hello` names the browser: `chrome` for Chrome
    and Chromium, `brave` for Brave (a fake `navigator`).

## Not in this story
The site list (BX2). The host and socket (BX3). The commands themselves (BX5, BX6). Installing the host (BX4).

## Verification record
None yet.
