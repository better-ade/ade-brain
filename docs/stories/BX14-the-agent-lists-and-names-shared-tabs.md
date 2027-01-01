# BX14: the agent lists and names the shared tabs, and the store text says several

Status: **Replaced, do not build** (2027-01-01). Goes with BX13; automation mode took the place of both: BX19 (extension)
and BX20 (hub). Kept as a record of the design. It was a draft of 2026-12-24.

Risk: **high**. It decides which signed-in tab an act goes to.

Repos: better-ade/ade-brain (host, MCP server, contract) and better-ade/ade-browser-extension (text, version), one PR
each. Line numbers: ade-brain 9b8e5e9, extension b7af55f.

## Today
The host keeps one share per folder, so the first tab to stop would mark the folder as having none, and a refused share
closes the whole folder.

`bin/browser_host.py:401`, `406`, `420`, `539-543`
```python
            self.shares[folder] = srv
        closed = {"type": "closed", "folder": folder}   # ends the refused share in the extension
        srv = self.shares.pop(folder, None) or self.servers.get(folder)
        if self.shares.get(c.folder) is not c:
            ...
            data = encode({"id": hid, "folder": c.folder, "hub": HUB_ID, "cmd": cmd, "args": args}, MAX_TO_CHROME)
```
```diff
-            self.shares[folder] = srv
+            self.shares.setdefault(folder, set()).add(tab)          # tab: "t<n>", checked against ^t[0-9]{1,9}$
-        closed = {"type": "closed", "folder": folder}
+        closed = {"type": "closed", "folder": folder, "tab": tab}   # ends that tab only
-        srv = self.shares.pop(folder, None) or self.servers.get(folder)
+        self.shares.get(folder, set()).discard(tab)                 # the folder's other tabs stay
-            data = encode({"id": hid, "folder": c.folder, "hub": HUB_ID, "cmd": cmd, "args": args}, MAX_TO_CHROME)
+            data = encode({..., "cmd": cmd, "args": args, **({"tab": tab} if tab else {})}, MAX_TO_CHROME)
```
`send_waiting` (`:383`) adds `"tabs": True` to each entry, so a new extension knows this hub takes more than one.

The MCP server has no way to name a tab.

`bin/browser_mcp.py:461-462`, `470-471`
```python
        self.tools = {"browser_snapshot": self.snapshot, "browser_take_screenshot": self.screenshot,
                      "browser_wait_for": self.wait_for}
        keys = {"click": ("ref",), "type": ("ref", "text", "submit"), "press_key": ("key",),
                "select_option": ("ref", "values"), "navigate": ("url",), "navigate_back": ()}[cmd]
```
```diff
         self.tools = {"browser_snapshot": self.snapshot, "browser_take_screenshot": self.screenshot,
-                      "browser_wait_for": self.wait_for}
+                      "browser_wait_for": self.wait_for, "browser_tabs": self.tabs}   # action "list" only; readOnlyHint true
+        # every read takes an optional "tab"; every act takes "tab" and "site" (the tab's origin, as browser_tabs lists it),
+        # required by the extension once the folder has two tabs, so the permission prompt reads e.g.
+        #   browser_click {"ref": "e41", "tab": "t2", "site": "https://example.com"}
```
The ask rules do not change: each act still asks, and `browser_tabs` only lists, so it does not.

## Store listing and privacy text (extension repo)
No new permission. Upload is the owner's, and the store reviews the new version. Summary must match
`manifest.json`'s `description`.

| Where | Now | New |
|---|---|---|
| `extension/store/listing.md:11`, `manifest.json` description | "read and act in one tab you share" | "read and act in tabs you share" |
| `listing.md:14` | "use one tab in your own Chrome or Brave while you watch" | "use the tabs you share in your own Chrome or Brave" |
| `listing.md:19-24` | "It works only in a tab you share" | keep it; add "You share each tab yourself, at most 5. Your agent can switch between shared tabs; it cannot open one or reach any other." |
| `listing.md:25-27` | badge, Stop, closing the tab | "Stop ends one tab, Stop all ends all. Cancel on the bar, locking the screen and five idle minutes end all." |
| `listing.md:47` single purpose | "only in a tab you share" | "only in tabs you share" (`test/store.test.mjs:376` pins the phrase: update it) |
| `listing.md:53-55` debugger | "the one tab you share ... that tab only" | "each tab you share ... those tabs only" |
| `listing.md:74-77` declarativeNetRequest | "keep the shared tab on the sites"; "A tab that was already open is not held, even one the shared page opened." | "keep each shared tab on the sites allowed for its folder"; "A tab you have not shared that was already open is not held, ..." |
| `listing.md:84-87` data use | "the one tab you share", "The shared tab's address" | "the tabs you share"; "each shared tab's address and title" (the title goes to the hub in the tab list: new) |
| `docs/privacy.md:3`, `:7-16` | "one tab you share", "Only a tab you share" | "tabs you share"; add that the agent is given each shared tab's site and title, only to the folder it is shared with |
| `docs/privacy.md:45-52` | one tab's rules | per tab; "A tab you have not shared ..." |

`manifest.json` version and `VERSION` go to 0.2.0. Privacy wording is the owner's to approve, as in BX12.

## Acceptance criteria
1. **host_shares**: the host keeps each folder's shared tabs; one stopping or refused leaves the others; commands pass
   while at least one stands.
2. **host_forwards**: `waiting` entries say `tabs`; a command carries the server's `tab`; a malformed handle is refused.
3. **tabs_list**: `browser_tabs` lists this folder's tabs, masked and framed as page data. `new`, `close`, `select` and
   any other action are refused with fixed text.
4. **tab_and_site**: reads take `tab`; acts take `tab` and `site`; both are passed on unchanged. An act is still sent once.
5. **old_extension**: with the store's 0.1.0, every tool works as today and `browser_tabs` answers fixed text saying this
   version shares one tab.
6. **asks**: the act tools ask as before; `browser_tabs` is in neither `ask` nor `deny`.
7. **contract**: `.ade/context/browser-extension.md` states the `tabs` command, the `tab` field and the handles; the epic's
   "one tab" lines point here.
8. **store_text**: the extension repo's text says what the table above says, and its store test passes.

Verification: `bash tests/run.sh` in each repo. After: BX13, BX7. Release order: the hub first, then the store upload;
either alone behaves as today.
