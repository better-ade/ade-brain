# BX3: the native host and the socket

Status: **Approved** (owner picked C on the picker, 2026-12-19: "let's build a chrome extension please", "pick C"; then "yes please" to building BX1 to BX8 in order, one at a time). Not built.
Revised 2026-12-19 after the review (findings A2, A12, E4, E5, E7, E8, E9, E10, E11, E19, V3); the owner sees the diff before the build.
Risk: **high** (a local channel from the browser to the agent; it must serve this user only).
Verification: `bash tests/run.sh`.
After: BX1.

## Today
Nothing connects the browser to the hub. The hub has TCP helpers in `bin/browser` (`port_free`, `listening`) and no Unix
socket code and no native messaging code.

## The change
`bin/browser-host` is what Chrome starts when the extension calls `chrome.runtime.connectNative('dev.ade.browser')`. An
open native port also keeps the MV3 service worker alive.
- **To Chrome:** 4-byte length (native byte order) plus JSON, on stdout, nothing else. At most 1 MB per message.
  **From Chrome:** the same, up to 64 MiB, so a screenshot fits. Logs go to stderr. A frame that isn't valid JSON is logged
  to stderr and skipped; the host stays up. A frame over 64 MiB is read and dropped in chunks, every command in flight
  answers "the browser sent too much", and the host stays up (the extension caps what it sends, BX5, so this is a backstop).
- **Origin.** Chrome passes `chrome-extension://<id>/` as the first argument. The host exits unless the id is one in `bin/browser-extension-ids`. This
  story adds that file: comment lines, then one id per line (32 letters a-p); today the id in
  `.ade/context/browser-extension.md`. The extension's key is in its own repo, so the hub pins the id, not the key.
- **The socket.** The host listens on a Unix socket in a 0700 directory owned by the user. The path comes from the user id
  alone and ignores `XDG_RUNTIME_DIR` and `TMPDIR`, because a browser started from the Dock or desktop and a shell
  see different ones. One function, `sock_dir()`, tries `/tmp/ade-<uid>` and then `~/.ade-run`, and takes the first that
  passes: a real folder (not a link), mode 0700, owned by the user, made 0700 when missing. The host says which it used
  (stderr). The MCP server (BX5) calls the same function. The socket path stays under 100 bytes (macOS stops at 104) and
  the socket is 0600. Tests only: `ADE_BROWSER_SOCK_DIR` names the folder, and counts only with `AGENT_PLATFORM_TEST=1`
  (the hub's own rule for test overrides, `bin/lib.sh:778-781`), so a test never reaches the person's live host.
- **Only this user.** Each connection's peer uid is read (`SO_PEERCRED` on Linux, `LOCAL_PEERCRED` on macOS) and a peer of
  another user is closed at once.
- **One browser at a time.** The host takes an exclusive `flock` on `browser.lock` in that folder and holds it for its
  life. A second host that can't get the lock, or finds a live socket, tells its extension "another browser is already
  connected" and exits. With the lock held, a socket nobody answers is stale and is replaced.
- **MCP servers register:** `{"type":"register","folder":F,"hub":H,"browser":B,"code":C}`. The host refuses a folder that
  isn't `projects/<x>` or `ops/<x>` **and has an `ACCESS.md` in the hub** (as `folder()` does in `bin/browser:26`), a hub
  root other than its own, a second server for a folder that already has one, and a browser that isn't `chrome` or `brave`.
  The code is the server's own random short code (BX5).
- **A share belongs to the server that asked.** The host tells the extension which servers are waiting (`waiting`: folder,
  hub id, hub name, code), and only those whose `browser` is the browser that said `hello` (BX1). The hub id is the first 12
  hex digits of the sha256 of the hub's real path; the hub name is its folder name. When the extension reports `shared`
  with a code that isn't the registered one, or for a folder whose browser isn't this one, the host refuses it and says
  so to both sides. When the server's connection closes, the host sends the extension `closed` for that folder, and the
  share ends (BX1).
- The host routes commands from a server to the extension and replies back. **It gives each command its own id** and keeps
  a map to (connection, the server's id); a reply for an id it doesn't know (late, or repeated) is dropped. It forwards
  `stopped`, and answers a command after 30 s of silence with "the browser did not answer".
- A folder with no shared tab gets: "open Chrome or Brave and share a tab with <folder> from the ADE Browser button; the
  code it shows must be <code>". The code is fixed text from the server; nothing in the message comes from a page.
- The host finds the hub root from its own path (`realpath` of the script, up one folder).
- When Chrome closes stdin, the host exits and removes its socket.

### Source and change
New files, as added lines (a sketch).
```diff
+++ bin/browser-host
+#!/bin/sh
+# Chrome starts this with a bare environment (story BX3): set a PATH, then run the python host
+PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"; export PATH
+exec python3 "$(dirname "$0")/browser_host.py" "$@"
+++ bin/browser_host.py
+#!/usr/bin/env python3
+"""Native messaging host for the ADE Browser extension (story BX3). stdout carries frames only."""
+import fcntl, hashlib, json, os, socket, struct, sys
+MAX_TO_CHROME, MAX_FROM_CHROME = 1024 * 1024, 64 * 1024 * 1024
+def read_frame(f):            # None at end of input; {"type": "bad"} for a frame that is not JSON; {"type": "toolarge"} for an over-limit one
+    h = f.read(4)
+    if len(h) < 4: return None
+    n = struct.unpack("=I", h)[0]
+    if n > MAX_FROM_CHROME:
+        while n > 0: n -= len(f.read(min(n, 1 << 20)) or b"\0" * n)   # drop it, in chunks
+        return {"type": "toolarge"}
+    b = f.read(n)
+    try: return json.loads(b)
+    except ValueError: print("browser-host: bad frame", file=sys.stderr); return {"type": "bad"}
+def write_frame(f, obj):
+    b = json.dumps(obj).encode()
+    if len(b) > MAX_TO_CHROME: raise ValueError("a message over 1 MB")
+    f.write(struct.pack("=I", len(b)) + b); f.flush()
+def sock_dir():               # /tmp/ade-<uid>, else ~/.ade-run: 0700, ours, not a link; tests only: ADE_BROWSER_SOCK_DIR with AGENT_PLATFORM_TEST=1
+    ...
+def peer_uid(conn):           # SO_PEERCRED (Linux: pid, uid, gid), LOCAL_PEERCRED (macOS: xucred, level 0 option 1)
+    ...
+def hub_id(root):             # first 12 hex digits of sha256(realpath(root))
+    return hashlib.sha256(os.path.realpath(root).encode()).hexdigest()[:12]
+def extension_ids(hub):       # the ids in bin/browser-extension-ids; a malformed line is an error, never skipped
+    ...
+++ .ade/context/browser-extension.md (the host section)
```

## Why these limits
- **A Unix socket in a 0700 folder, not a TCP port.** Any local user or web page can try a port. A folder only this user can
  enter needs no token against other users. It does not stop this user's own processes, including an agent's Bash; that is
  what the bound share, the code and BX10's asks are for. The peer check is a second guard in case the folder is wrong.
- **A path from the uid, with a fallback.** The path can't depend on environment variables that differ between the browser's
  launch and a shell. `/tmp/ade-<uid>` is short enough for macOS. If another user made that folder first, the host uses
  one under the user's home and says so, instead of being down on a shared server.
- **A lock, not only a stale check.** Two hosts that start together (Chrome and Brave) would both call the socket stale and
  unlink each other's. The lock settles it.
- **Host-assigned ids.** Two servers can reuse one id; a late reply must not reach another folder's agent.
- **One server per folder and one hub per host.** The name `dev.ade.browser` is one per machine (BX4), so the host checks
  that the hub asking is the hub it belongs to.
- **stdout is frames only.** One stray `print` would corrupt the stream and drop the connection. A bad frame must not take
  every folder's browser down with it.

## Acceptance criteria (`tests/test_browser_host.sh`; python3 drives the host with fake stdin and a socket client)
1. **frames_round_trip**: A frame split across reads, and two frames in one read, both parse. What the host writes is
   length-prefixed JSON. With bad JSON on stdin, the host logs to stderr, keeps running and answers the next good frame,
   and stdout still holds only valid frames.
2. **size_limits**: A 10 MiB frame from Chrome is routed. A frame over the limit (the test lowers it with the host's
   `--max-from-chrome`) is dropped, the commands in flight answer "the browser sent too much", and the host keeps running.
   A reply the host would send to Chrome over 1 MB is refused: the sender gets an error and stdout gets nothing.
3. **origin_checked**: With a wrong or missing origin argument, the host exits 1 and makes no socket.
4. **socket_dir_safe**: Given a folder with mode 0755, one that is a link, or one not owned by the user (the test sets the
   host's uid function), then `sock_dir()` skips it and takes the next candidate, and with none left the host refuses to
   start. The socket is 0600 and its path is under 100 bytes. The path is the same whatever `XDG_RUNTIME_DIR` (unset,
   short, or 120 bytes) and `TMPDIR` hold. With `/tmp/ade-<uid>` unusable, the socket is under `~/.ade-run`. Without
   `AGENT_PLATFORM_TEST=1`, `ADE_BROWSER_SOCK_DIR` is ignored.
5. **register_checks**: A folder name that isn't `projects/<x>` or `ops/<x>`, one with no `ACCESS.md` in the hub, a hub root
   that isn't the host's own (the error names it), a browser that isn't `chrome` or `brave`, and a second server for a
   folder in use are refused. The folder frees when its server disconnects.
6. **routing_and_unshared_message**: A command for a folder with no shared tab answers the "open Chrome or Brave and share
   a tab with <folder>..." line with the folder's code. With a shared tab, a command reaches the extension under the host's
   own id, and its reply returns to the right server under that server's id. Two servers that use the same id each get
   their own reply, and a reply for an unknown id is dropped. A `stopped` event reaches the server as "stopped by the
   person". Silence for 30 s (the test shortens it) answers "the browser did not answer".
7. **one_browser_at_a_time**: Given a live socket, or a held `browser.lock`, a second host exits 1 and tells its extension.
   Given a stale socket file and a free lock, it starts and replaces it. Two hosts started together leave exactly one
   socket, and it belongs to the one that holds the lock.
8. **exit_cleans_up**: When stdin closes, the host exits 0 and the socket file is gone.
9. **share_bound_to_its_server**: A peer of another uid is closed (the test sets the peer uid function). When a server's
   connection closes, the extension gets `closed` for its folder, and a command from a new connection for that folder is
   answered with the "share a tab" line until the person shares again.
10. **browser_and_code_must_match**: A server that registered with `brave` is not in `waiting` for a `hello` of `chrome`,
    and a `shared` for it is refused with an error to the extension and the server. A `shared` with a code other than the
    registered one is refused the same way.

## Not in this story
The host manifest and its install (BX4). The MCP server (BX5). Windows named pipes. Ask rules for the socket and the files (BX10).

## Verification record
None yet.
