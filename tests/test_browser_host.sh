#!/bin/bash
# Story BX3 (contract .ade/context/browser-extension.md, "Native host"): bin/browser-host, the native messaging host the
# ADE Browser extension starts, and the Unix socket ADE's MCP servers reach it on. python3 drives the host with a fake
# Chrome on its stdin and stdout and fake servers on its socket (tests/browser_host_kit.py). Every host here runs on a
# temp socket folder under AGENT_PLATFORM_TEST=1, so a test never reaches the person's live host.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
for f in projects/a projects/b ops/c; do mkdir -p "$f"; echo "# access" > "$f/ACCESS.md"; done
mkdir -p projects/noaccess
# a short base folder: a Unix socket path stops at 104 bytes on macOS, and a Mac's TMPDIR is long
B="$TMPDIR/bh"; mkdir -p "$B"
if [ ${#B} -gt 50 ]; then B="$(command mktemp -d /tmp/bh.XXXXXX)" || fail "no short temp folder"; trap 'rm -rf "$B"' EXIT; fi
export BH_BASE="$B" KIT="$REPO/tests" AGENT_PLATFORM_TEST=1
reset() { local x; for x in "$B"/* "$B"/.[!.]*; do [ -e "$x" ] || [ -L "$x" ] || continue; chmod -R u+rwx "$x" 2>/dev/null; rm -rf "$x"; done
  ( umask 077; mkdir -p "$B/s" ); export ADE_BROWSER_SOCK_DIR="$B/s"; }
kit() { python3 -I - "$@"; }
PRE='import os, sys, time, socket, struct, json; sys.path.insert(0, os.environ["KIT"]); from browser_host_kit import *'

frames_round_trip() {   # AC1
  kit <<PY || fail frames_round_trip
$PRE
h = Host().live()
b = frame(HELLO)
h.write(b[:2]); time.sleep(0.2); h.write(b[2:7]); time.sleep(0.2); h.write(b[7:])   # one frame over three reads
assert h.recv() == {"type": "waiting", "entries": []}
h.write(frame(HELLO) + frame(HELLO))                                                 # two frames in one read
assert h.recv()["type"] == "waiting" and h.recv()["type"] == "waiting"
for bad in (b"{bad", b'{"type":"hello","browser":"chrome","x":NaN}', b'{"type":"hello","browser":"chrome","x":1e999}', b"[1,2]",
            b"\xff\xfe", b"[" * 100000 + b"]" * 100000):
    h.write(raw_frame(bad)); h.send(HELLO)                                          # skipped; the next good one answered
    assert h.recv()["type"] == "waiting", bad[:20]
assert h.alive(), "the host died on a bad frame"
assert "bad frame" in h.stderr(), h.stderr()
assert h.close() == 0
assert h.bad is None, h.bad                                                         # stdout held only valid frames
assert all(isinstance(f, dict) for f in h.frames) and len(h.frames) == 9, h.frames
PY
}

size_limits() {   # AC2
  kit <<PY || fail size_limits
$PRE
sys.path.insert(0, BIN); import browser_host as bh
assert bh.MAX_TO_CHROME == 1024 * 1024 and bh.MAX_FROM_CHROME == 64 * 1024 * 1024, "the default limits"
h = Host().live(); h.hello()
s = Srv(); assert s.register("projects/a")["type"] == "registered"
h.shared("projects/a", "abcd")
s.cmd(1); c = h.next("cmd")
big = "x" * (10 * 1024 * 1024)
h.send({"id": c["id"], "ok": True, "result": big})                                   # a 10 MiB frame from Chrome is routed
assert s.recv(30) == {"id": 1, "ok": True, "result": big}
s.cmd(2, "type", {"text": "y" * (1024 * 1024)})                                      # over 1 MB toward Chrome: refused
r = s.recv(); assert r["id"] == 2 and r["ok"] is False and "1 MB" in r["error"], r
h.quiet(0.7, allow_waiting=False)                                                    # stdout got nothing
s.cmd(3); c = h.next("cmd"); h.send({"id": c["id"], "ok": True, "result": 3}); assert s.recv()["result"] == 3
assert h.close() == 0 and h.bad is None, h.bad
# over the limit from Chrome (lowered): dropped in chunks, the commands in flight answer, the host stays up
h = Host("--max-from-chrome", "1000").live(); h.hello()
sa = Srv(); sa.register("projects/a"); sb = Srv(); sb.register("projects/b", code="efgh")
h.shared("projects/a", "abcd"); h.shared("projects/b", "efgh")
sa.cmd(1); sb.cmd(1); h.next("cmd"); h.next("cmd")
over = raw_frame(b'{"pad":"' + b"z" * 5000 + b'"}')
h.write(over[:3000]); time.sleep(0.2); h.write(over[3000:] + frame(HELLO))           # the rest, then a good frame
for s in (sa, sb):
    r = s.recv(); assert r == {"id": 1, "ok": False, "error": "the browser sent too much"}, r
assert h.next("waiting")["type"] == "waiting"                                        # the frame after it still parsed
sa.cmd(2); c = h.next("cmd"); h.send({"id": c["id"], "ok": True, "result": "still up"}); assert sa.recv()["result"] == "still up"
assert h.close() == 0 and h.bad is None
# in the host: answering every command when one server is gone mid-way drops it, and the loop goes on
import selectors
host = bh.Host(None); a, b = socket.socketpair(); a.setblocking(False)
c = bh.Conn(a); host.sel.register(a, selectors.EVENT_READ, c)
host.pending = {1: (c, 1, 1e18), 2: (c, 2, 1e18)}; c.ids = {1: 1, 2: 2}
b.close(); host.fail_all(bh.TOO_MUCH)
assert host.pending == {} and c.closed
# one reply larger than the backlog cap is queued for a server that reads; a server already behind is closed
bh.MAX_SERVER_BACKLOG = 1000
a, b = socket.socketpair(); a.setblocking(False); c = bh.Conn(a); host.sel.register(a, selectors.EVENT_READ, c)
host.send(c, {"id": 1, "ok": True, "result": "r" * (1 << 20)})
assert not c.closed and c.size > 1000, "one large reply closed a server that reads"
host.send(c, {"id": 2, "ok": True, "result": 2}); assert c.closed, "a server that does not read stays open"
PY
}

origin_checked() {   # AC3
  kit <<PY || fail origin_checked
$PRE
for o in (None, "", "chrome-extension://" + "a" * 32 + "/", "chrome-extension://" + ID, "chrome-extension://" + ID + "/x",
          "https://site.test/", ID, "chrome-extension://" + ID.upper() + "/"):
    h = Host(origin=o)
    assert h.wait_exit() == 1, o
    assert not os.path.exists(sock_path()), "a socket for origin %r" % o
    assert h.q.get(timeout=5) is None and not h.frames, "it told an unknown caller something"
# the ids file: comment lines, then one id per line; a malformed line is an error, never skipped
f = os.path.join(BIN, "browser-extension-ids"); orig = open(f).read()
assert orig.startswith("#") and ID in orig.split("\n"), orig
open(f, "w").write(orig + "not-an-id\n")
h = Host(); assert h.wait_exit() == 1 and not os.path.exists(sock_path()), "a malformed ids file was skipped"
assert "browser-extension-ids" in h.stderr(), h.stderr()
open(f, "w").write(orig)
h = Host().live(); assert h.close() == 0
PY
}

socket_dir_safe() {   # AC4
  kit <<PY || fail socket_dir_safe
$PRE
import shutil, stat, subprocess
sys.path.insert(0, BIN); import browser_host as bh
S0 = sock_dir(); B = os.environ["BH_BASE"]; T = os.path.join(B, "t"); HOME = os.path.join(B, "home"); uid = os.getuid()
os.makedirs(T); os.makedirs(HOME)
first, second = os.path.join(T, "ade-%d" % uid), os.path.join(HOME, ".ade-run")
mode = lambda p: stat.S_IMODE(os.lstat(p).st_mode)
# the real candidates: from the uid alone, whatever XDG_RUNTIME_DIR and TMPDIR hold
want = None
for env in ({}, {"XDG_RUNTIME_DIR": "/run/user/%d" % uid}, {"XDG_RUNTIME_DIR": "/" + "x" * 119}, {"TMPDIR": "/var/tmp/other/"}):
    e = {k: v for k, v in os.environ.items() if k not in ("XDG_RUNTIME_DIR", "TMPDIR")}; e.update(env)
    got = subprocess.run([sys.executable, "-I", "-c", "import sys; sys.path.insert(0, %r); import browser_host as h; print(h.candidates())" % BIN],
                         env=e, capture_output=True, text=True).stdout
    want = want or got
    assert got == want, (env, got, want)
import pwd
assert want.strip() == str(["/tmp/ade-%d" % uid, os.path.join(pwd.getpwuid(uid).pw_dir, ".ade-run")]), want
# the checks, on test candidates (bh.TMP_ROOT, bh.home_of); without AGENT_PLATFORM_TEST=1 the override is ignored
bh.TMP_ROOT = T; bh.home_of = lambda u: HOME
del os.environ["AGENT_PLATFORM_TEST"]; os.environ["ADE_BROWSER_SOCK_DIR"] = os.path.join(B, "ignored")
for env in ({}, {"XDG_RUNTIME_DIR": "/" + "x" * 119}, {"XDG_RUNTIME_DIR": "/r"}, {"TMPDIR": "/elsewhere/"}):
    os.environ.pop("XDG_RUNTIME_DIR", None); os.environ.update(env)
    assert bh.sock_dir() == first, env                                               # made 0700 when missing
assert mode(first) == 0o700 and not os.path.exists(os.path.join(B, "ignored"))
os.chmod(first, 0o755); assert bh.sock_dir() == second and mode(second) == 0o700, "0755 is skipped"
shutil.rmtree(first); os.makedirs(os.path.join(B, "real"), 0o700); os.symlink(os.path.join(B, "real"), first)
assert bh.sock_dir() == second, "a link is skipped"
os.unlink(first); open(first, "w").close(); assert bh.sock_dir() == second, "a file is skipped"
os.unlink(first)
bh.TMP_ROOT = os.path.join(B, "y" * 90); os.makedirs(bh.TMP_ROOT)
assert bh.sock_dir() == second, "a socket path of 100 bytes or more is skipped"
bh.TMP_ROOT = T
# not owned by the user (the test sets the uid function): skipped; the next one, made now, is taken
fake = uid + 4242; bh.my_uid = lambda: fake; f2 = os.path.join(T, "ade-%d" % fake)
os.mkdir(f2, 0o700); shutil.rmtree(second)
assert bh.sock_dir() == second, "a folder not owned by the user is skipped"
assert bh.sock_dir() is None, "none left"                                            # both there now, neither ours
# with none left the host refuses to start, and tells its extension
patch = "h.TMP_ROOT = %r; h.home_of = lambda u: %r; h.my_uid = lambda: %d" % (T, HOME, fake)
h = Host(patch=patch); assert h.wait_exit() == 1
m = h.q.get(timeout=5); assert m and m["type"] == "error" and "socket" in m["error"], m
assert "not owned" in h.stderr(), h.stderr()
# with /tmp/ade-<uid> unusable the socket is under ~/.ade-run: 0600, its path under 100 bytes
shutil.rmtree(first, ignore_errors=True); os.mkdir(first, 0o755)
h = Host(patch="h.TMP_ROOT = %r; h.home_of = lambda u: %r" % (T, HOME))
sp = os.path.join(second, "browser.sock")
wait(lambda: os.path.exists(sp), what="the socket under ~/.ade-run: " + h.stderr())
assert stat.S_ISSOCK(os.lstat(sp).st_mode) and mode(sp) == 0o600, oct(mode(sp))
assert len(sp.encode()) < 100 and second in h.stderr(), h.stderr()                   # it says which folder
assert h.close() == 0 and not os.path.exists(sp)
# the test override, with the flag: its folder only, never a fallback
os.environ["AGENT_PLATFORM_TEST"] = "1"; os.environ["ADE_BROWSER_SOCK_DIR"] = S0
os.chmod(sock_dir(), 0o755); h = Host(); assert h.wait_exit() == 1 and not os.path.exists(sock_path())
os.chmod(sock_dir(), 0o700); h = Host().live(); assert mode(sock_path()) == 0o600; assert h.close() == 0
PY
}

register_checks() {   # AC5
  kit <<PY || fail register_checks
$PRE
h = Host().live(); h.hello()
s = Srv()
for folder in ("projects/A", "projects/../a", "other/a", "projects/a/b", "projects/", "projects/noaccess", "ops/none", 5, None):
    r = s.register(folder); assert r["type"] == "error", (folder, r)
r = s.register("projects/a", hub="/elsewhere/hub"); assert r["type"] == "error" and "/elsewhere/hub" in r["error"], r
for b in ("firefox", "Chrome", "", None):
    r = s.register("projects/a", browser=b); assert r["type"] == "error", (b, r)
for c in ("", "a b", "x" * 33, None, 7):
    r = s.register("projects/a", code=c); assert r["type"] == "error", (c, r)
r = s.register("projects/a"); assert r == {"type": "registered", "folder": "projects/a", "hub": hub_id(), "hubName": os.path.basename(HUB)}, r
r = s.register("projects/b"); assert r["type"] == "error", "a second register on one connection"
s2 = Srv(); r = s2.register("projects/a"); assert r["type"] == "error" and "projects/a" in r["error"], r
link = os.path.join(os.environ["BH_BASE"], "hublink"); os.symlink(HUB, link)
s3 = Srv(); assert s3.register("ops/c", hub=link)["type"] == "registered", "the hub's real path counts"
s.close()                                                                            # the folder frees
wait(lambda: s2.register("projects/a")["type"] == "registered", what="the folder to free")
assert h.close() == 0 and h.bad is None
PY
}

routing_and_unshared_message() {   # AC6
  kit <<PY || fail routing_and_unshared_message
$PRE
h = Host("--answer-seconds", "1").live(); h.hello()
sa = Srv(); sa.register("projects/a", code="abcd"); sb = Srv(); sb.register("projects/b", code="efgh")
sa.cmd(1); assert sa.recv() == {"id": 1, "ok": False, "error": share_line("projects/a", "abcd")}
h.quiet(0.5)                                                                         # nothing reached the extension
h.shared("projects/a", "abcd"); h.shared("projects/b", "efgh")
sa.cmd("x", "snapshot", {"n": 1}); ca = h.next("cmd")
sb.cmd("x", "snapshot", {"n": 2}); cb = h.next("cmd")
assert ca["folder"] == "projects/a" and ca["hub"] == hub_id() and ca["cmd"] == "snapshot" and ca["args"] == {"n": 1}, ca
assert cb["folder"] == "projects/b" and cb["args"] == {"n": 2}, cb
assert ca["id"] != "x" and cb["id"] != "x" and ca["id"] != cb["id"], (ca, cb)       # the host's own ids
assert set(ca) == {"id", "folder", "hub", "cmd", "args"}, ca
h.send({"id": cb["id"], "ok": True, "result": "from b"}); h.send({"id": ca["id"], "ok": False, "error": "from a"})
assert sb.recv() == {"id": "x", "ok": True, "result": "from b"}
assert sa.recv() == {"id": "x", "ok": False, "error": "from a"}
h.send({"id": 999, "ok": True, "result": "unknown"}); h.send({"id": ca["id"], "ok": True, "result": "again"})
sa.quiet(); sb.quiet()                                                               # an unknown or repeated id is dropped
h.send({"type": "stopped", "folder": "projects/a", "hub": hub_id(), "reason": "person"})
m = sa.recv(); assert m["type"] == "stopped" and m["folder"] == "projects/a" and m["message"] == "stopped by the person", m
sa.cmd(2); assert sa.recv()["error"] == share_line("projects/a", "abcd")
sb.cmd(5); c = h.next("cmd"); t0 = time.time()
r = sb.recv(5); assert r == {"id": 5, "ok": False, "error": "the browser did not answer"}, r
assert time.time() - t0 >= 0.8, "answered too soon"
h.send({"id": c["id"], "ok": True, "result": "late"}); sb.quiet()
assert h.alive() and h.close() == 0 and h.bad is None
PY
}

one_browser_at_a_time() {   # AC7
  kit <<PY || fail one_browser_at_a_time
$PRE
import fcntl
BUSY = {"type": "error", "error": "another browser is already connected"}
l = socket.socket(socket.AF_UNIX); l.bind(sock_path()); l.listen(1)                  # a live socket
h = Host(); assert h.wait_exit() == 1 and h.recv() == BUSY, h.stderr()
assert os.path.exists(sock_path()), "it removed a live socket"
l.close(); os.unlink(sock_path())
fd = os.open(lock_path(), os.O_RDWR | os.O_CREAT, 0o600); fcntl.flock(fd, fcntl.LOCK_EX)  # a held lock
h = Host(); assert h.wait_exit() == 1 and h.recv() == BUSY and not os.path.exists(sock_path())
os.close(fd)
l = socket.socket(socket.AF_UNIX); l.bind(sock_path()); l.close()                    # a stale socket, the lock free
h = Host(); wait(lambda: h.alive() and "listening" in h.stderr(), what="the host to listen: " + h.stderr())
s = Srv(); assert s.register("projects/a")["type"] == "registered", "the stale socket was replaced"
s.close(); assert h.close() == 0
h1, h2 = Host(), Host()                                                              # two together
wait(lambda: (h1.p.poll() is None) != (h2.p.poll() is None), t=10, what="one host to give way")
time.sleep(0.5)
live, gone = (h1, h2) if h1.alive() else (h2, h1)
assert live.alive() and gone.p.poll() == 1 and gone.recv() == BUSY
wait(lambda: os.path.exists(sock_path()), what="the socket")
assert [n for n in os.listdir(sock_dir()) if n.endswith(".sock")] == ["browser.sock"]
fd = os.open(lock_path(), os.O_RDWR)
try:
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB); raise AssertionError("nobody holds the lock")
except BlockingIOError:
    pass
os.close(fd)
s = Srv(); s.register("projects/a", code="live")                                     # the socket is the lock holder's
assert live.hello() == {"type": "waiting", "entries": [{"folder": "projects/a", "hub": hub_id(), "hubName": os.path.basename(HUB), "code": "live"}]}
assert live.close() == 0
PY
}

exit_cleans_up() {   # AC8
  kit <<PY || fail exit_cleans_up
$PRE
import signal
h = Host().live(); s = Srv(); s.register("projects/a")
assert h.close() == 0 and not os.path.exists(sock_path()), "stdin closed: exit 0 and no socket"
assert s.recv(eof_ok=True) is None, "the server's connection ends"
h = Host().live(); h.p.send_signal(signal.SIGTERM)
assert h.wait_exit() == 0 and not os.path.exists(sock_path()), "SIGTERM: no socket left"
assert os.path.exists(lock_path()), "the lock file stays (removing it would let two hosts lock)"
PY
}

share_bound_to_its_server() {   # AC9
  kit <<PY || fail share_bound_to_its_server
$PRE
sys.path.insert(0, BIN); import browser_host as bh
a, b = socket.socketpair(socket.AF_UNIX); assert bh.peer_uid(a) == os.getuid(), "the real peer uid"; a.close(); b.close()
h = Host(patch="h.peer_uid = lambda c: os.getuid() + 1").live()                      # a peer of another uid
s = Srv()
try:
    s.send({"type": "register", "folder": "projects/a", "hub": HUB, "browser": "chrome", "code": "abcd"})
except OSError:
    pass
assert s.recv(eof_ok=True) is None, "a peer of another uid is closed at once"
assert "another user" in h.stderr(), h.stderr()
assert h.close() == 0
h = Host().live(); h.hello()
s = Srv(); s.register("projects/a", code="abcd"); h.shared("projects/a", "abcd")
s.cmd(1); c = h.next("cmd"); h.send({"id": c["id"], "ok": True, "result": 1}); assert s.recv()["ok"] is True
s.close()
assert h.next("closed") == {"type": "closed", "folder": "projects/a", "hub": hub_id()}
s2 = Srv(); s2.register("projects/a", code="wxyz")
s2.cmd(1); assert s2.recv() == {"id": 1, "ok": False, "error": share_line("projects/a", "wxyz")}
h.quiet(0.5)                                                                         # no command reached the extension
h.shared("projects/a", "wxyz")                                                       # the person shares again
s2.cmd(2); c = h.next("cmd"); h.send({"id": c["id"], "ok": True, "result": 2}); assert s2.recv()["result"] == 2
assert h.close() == 0 and h.bad is None
PY
}

browser_and_code_must_match() {   # AC10
  kit <<PY || fail browser_and_code_must_match
$PRE
h = Host().live(); assert h.hello() == {"type": "waiting", "entries": []}
sb = Srv(); assert sb.register("projects/b", browser="brave", code="bbbb")["type"] == "registered"
sa = Srv(); assert sa.register("projects/a", browser="chrome", code="aaaa")["type"] == "registered"
wait(lambda: any(e["folder"] == "projects/a" for f in h.frames if f.get("type") == "waiting" for e in f["entries"]), what="projects/a waiting")
assert not any(e["folder"] == "projects/b" for f in h.frames if f.get("type") == "waiting" for e in f["entries"]), h.frames
h.shared("projects/b", "bbbb")                                                       # brave's server, chrome's hello
e = h.next("error"); assert "projects/b" in e["error"] and "brave" in e["error"], e
assert h.next("closed") == {"type": "closed", "folder": "projects/b", "hub": hub_id()}
m = sb.recv(); assert m["type"] == "error" and "brave" in m["error"], m
sb.cmd(1); assert sb.recv()["error"] == share_line("projects/b", "bbbb")
h.shared("projects/a", "zzzz")                                                       # a code that isn't the registered one
e = h.next("error"); assert "code" in e["error"], e
assert h.next("closed")["folder"] == "projects/a"
m = sa.recv(); assert m["type"] == "error" and "code" in m["error"], m
sa.cmd(1); assert sa.recv()["error"] == share_line("projects/a", "aaaa")
h.shared("projects/a", "aaaa"); sa.cmd(2); c = h.next("cmd"); assert c["folder"] == "projects/a"
assert h.close() == 0 and h.bad is None
PY
}

ALL="frames_round_trip size_limits origin_checked socket_dir_safe register_checks routing_and_unshared_message one_browser_at_a_time exit_cleans_up share_bound_to_its_server browser_and_code_must_match"
for t in ${@:-$ALL}; do reset; "$t"; done
echo ok
