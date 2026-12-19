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
Run by the reviewer (a subagent that did not build it), on 752ed06 in the story's worktree, with a clean tree. Verdict:
**Ready.** There were two full runs. The first was red: `FAIL  test_update.sh (timed out after 600s)`, 74 ok, exit 1,
ending 2026-12-19 23:27 (UTC+8). The Mac's load average was about 35 from other work at the time. The diff touches neither
`tests/test_update.sh` nor `bin/update`, and that test passed on both CI jobs and in the second run, which was green:
```
bash tests/run.sh   # 2026-12-19 23:29:19 to 2026-12-20 00:38:55 (UTC+8): exit 0, 75 ok, 0 FAIL, 4176 s
...
ok    test_browser_host.sh
ok    test_browser.sh
...
ok    test_timeout.sh
ok    test_update.sh
ok    test_work.sh
ok    e2e_adopt.sh
ok    e2e_keys_link.sh
ok    e2e_keys.sh
ok    e2e_share.sh
EXIT=0
SECONDS=4176
```
- **CI** (PR #173, run 50496335471, head 752ed06, conclusion success): `ci / verify  pass  52m49s`,
  `ci-linux / verify  pass  32m18s`. No line was cancelled or skipped.
- **Where it ran:** macOS (Darwin 25.6), bash 5.3 first on the `PATH`. Linux: CI, plus a throwaway container (below).
- **Tests**, in `tests/test_browser_host.sh`, all ten called by its `ALL` list. 53 breaks were made on a scratch copy of
  752ed06, never in the worktree. 36 made the file fail. Each criterion's guard broke it:

| Criterion | Test | Breaks that fail it |
|---|---|---|
| 1 | `frames_round_trip` | a stray `print` to stdout; NaN allowed in JSON |
| 2 | `size_limits` | no limit on Chrome's frames; a too-large frame not failing the commands in flight; no 1 MB check on a command to Chrome |
| 3 | `origin_checked` | the origin's trailing `/` optional; a bad line in `bin/browser-extension-ids` skipped |
| 4 | `socket_dir_safe` | mode not checked; `stat` for `lstat`; path length not checked; `TMPDIR` used; the override honoured without the flag; socket 0666 |
| 5 | `register_checks` | no hub check; no `ACCESS.md` check; any folder name; a second server for a folder; no code check; a second register on one connection |
| 6 | `routing_and_unshared_message` | the server's own id sent to Chrome; a reply not removed after use; no answer timeout; a server that does not read kept open |
| 7 | `one_browser_at_a_time` | the lock ignored; no live-socket check; a stale socket treated as live |
| 8 | `exit_cleans_up` | socket not removed at exit; no SIGTERM handler |
| 9 | `share_bound_to_its_server` | no peer uid check; no `closed` on disconnect; the share not bound to its connection |
| 10 | `browser_and_code_must_match` | no code check; no browser check; a refusal with no `closed` or no error to the server; `waiting` not filtered by browser |

- **The 17 that survived** guard more than the criteria ask. One is equivalent (dropping the link check, since `lstat`
  plus `S_ISDIR` still skips a link). The share binding has two guards, and only removing both fails the file. The
  reviewer ran probes against the real host for each of the others, and the host behaved as the contract says.
- **Review** (high risk): a thorough pass and one adversarial pass, with no material finding. Probes, run against the real
  host: a server frame over 4 MiB, or a 0xFFFFFFFF header, closes only that connection, and the extension gets `closed`.
  A 65 MiB frame from Chrome is dropped and the commands in flight are answered. A 60 MiB reply is routed in 0.4 s while
  another server's commands keep flowing. With the host's fd limit at 64 and 149 connections, it stays up, answers
  `hello` in 0.2 s and recovers. With stdout gone, it exits 0 and removes its socket. At exit, a socket that replaced its
  own is left alone. A second `hello`, a duplicate id, a peer with no credentials, an error that is not a string and an
  unknown reason are each handled. Test options are ignored without `AGENT_PLATFORM_TEST=1`, and no real run sets it.
  Cross-user, in throwaway container `bx3-review-probe` (ubuntu:24.04, `--rm`, removed after): another user cannot connect
  (EACCES). A squatted open `/tmp/ade-<uid>` is refused, so the host falls back to `~/.ade-run`. A squatted link is
  skipped, with nothing written into it. A peer of another uid that reaches the socket is closed, and the lock cannot be
  opened by another user. The refusal text to the extension holds no paths. The template is clean: no names, hosts,
  accounts or secrets in the diff. The change stays within the story.
- **Not tested:** a live Chrome or Brave (BX8), and Snap's private `/tmp` (BX4).

## Open points (2026-12-20, from the review; none blocking, none fixed here)
1. **`stopped` can reach the wrong server.** `bin/browser_host.py:413` falls back to `self.servers.get(folder)`. The BX1
   extension sends `stopped` after any `closed`, so after a refused share the server also gets "the share ended (the
   agent's session ended)". If server A shares, disconnects and B registers the same folder, B gets a `stopped` for a share
   it never had. Fix: send `stopped` only to `self.shares.pop(folder, None)`.
2. **Guards with no test** (probes confirmed each one): the close on a server frame over `MAX_FROM_SERVER` (483-485), the
   test options gated by the flag (577-582), a peer with no credentials (457-463), a second `hello`, a duplicate id, a
   share for another hub, leaving a socket that replaced its own at exit, the lock's `O_NOFOLLOW`, home taken from the
   account rather than `HOME`, the 1 MiB limit on frames to the browser, an unknown `reason`, an error that is not a string.
3. **The person never sees why a share was refused.** The extension ignores `{"type":"error"}` (background.js `onHost`),
   so "another browser" or a code mismatch shows only as "the share ended (the agent's session ended)".
4. **The test kit is slow on big frames.** `tests/browser_host_kit.py` `Srv._fill` appends to `bytes`. A 60 MiB reply
   takes 55 s there, and 0.4 s with a `bytearray`.
5. **`~/.ade-run` is checked and then used by its path.** That is safe unless the home folder is writable by others.
   macOS ACLs are not checked (the peer check backs this up). BX5's MCP server should check the host's peer uid too.
6. **`test_update.sh` can pass its 600 s limit on a loaded Mac** (the first run above).
