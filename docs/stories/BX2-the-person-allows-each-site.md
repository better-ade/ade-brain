# BX2: the person allows each site

Status: **Approved** (owner picked C on the picker, 2026-12-19: "let's build a chrome extension please", "pick C"; then "yes please" to building BX1 to BX8 in order, one at a time). Not built.
Revised 2026-12-19 after the review (findings A7, E1, E2, E3, V2); the owner sees the diff before the build.
Fix round 2026-12-19 (build review F1-F5): commands in a share run one at a time and the page is checked again after
each; `Page.navigateToHistoryEntry` is list-checked; the guard also requires the main frame's committed URL (from
`Page.getFrameTree`, added to the allowlist) on the list, because a pending back or forward shows in the history first.
Risk: **high** (access: which sites an agent may read and act on, in the person's signed-in browser).
Verification: `bash tests/run.sh`.
After: BX1.

## Today
After BX1 the extension can share a tab, but any site in it is open to the agent.

## The change
Each folder of each hub has its own list of **origins** (scheme, host, port), kept in the extension's `chrome.storage.local`
under the key `<hub id>|<folder>`. The hub id is the one the host sends with each waiting folder (a short hash of the hub's
real path, BX3). The popup shows the hub's name next to the folder, so the person sees which hub a list belongs to.
- The popup shows the shared tab's origin and **Allow <origin> for <folder>**. It lists the folder's sites, each with Remove.
- **Share needs an allowed origin.** If the tab's origin isn't on the folder's list, the popup offers Allow, then Share. At
  that moment the popup reads the origin of the tab the person clicked from (`activeTab`, granted by the click).
- Every command is checked at the moment it runs against the tab's **current** origin. The guard reads it from the page
  itself with `Page.getNavigationHistory` (the entry at `currentIndex`), never from `tab.url`: without the `tabs`
  permission (BX1 forbids it) Chrome gives no `url` once `activeTab` has lapsed, so every command would be refused.
  Off the list, it answers: `site not allowed: "<origin>"; add it from the ADE Browser button` (the origin JSON-quoted,
  because the page controls it).
- A command that arrives with no share (after Stop) answers "stopped by the person" with no Chrome call. A command whose tab
  has gone answers "tab closed" and ends the share.
- **Navigate checks its target** before any CDP call.
- If the tab ends up off the list by itself (a redirect, a link), the share **pauses**: reads and acts are refused until the
  tab is back on an allowed site. The person can Stop.
- Only `http` and `https` can be allowed. `chrome:`, `file:`, `data:`, `about:`, `view-source:` and `chrome-extension:` never can.
- Only the extension's own popup changes the list. Messages from the host, from a page or from another extension can't.

### Source and change
New file and one change, as added lines.
```diff
+++ extension/sites.js
+export function originOf(url) {            // "https://a.test:8443/x" -> "https://a.test:8443"; null for any scheme but http(s)
+  let u; try { u = new URL(url); } catch { return null; }
+  return u.protocol === "https:" || u.protocol === "http:" ? u.origin : null;
+}
+export function createSites(storage) {      // { allowed(hub, folder, origin), add(hub, folder, origin), remove(hub, folder, origin), list(hub, folder) }
+  ...
+}
+++ extension/background.js (the guard that BX5 and BX6 commands go through)
+  async function guard() {
+    if (shared?.tabId == null) throw new Error("stopped by the person");
+    let h; try { h = await cdp("Page.getNavigationHistory"); } catch { await stop("tab closed"); throw new Error("tab closed"); }
+    const o = originOf(h.entries[h.currentIndex].url);
+    if (!o || !(await sites.allowed(shared.hub, shared.folder, o))) throw new Error("site not allowed: " + JSON.stringify(o ?? "this page") + "; add it from the ADE Browser button");
+  }
+  chrome.runtime.onMessage.addListener((m, sender) => {
+    if (sender.id !== chrome.runtime.id || sender.url !== chrome.runtime.getURL("popup.html")) return;   // only our popup
+    if (m.type === "allow") sites.add(m.hub, m.folder, m.origin);
+  });
```

## Why these limits
- **Exact origins, no wildcards.** `https://a.test` is not `https://sub.a.test` or `http://a.test`. A wildcard would be a
  larger yes than the person meant.
- **Checked when the command runs.** The tab can move between a snapshot and a click.
- **From the page's own history, not `tab.url`.** The extension has no `tabs` or host permission on purpose. The history
  entry is the committed address, and `Page.getNavigationHistory` is already on the allowlist.
- **Keyed by hub and folder.** Two hubs can both have `projects/acme` (a second client's hub, a linked hub, a test hub).
  One name per machine for the host means the last hub installed is the one the extension talks to (BX4); its lists must
  not inherit the first hub's sites, and with them the sign-ins.
- **Pause, not close.** A redirect is not the person's choice, but the GET has already been sent. The extension stops
  reading the page, and says so. A click that would leave the list is refused before it is sent (BX9); a navigate asks (V9a, BX7).
- **Only the popup edits the list.** An agent that could add a site would make the list worth nothing.

## Acceptance criteria (better-ade/ade-browser-extension `tests/run.sh`)
1. **site_added_only_from_popup**: Given an "allow" message from the host port, a page, or another sender id or url, then
   the list is unchanged. From the popup page it is added.
2. **share_needs_allowed_origin**: Given a tab on an origin not on the folder's list, then share is refused and nothing
   attaches. After Allow it works.
3. **command_refused_off_list**: Given the page's current origin (from the navigation history) is off the list, then every
   command answers "site not allowed" with the origin quoted, and no CDP call but the history read is made.
4. **navigate_target_checked**: Given a navigate to an off-list URL, then it is refused with no `Page.navigate`. Given
   `javascript:`, `data:`, `file:` and `chrome:` URLs, even after "adding" them, then they are refused. The one CDP door
   checks this too: `checkCdp` refuses `Page.navigate` unless `new URL(params.url).protocol` is `http:` or `https:`, so a
   command that skips the navigate check still can't run a `javascript:` URL (BX1 review).
5. **redirect_pauses**: Given a main-frame navigation lands off the list, then reads and acts are refused until the tab
   returns to an allowed origin, and the popup says "paused".
6. **remove_takes_effect_now**: Given a site removed while shared, then the next command is refused.
7. **lists_are_per_hub_and_folder**: A site allowed for one folder is not allowed for another. The same folder name under
   another hub id starts with an empty list, and the popup shows each hub's name.
8. **origin_exact**: `https://a.test` does not allow `http://a.test`, `https://a.test:8443`, `https://sub.a.test`,
   `https://a.test.evil.test`, or `https://a.test@evil.test` (whose host is `evil.test`).
9. **guard_needs_no_tabs_permission**: Given a fake `chrome.tabs.get` that returns no `url` or `title` (as Chrome does
   without the `tabs` permission or a host permission), then the guard still allows a command on a listed origin and
   refuses one on an off-list origin, and it never calls `chrome.tabs.get`. The fake manifest has only BX1's five permissions.
10. **guard_errors_are_plain**: Given a command after Stop (no share), then it answers "stopped by the person" and makes no
    Chrome or CDP call. Given the tab is gone when the guard runs, then it answers "tab closed" and the share has ended.
    Neither answer is a raw Chrome error.

## Not in this story
Wildcards. Subframes on other origins (the agent reads and acts in the main frame only, BX5 and BX9). Import and export of
lists. Blocking a request before it is sent (`Fetch`).

## Verification record
2026-12-19, reviewer, fix round 90ce56a (better-ade/ade-browser-extension PR #2), `bash tests/run.sh`, exit 0:
```
ok    extension tests (20 top-level)
ok    gitleaks
ok
```
CI on PR #2: `ci / verify` pass, `ci-linux / verify` pass.
Review (high: one adversarial pass): **Not Done.** F1-F5, S1-S3, N1, N3 fixed, and a named test fails for each one when
it is reverted. Still open, material: the after-check does not run when a command throws. A command that reads, then
throws an error that holds what it read, sends that content to the agent while the page sits off the list. Tests that
still pass with the code broken (minor): taking out `await calls` in `runCommand`, the share check after the turn in
`cdp`, and "the newest read wins" in `pageEntry`. After one fix round this goes to the owner.

2026-12-19, reviewer, fix round 2 6042cfd (the owner approved it, limited to the finding above and the three test gaps),
`bash tests/run.sh`, exit 0:
```
ok    extension tests (20 top-level)
ok    gitleaks
ok
```
CI on PR #2 at 6042cfd: `ci / verify` pass, `ci-linux / verify` pass.
**Done.** A command that throws after a read now answers "the page changed while the command ran; try again" when the
page moved, so what it read stays out of the error. Tests fail when the fix is reverted, when the check is skipped on an
error, when the flag holds the error itself (a throw of undefined), when the error is swallowed, and when each of the
three guarded lines is taken out. The first round's mutants are all still caught. Follow-ups, none blocking: compare
`frame.loaderId` (a reload in place, BX9); a timeout for a Chrome call that never answers (BX5); the popup's Paused
during a pending back or forward; pushState gives a new entry id ("try again" on busy single-page apps); BX5 must not
send `Page.getFrameTree` output to the agent.
