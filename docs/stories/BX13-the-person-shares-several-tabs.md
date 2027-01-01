# BX13: the person shares several tabs, and every guard holds for each

Status: **Replaced, do not build** (2027-01-01). Automation mode took its place: BX19 (extension) and BX20 (hub). Kept
as a record of the design. It was a draft of 2026-12-24, asked by the owner: "also ade-extension should support multiple
tabs".

Risk: **high**. More of the person's signed-in browser is reachable at once, and a guard written for one tab can leak
between two.

Repo: better-ade/ade-browser-extension. The hub's half is BX14. Line numbers are from b7af55f.

## Recommendation
The person shares each tab from the popup, one press and one code check per tab. The agent can list the shared tabs of
its own folder and name one in each call. It never opens, closes or shares a tab.

- A tab belongs to one folder. Several folders may each hold tabs at the same time. At most 5 shared tabs in all.
- Each shared tab has a handle (`t1`, `t2`, ...), shown in the popup, never reused while the browser runs.
- There is no hidden "selected tab". Switching is naming another handle, so the permission prompt for an act shows which
  tab it goes to (BX14 adds `tab` and `site` to the act's arguments).

**Alternative, not recommended: the agent opens its own tabs on allowed sites.**

| | Person shares each tab (recommended) | Agent opens tabs |
|---|---|---|
| Clicks | one Share per tab | none after the site is allowed |
| Consent | per tab, with the code | per site only: any allowed site, with the person's sign-ins, whenever the agent likes |
| Promise "only in a tab you share" | holds | false: listing, single purpose and privacy policy are rewritten and reviewed as a new behaviour |
| Guards | the ones we have, made per tab | new ones too: who may close a tab, how many, what happens to them at Stop |

It fits unattended work better. It can be a later story with its own yes; nothing here blocks it.

## Today
One share, in one variable.

`extension/background.js:161-163`
```js
  async function share(tabId, hub, folder, code) {
    ...
    if (shared) return { ok: false, error: "a tab is already shared with " + shared.folder };
```
```diff
-  let shared = null;                              // :130
+  const shares = new Map();                       // handle "t<n>" -> share
+  const MAX_SHARES = 5;
   async function share(tabId, hub, folder, code) {
-    if (shared) return { ok: false, error: "a tab is already shared with " + shared.folder };
+    if ([...shares.values()].some((s) => s.tabId === tabId)) return { ok: false, error: "that tab is already shared" };
+    if (shares.size && !hostTakesTabs(hub, folder)) return { ok: false, error: "a tab is already shared" };
+    if (shares.size >= MAX_SHARES) return { ok: false, error: "5 tabs are shared already; stop one first" };
```

`extension/background.js:581-583`, `643`, `649-650`
```js
  async function dispatch(msg) {
    ...
    const s = shared;
  chrome.tabs.onRemoved.addListener((tabId) => { if (shared && shared.tabId === tabId) stop("tab closed"); });
  chrome.debugger.onDetach.addListener((source, reason) => {
    if (shared && source && source.tabId === shared.tabId) stop(reason === "target_closed" ? "tab closed" : "browser", { detached: true });
```
```diff
-    const s = shared;
+    const mine = [...shares.values()].filter((x) => x.folder === msg.folder && x.hub === msg.hub);
+    if (msg.cmd === "tabs") return post({ id, ok: true, result: await listTabs(mine) });
+    if (msg.tab === undefined && mine.length > 1) return post({ id, ok: false, error: "name a tab: browser_tabs lists them" });
+    const s = msg.tab === undefined ? mine[0] : mine.find((x) => x.handle === msg.tab);
+    // another folder's handle and an unknown one get the same answer
-  chrome.tabs.onRemoved.addListener((tabId) => { if (shared && shared.tabId === tabId) stop("tab closed"); });
+  chrome.tabs.onRemoved.addListener((tabId) => { const s = byTabId(tabId); if (s) stop(s, "tab closed"); });
-    if (shared && ...) stop(...);
+    if (reason === "canceled_by_user") return stopAll("browser", { detached: source.tabId });
+    const s = source && byTabId(source.tabId); if (s) stop(s, "tab closed", { detached: true });
```
`stop` (`:259-274`), the debugger events (`:657-658`), the host's `closed` (`:601-602`) and the popup's `stop` (`:631`)
take the same shape: act on one share, or on every share of one folder, or on all.

The browser's block rules are written for one share, and **the allow rules name no tab**. With two shares, one folder's
sites would open in another folder's tab. This is the change that must not be missed.

`extension/gate.js:14-22`
```js
export function rulesFor({ tabId, children, others, origins }) {
  const block = (condition) => ({ priority: 1, action: { type: "block" }, condition: { ...condition, resourceTypes: [...TYPES] } });
  const rules = [block({ tabIds: [tabId, ...children] })];
  if (others) rules.push(block({ excludedTabIds: [...others, -1] }));
  for (const o of origins) {
    if (/[*^|]/.test(o)) continue;
    rules.push({ priority: 2, action: { type: "allow" }, condition: { urlFilter: "|" + o + "/", resourceTypes: [...TYPES] } });
  }
```
```diff
-export function rulesFor({ tabId, children, others, origins }) {
+export function rulesFor({ shares, others, windowOrigins }) {   // shares: [{ tabId, children, origins }]
-    rules.push({ priority: 2, action: { type: "allow" }, condition: { urlFilter: "|" + o + "/", ... } });
+    // one allow per share and origin, held to that share's own tabs
+    condition: { urlFilter: "|" + o + "/", tabIds: [s.tabId, ...s.children], resourceTypes: [...TYPES] }
+    // while an act's window is open: new tabs get only the origins on the list of every folder with an open window
+    condition: { urlFilter: "|" + o + "/", excludedTabIds: [...others, -1], resourceTypes: [...TYPES] }
```
`createGate` (`gate.js:27`) holds one `held`; it holds one per share, writes their union with distinct rule ids, and
`tabs.onCreated` (`gate.js:70-73`) closes a tab opened by **any** shared tab.

The popup offers Share only while nothing is shared.

`extension/popup.js:28`
```js
  const list = !shared && Array.isArray(s.waiting) ? s.waiting : [];
```
```diff
-  const list = !shared && Array.isArray(s.waiting) ? s.waiting : [];
+  const list = !thisTabShared && Array.isArray(s.waiting) ? s.waiting : [];   // the worker says which tab id is shared
+  // above it: one block per share: handle, folder, site, its sites with Remove, Stop; then "Stop all"
```

## Guards, per tab
| Guard | With several tabs |
|---|---|
| Site list | each command is checked against the list of its own tab's folder; Remove takes effect in all that folder's tabs |
| Browser rules (BX12) | per tab, allow rules tied to tab ids (above) |
| Act checks (BX9), refs | per tab; the ref counter is already shared by all, so tab A's ref is stale on tab B |
| Stop | per tab, and Stop all |
| Idle, lock, host gone | ends every share |
| Debugger bar, badge | shown while any tab is shared; Cancel on the bar ends every share |
| One command at a time | per tab (`s.turn`), as today |

## Acceptance criteria
1. **several_tabs**: a second tab can be shared, with its folder's code, on a listed site. The same tab twice and a sixth
   tab are refused. Handles are never reused, also after a worker restart.
2. **old_host**: a host that does not say `tabs` (BX14) gets today's behaviour: one share. A command with no `tab` works
   when its folder has exactly one share.
3. **folder_isolation**: `tabs` lists only the caller's folder and hub: handle, site and title. A tab off its list shows
   its handle and `paused` only. Another folder's handle and an unknown one get the same answer, and nothing is sent to
   Chrome.
4. **tab_and_site**: with two or more tabs, a command with no `tab` is refused. An act whose `site` is not the named tab's
   current origin is refused before any input.
5. **rules_per_tab**: folder A's allowed site does not open in folder B's tab. A new tab during two folders' act windows
   opens only a site on both lists. A tab opened by any shared tab is closed.
6. **rules_follow**: a share ending removes its rules only; Remove of a site updates every tab of that folder; if the
   rules can't be written, the affected shares end.
7. **endings**: Stop, a closed tab and a folder's session ending end only the shares they name. Stop all, idle, lock,
   Cancel on the bar and the host disconnecting end all. Each ended share posts `stopped` with its `tab`, and its pending
   commands are answered.
8. **events_apart**: a navigation or dialog in tab A changes nothing for tab B's refs or commands.
9. **popup**: lists every share (handle, folder, site, Stop) and Stop all; offers Share only on a tab not shared.
10. **real_chrome**: in real Chrome with two shared tabs, a snapshot, a screenshot and a click work on the tab that is in
    the background, the bar is shown, and each tab's rules hold. Part of the verification command.

## Unverified, settle first
- That Chrome renders a screenshot and takes `Input.dispatchMouseEvent` on a background tab through `chrome.debugger`.
  AC10's test is the first task; if it fails, come back to the owner (bringing the tab to front is a new CDP method).
- That Cancel on the bar detaches every tab with reason `canceled_by_user`. The design ends all shares on that reason
  whatever Chrome does.

## Out of scope
The agent opening, closing or sharing tabs; frames; a new permission (none is needed by this design).

Verification: `bash tests/run.sh`. After: BX12 (extension PR #8, merged), BX7.
