# The ADE Browser extension and its native host (contract, story BX1; epic BX)

The extension lives in its own public repo, better-ade/ade-browser-extension (moved 2026-12-19); every `extension/...`
path below is in that repo. `extension/` is a Manifest V3 extension named "ADE Browser", loaded unpacked. The person shares one tab from its popup;
an agent then names commands the extension knows, never raw CDP. Later stories add to this file: the site list and its
storage key (BX2), the host and socket (BX3), the commands (BX5, BX6).

## Identity
- Extension id `mmhmbhbnfikpmdokbgodjaifppfhaneg`, fixed by the public `key` in `extension/manifest.json` (an RSA-2048
  SubjectPublicKeyInfo, base64). The private key was made in memory and never written; unpacked loading needs none.
  The extension repo's `.gitleaks.toml` allows that one shape of public key for gitleaks' generic rule only. The hub
  holds no key: it pins the id in `bin/browser-extension-ids` (BX3), and CI pins the extension's commit (BX8).
- Native host name `dev.ade.browser` (`HOST` in `extension/background.js`); the service worker connects with
  `chrome.runtime.connectNative` when it starts. Messages are JSON objects, one per native-messaging frame.
- Permissions: exactly `debugger`, `storage`, `nativeMessaging`, `activeTab`, `idle`. No host permissions, content
  scripts, `externally_connectable`, `update_url` or web-accessible resources.

## Extension to host
- `{"type":"hello","browser":"chrome"|"brave"}` first, on connect. `brave` when `navigator.userAgentData.brands` names
  Brave (or `navigator.brave` is there); Chrome and Chromium are `chrome`.
- `{"type":"shared","folder","hub","origin","code"}` after the person shared a tab and the CDP session is attached.
  `origin` is the tab's origin (since BX2 always an allowed one, never `null`). `code` is the one the host listed.
- `{"type":"stopped","folder","hub","reason"}` when a share that was announced ends. Reasons: `person` (Stop),
  `tab closed` (the tab closed, or Chrome closed the target), `browser` (Chrome detached the session, as when the person
  cancels Chrome's bar), `the agent's session ended` (`closed` for that folder, or the host disconnected), `idle`
  (`chrome.idle` says idle or locked; detection interval 300 s, `IDLE_SECONDS`).
- Replies `{"id","ok":true,"result"}` or `{"id","ok":false,"error"}`, one per command `id`.

## Host to extension
- `{"type":"waiting","entries":[{"folder","hub","hubName","code"}]}`: the folders whose MCP server waits for a tab. It
  replaces the previous list. Entries whose `folder`, `hub` or `code` is not a non-empty string (at most 512
  characters) are dropped; at most 64 are kept. `hub` is the hub id (BX3: the first 12 hex digits of sha256 of the hub's
  real path).
- `{"type":"closed","folder","hub"}`: that folder's server went away. It ends a share of that folder in that hub; when
  `hub` is left out, a share of that folder in any hub ends.
- Commands `{"id","folder","hub","cmd","args"}` (no `type`; `id` a number or a string). Checked in this order:
  no share: `"no tab is shared"` before any share, `"stopped by the person"` after Stop, `"the share ended (<reason>)"`
  after any other end; the share still connecting: `"the tab is not shared yet"`; another folder or hub: `"the shared tab
  is another folder's"`; a name not in the command table: `"unknown command: \"<name>\""`; an id already running: refused.
  A command bound to a share that ends is answered at once with that share's text, after the detach; its late result is
  dropped. BX1 ships an empty command table.

## Popup to service worker
`chrome.runtime.sendMessage`, accepted only when `sender.id` is the extension's, `sender.url` is exactly
`chrome-extension://<id>/popup.html` and there is no `sender.tab`:
- `{"type":"state"}` answers `{"shared":{"folder","hub","hubName","code"}|null,"waiting":[...],"ended"}`.
- `{"type":"share","tabId","folder","hub","code"}` answers `{"ok":true}` or `{"ok":false,"error"}`. Refused when a share
  is live or connecting, when `tabId` is not an integer, or when the code is not the one the host listed for that
  folder and hub. Only the popup starts a share.
- `{"type":"stop"}` answers `{"ok":true,"stopped":true|false}`.

## CDP
- Every CDP call goes through `cdp` in `extension/background.js`, the only `chrome.debugger.sendCommand` in
  `extension/`, which calls `checkCdp` (`extension/cdp-policy.js`) first and runs only for the share the command belongs
  to. `ALLOWED` is a frozen list of 15 methods (BX2 added the read-only `Page.getFrameTree`); `Runtime.callFunctionOn` needs a `functionDeclaration` that is one of
  `FIXED_FUNCTIONS` (frozen, empty in BX1). Refusals read `not allowed: <method>`.
- `chrome.debugger.attach({tabId}, "1.3")` happens only in `share`. The toolbar badge reads `ADE` while a tab is shared
  and is empty otherwise.

## Storage
Only the site list (BX2, below) is stored.

## Site list (story BX2)
- `chrome.storage.local`, key `<hub id>|<folder>`, value a list of exact origins (`URL.origin` of an http or https URL,
  no `*`). No list for a hub id holding `|`. An empty list leaves no key. `extension/sites.js`: `originOf`, `createSites`.
- Popup to service worker, popup only: `{"type":"allow","hub","folder","origin"}` (refused when that folder and hub is
  neither waiting nor shared, or when the origin is not exact: `"only http and https sites can be allowed"`) and
  `{"type":"remove","hub","folder","origin"}`; both answer `{"ok":true}` or `{"ok":false,"error"}`. The host can't change
  a list. `state` adds `sites` to each waiting entry and to `shared`, plus `shared.origin` and `shared.paused`. The popup
  shows the hub id where `hubName` is empty.
- `share` is refused, with nothing attached, unless the tab's origin is on the folder's list; the `shared` message
  carries that allowed origin. Once attached, the service worker reads the page's history again, since the tab may have
  moved meanwhile. `state`'s `shared.origin` follows the page (the newest history read): `null` on a page that is not
  http or https, and `shared.paused` is then true.
- Commands run one at a time in a share, in the order they came. One waiting its turn counts as running for the id
  check, and Stop answers it.
- After the id check, before a command runs, the guard reads `Page.getNavigationHistory` (the entry at `currentIndex`,
  which may be a back or forward still loading; never `chrome.tabs.get`), then `Page.getFrameTree` (the main frame's
  committed `url`). Both origins must be on the list. Off the list: `site not allowed: "<origin>"; add it from the ADE
  Browser button` (JSON-quoted; `"this page"` when not http or https). A failed read while shared: the share ends with
  `tab closed` and the command answers `"tab closed"`.
- When the command has run, both are read again: unless the history entry's `id` and origin and the main frame's origin
  are the ones the guard saw, it answers `the page changed while the command ran; try again`. A command's own CDP calls
  also run one after another. After a read or an act, the page is checked the same way before the next call. A
  navigation (`Page.navigate`, `Page.navigateToHistoryEntry`) moves the page by design, so its own answer is never
  refused for that; the next call runs the whole guard on the page it landed on. A call made once the command has
  finished is refused: `the command has finished`.
- `cdp` copies a call's params once, as plain JSON, the moment the call is made (`not allowed: params that are not plain
  data` when they can't be); what the caller changes later never reaches the checks or Chrome.
- `Page.navigate`: `checkCdp` refuses a `url` whose protocol is not `http:` or `https:` (`not allowed: Page.navigate to
  a page that is not http or https`); `cdp` then refuses a target off the list (the text above), checks the share still
  stands, and sends the parsed `href`. The share pauses when `tabs.onUpdated` shows the tab off the list; the host is
  not told.
- `Page.navigateToHistoryEntry`: `entryId` must be an integer naming an entry in the tab's history (`not allowed:
  Page.navigateToHistoryEntry to an entry not in the tab's history`), that entry's origin must be on the list (the text
  above; `"this page"` for an entry Chrome hides), and the share must still stand; only `{"entryId"}` is sent.
- BX2 adds `Page.getFrameTree` (read-only) to `ALLOWED`, which then holds 15 methods.

## Tests
The extension repo's `tests/run.sh` runs `node --test extension/test/*.test.mjs` (node 20 or newer; a missing node
fails it), checks one passing top-level test per acceptance criterion, then scans the history with gitleaks. `extension/package.json` says `"type":"module"`.
