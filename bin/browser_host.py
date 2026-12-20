#!/usr/bin/env python3
"""Native messaging host for the ADE Browser extension (story BX3; contract .ade/context/browser-extension.md, "Native
host"). bin/browser-host runs it. It relays between the extension (frames on stdin and stdout) and ADE's MCP servers
(frames on a Unix socket only this user can reach). stdout carries frames only; logs go to stderr. Standard library only.

  browser_host.py chrome-extension://<id>/    the id must be one in bin/browser-extension-ids, else exit 1
Tests only, with AGENT_PLATFORM_TEST=1: ADE_BROWSER_SOCK_DIR (the socket folder), --max-from-chrome <bytes> and
--answer-seconds <seconds> after the origin. Without the flag they are ignored.
Exit: 0 when Chrome closes stdin (or on SIGTERM); 1 refused (origin, ids file, no safe folder, another browser).

Story BX4 (bin/browser extension runs these; Chrome always passes the origin first, so it never reaches them):
  browser_host.py --extension install [--chromium] [--platform macos|linux]   writes the host manifest dev.ade.browser.json
  browser_host.py --extension status [--platform macos|linux]                 where each manifest points
  browser_host.py --id                                                        the ids in bin/browser-extension-ids
The platform is --platform (bin/browser passes bash's), else sys.platform: no environment variable picks it.
Exit 0 done, 1 refused or nothing written, 2 usage."""
import collections, fcntl, hashlib, json, os, pwd, re, select, selectors, signal, socket, stat, struct, sys, time

MAX_TO_CHROME, MAX_FROM_CHROME = 1024 * 1024, 64 * 1024 * 1024
MAX_FROM_SERVER = 4 * 1024 * 1024          # one frame from an MCP server; past it the connection is closed
MAX_SERVER_BACKLOG = 2 * MAX_FROM_CHROME   # bytes a server has not read; a message sent while past it closes it
ANSWER_SECONDS = 30
SOCK_NAME, LOCK_NAME, MAX_SOCK_PATH = "browser.sock", "browser.lock", 100
TMP_ROOT = "/tmp"
HUB = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
FOLDER_RE = re.compile(r"(projects|ops)/[a-z0-9][a-z0-9-]*")
CODE_RE = re.compile(r"[A-Za-z0-9-]{4,32}")
ID_RE = re.compile(r"[a-p]{32}")
ORIGIN_RE = re.compile(r"chrome-extension://([a-p]{32})/")
BROWSERS = ("chrome", "brave")
REASONS = ("person", "tab closed", "browser", "the agent's session ended", "idle")
BUSY = "another browser is already connected"
TOO_MUCH = "the browser sent too much"
NO_ANSWER = "the browser did not answer"
BAD, TOOLARGE = object(), object()


def log(msg):
    try:
        sys.stderr.write("browser-host: %s\n" % msg)
        sys.stderr.flush()
    except (OSError, ValueError):
        pass


def hub_id(root):             # first 12 hex digits of sha256(realpath(root))
    return hashlib.sha256(os.path.realpath(root).encode()).hexdigest()[:12]


HUB_ID, HUB_NAME = hub_id(HUB), os.path.basename(HUB)


def share_line(folder, code):  # fixed text from the server's own registration; nothing in it comes from a page
    return ("open Chrome or Brave and share a tab with %s from the ADE Browser button; the code it shows must be %s"
            % (folder, code))


def quoted(v, n=200):         # a value someone else sent, for a message: JSON-quoted and cut
    try:
        s = json.dumps(v, ensure_ascii=True)
    except (TypeError, ValueError, RecursionError):
        s = "(a value)"
    return s if len(s) <= n else s[:n] + "..."


# --- frames: a 4-byte length in native byte order, then that many bytes of UTF-8 JSON (one object)
class TooBig(ValueError):
    pass


def _no_constant(name):
    raise ValueError("not JSON: " + name)


def _finite(text):            # 1e999 would read as infinity, which JSON has no way to write
    f = float(text)
    if f in (float("inf"), float("-inf")):
        raise ValueError("a number out of range")
    return f


def decode(body):
    """The frame's body as a JSON object, or BAD (not UTF-8, not JSON, NaN, Infinity or 1e999, too deep, not an
    object)."""
    try:
        obj = json.loads(body.decode("utf-8"), parse_constant=_no_constant, parse_float=_finite)
    except (ValueError, RecursionError):
        return BAD
    return obj if isinstance(obj, dict) else BAD


def encode(obj, limit=None):
    """One frame. Raises TooBig past the limit; ValueError, TypeError or RecursionError when obj is not plain JSON."""
    b = json.dumps(obj, ensure_ascii=True, allow_nan=False, separators=(",", ":")).encode("ascii")
    if limit is not None and len(b) > limit:
        raise TooBig("a message of %d bytes, over %d" % (len(b), limit))
    return struct.pack("=I", len(b)) + b


class FrameReader:
    """Frames from a byte stream that arrives in pieces: a frame may span reads, a read may hold several. A frame over
    the limit is dropped as its bytes arrive (never held) and reads as TOOLARGE; one that is not a JSON object as BAD."""

    def __init__(self, limit):
        self.limit, self.buf, self.skip = limit, bytearray(), 0

    def feed(self, data):
        out = []
        if self.skip:
            k = min(self.skip, len(data))
            self.skip -= k
            data = data[k:]
        self.buf += data
        while len(self.buf) >= 4:
            n = struct.unpack("=I", bytes(self.buf[:4]))[0]
            if n > self.limit:
                out.append(TOOLARGE)
                have = len(self.buf) - 4
                if have >= n:
                    del self.buf[:4 + n]
                    continue
                self.skip = n - have
                self.buf = bytearray()
                break
            if len(self.buf) < 4 + n:
                break
            body = bytes(self.buf[4:4 + n])
            del self.buf[:4 + n]
            out.append(decode(body))
        return out


# --- the socket folder, the user and the peer
def my_uid():                 # the uid files are made with and peers are checked against (tests replace it)
    return os.geteuid()


def home_of(uid):             # the user's home from the account, not $HOME
    try:
        return pwd.getpwuid(uid).pw_dir
    except KeyError:
        return None


def candidates():             # from the uid alone: never XDG_RUNTIME_DIR or TMPDIR
    uid = my_uid()
    out = [os.path.join(TMP_ROOT, "ade-%d" % uid)]
    h = home_of(uid)
    if h:
        out.append(os.path.join(h, ".ade-run"))
    return out


def check_dir(d):
    """None when d can hold the socket: a real folder (not a link), mode 0700, owned by the user, the socket path under
    100 bytes. A missing one is made 0700 (mkdir fails on anything already there, so a folder it made is its own)."""
    if not os.path.isabs(d):
        return "not an absolute path"
    if len(os.path.join(d, SOCK_NAME).encode()) >= MAX_SOCK_PATH:
        return "the socket path would be %d bytes or more" % MAX_SOCK_PATH
    made = False
    old = os.umask(0o077)
    try:
        os.mkdir(d, 0o700)
        made = True
    except FileExistsError:
        pass
    except OSError as ex:
        return "it cannot be made (%s)" % ex.strerror
    finally:
        os.umask(old)
    try:
        st = os.lstat(d)
    except OSError as ex:
        return "it cannot be read (%s)" % ex.strerror
    if stat.S_ISLNK(st.st_mode):
        return "it is a link"
    if not stat.S_ISDIR(st.st_mode):
        return "it is not a folder"
    if st.st_uid != (os.geteuid() if made else my_uid()):
        return "it is not owned by you (uid %d)" % st.st_uid
    if stat.S_IMODE(st.st_mode) != 0o700:
        return "its mode is %03o, not 700" % stat.S_IMODE(st.st_mode)
    return None


def sock_dir():
    """/tmp/ade-<uid>, else ~/.ade-run: the first that passes check_dir, or None. Tests only: ADE_BROWSER_SOCK_DIR with
    AGENT_PLATFORM_TEST=1 is the one candidate (never a fallback, so a test never reaches the person's live host)."""
    o = os.environ.get("ADE_BROWSER_SOCK_DIR") if os.environ.get("AGENT_PLATFORM_TEST") == "1" else None
    for d in ([o] if o else candidates()):
        why = check_dir(d)
        if why is None:
            return d
        log("not using %s for the socket: %s" % (d, why))
    return None


def peer_uid(conn):           # SO_PEERCRED (Linux: pid, uid, gid), LOCAL_PEERCRED (macOS: xucred, level 0 option 1)
    if sys.platform.startswith("linux"):
        b = conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("=iII"))
        return struct.unpack("=iII", b)[1]
    if sys.platform == "darwin":
        b = conn.getsockopt(0, getattr(socket, "LOCAL_PEERCRED", 1), 76)   # struct xucred is 76 bytes
        version, uid = struct.unpack_from("=II", b)
        if version != 0:      # XUCRED_VERSION
            raise OSError("an xucred of version %d" % version)
        return uid
    raise OSError("no peer credentials on " + sys.platform)


def extension_ids(hub):       # the ids in bin/browser-extension-ids; a malformed line is an error, never skipped
    p = os.path.join(hub, "bin", "browser-extension-ids")
    ids = []
    with open(p, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.rstrip("\n")
            if line == "" or line.startswith("#"):
                continue
            if not ID_RE.fullmatch(line):
                raise ValueError("%s line %d is not an extension id (32 letters a-p)" % (p, n))
            ids.append(line)
    if not ids:
        raise ValueError(p + " names no extension id")
    return ids


# --- the relay
class Stop(Exception):
    pass


class ChromeGone(Exception):
    pass


class Conn:
    """One MCP server's connection: frames in through a FrameReader, frames out through a queue it drains as the socket
    takes them (non-blocking, so a server that does not read never stalls the host)."""

    def __init__(self, sock):
        self.sock, self.reader = sock, FrameReader(MAX_FROM_SERVER)
        self.out, self.off, self.size = collections.deque(), 0, 0
        self.mask, self.closed = selectors.EVENT_READ, False
        self.folder = self.browser = self.code = None
        self.ids = {}         # the server's command id -> the host's


class Host:
    def __init__(self, listener, max_from_chrome=MAX_FROM_CHROME, answer_seconds=ANSWER_SECONDS):
        self.listener, self.answer = listener, answer_seconds
        self.stdin = FrameReader(max_from_chrome)
        self.sel = selectors.DefaultSelector()
        self.browser = None   # what the extension's hello named
        self.servers = {}     # folder -> Conn
        self.shares = {}      # folder -> the Conn the share belongs to
        self.pending = {}     # the host's command id -> (Conn, the server's id, deadline)
        self.last_id = 0
        self.done = False

    # stdout: Chrome reads it; a write loops until every byte is out (a pipe may take part of one)
    def write_stdout(self, data):
        view = memoryview(data)
        while view:
            try:
                n = os.write(1, view)
            except BlockingIOError:
                select.select([], [1], [], 5)
                continue
            except (BrokenPipeError, ConnectionResetError):
                raise ChromeGone()
            view = view[n:]

    def to_browser(self, obj):
        try:
            data = encode(obj, MAX_TO_CHROME)
        except (ValueError, TypeError, RecursionError) as ex:
            log("not sent to the browser: %s" % ex)
            return False
        self.write_stdout(data)
        return True

    def send(self, c, obj):
        if c.closed:
            return
        if c.size > MAX_SERVER_BACKLOG:   # already that far behind: one large reply alone never closes a server
            log("closed %s: it does not read its replies" % (c.folder or "a connection"))
            return self.drop(c)
        try:
            data = encode(obj)
        except (ValueError, TypeError, RecursionError):
            data = encode({"id": obj.get("id"), "ok": False, "error": "the browser sent a reply the host cannot pass on"}
                          if "id" in obj else {"type": "error", "error": "a message the host cannot encode"})
        c.out.append(data)
        c.size += len(data)
        self.flush(c)

    def flush(self, c):
        while c.out and not c.closed:
            head = c.out[0]
            try:
                n = c.sock.send(memoryview(head)[c.off:])
            except (BlockingIOError, InterruptedError):
                break
            except OSError:
                return self.drop(c)
            c.off += n
            c.size -= n
            if c.off == len(head):
                c.out.popleft()
                c.off = 0
        if c.closed:
            return
        want = selectors.EVENT_READ | (selectors.EVENT_WRITE if c.out else 0)
        if want != c.mask:
            self.sel.modify(c.sock, want, c)
            c.mask = want

    def run(self):
        self.sel.register(0, selectors.EVENT_READ, "stdin")
        self.sel.register(self.listener, selectors.EVENT_READ, "listener")
        while not self.done:
            timeout = None
            if self.pending:
                timeout = max(0.0, min(p[2] for p in self.pending.values()) - time.monotonic())
            for key, mask in self.sel.select(timeout):
                if key.data == "stdin":
                    self.on_stdin()
                elif key.data == "listener":
                    self.on_accept()
                else:
                    self.on_conn(key.data, mask)
                if self.done:
                    break
            self.expire()

    # --- from Chrome
    def on_stdin(self):
        try:
            b = os.read(0, 1 << 20)
        except (BlockingIOError, InterruptedError):
            return
        except OSError:
            b = b""
        if not b:
            self.done = True
            return
        for m in self.stdin.feed(b):
            if m is BAD:
                log("a bad frame from the browser (not a JSON object); skipped")
            elif m is TOOLARGE:
                log("a frame from the browser over %d bytes; dropped" % self.stdin.limit)
                self.fail_all(TOO_MUCH)
            else:
                self.from_browser(m)

    def from_browser(self, m):
        t = m.get("type")
        if t is None and "id" in m:
            return self.reply(m)
        if t == "hello":
            return self.hello(m)
        if t == "shared":
            return self.shared(m)
        if t == "stopped":
            return self.stopped(m)
        log("a message from the browser of an unknown type %s; skipped" % quoted(t, 40))

    def hello(self, m):
        b = m.get("browser")
        if b not in BROWSERS:
            self.to_browser({"type": "error", "error": "hello must name chrome or brave"})
            return
        if self.browser not in (None, b):
            self.to_browser({"type": "error", "error": "this host already serves " + self.browser})
            return
        self.browser = b
        self.send_waiting()

    def send_waiting(self):
        if self.browser:
            self.to_browser({"type": "waiting", "entries": [
                {"folder": f, "hub": HUB_ID, "hubName": HUB_NAME, "code": c.code}
                for f, c in sorted(self.servers.items()) if c.browser == self.browser]})

    def shared(self, m):
        folder, hub, code = m.get("folder"), m.get("hub"), m.get("code")
        if not isinstance(folder, str) or not FOLDER_RE.fullmatch(folder):
            self.to_browser({"type": "error", "error": "refused: a share names a folder that is not projects/<x> or ops/<x>"})
            return
        srv = self.servers.get(folder)
        if hub != HUB_ID:
            why = "the share of %s is for another hub" % folder
        elif srv is None:
            why = "no server is waiting for %s" % folder
        elif srv.browser != self.browser:
            why = "the server for %s asked for %s, not %s" % (folder, srv.browser, self.browser or "a browser that has not said hello")
        elif code != srv.code:
            why = "the code for %s is not the one its server registered" % folder
        else:
            self.shares[folder] = srv
            log("a tab is shared with %s" % folder)
            return
        log("refused a share: " + why)
        self.to_browser({"type": "error", "error": "refused: " + why})
        closed = {"type": "closed", "folder": folder}   # ends the refused share in the extension
        if isinstance(hub, str) and len(hub) <= 64:
            closed["hub"] = hub
        self.to_browser(closed)
        if hub == HUB_ID:
            self.shares.pop(folder, None)
            if srv is not None:
                self.send(srv, {"type": "error", "error": "refused: " + why})

    def stopped(self, m):
        folder, hub, reason = m.get("folder"), m.get("hub"), m.get("reason")
        if not isinstance(folder, str) or not FOLDER_RE.fullmatch(folder) or hub != HUB_ID:
            log("a stopped message for no folder of this hub; skipped")
            return
        srv = self.shares.pop(folder, None) or self.servers.get(folder)
        reason = reason if reason in REASONS else "unknown"
        if srv is not None:
            self.send(srv, {"type": "stopped", "folder": folder, "reason": reason,
                            "message": "stopped by the person" if reason == "person" else "the share ended (%s)" % reason})

    def reply(self, m):
        hid = m.get("id")
        p = self.pending.pop(hid, None) if type(hid) is int else None
        if p is None:
            log("a reply for an id the host does not know (late or repeated); dropped")
            return
        c, sid, _ = p
        c.ids.pop(sid, None)
        if m.get("ok") is True:
            self.send(c, {"id": sid, "ok": True, "result": m.get("result")})
        else:
            err = m.get("error")
            self.send(c, {"id": sid, "ok": False, "error": err if isinstance(err, str) else "the browser gave no error text"})

    def answer_now(self, why, due=None):
        """Answers the commands in flight (those past due, when due is given) with why. A send may drop its server,
        which takes that server's other commands out of pending: each is looked up again before it is answered."""
        for hid, (c, sid, deadline) in list(self.pending.items()):
            if (due is None or deadline <= due) and self.pending.pop(hid, None) is not None:
                c.ids.pop(sid, None)
                self.send(c, {"id": sid, "ok": False, "error": why})

    def fail_all(self, why):
        self.answer_now(why)

    def expire(self):
        self.answer_now(NO_ANSWER, time.monotonic())

    # --- from MCP servers
    def on_accept(self):
        try:
            sock, _ = self.listener.accept()
        except (BlockingIOError, InterruptedError):
            return
        except OSError as ex:
            log("accept failed: %s" % ex)
            time.sleep(0.1)   # out of files: do not spin
            return
        try:
            uid = peer_uid(sock)
        except Exception as ex:  # noqa: BLE001 (no credentials, whatever the reason, closes it)
            log("no peer credentials (%s)" % ex)
            uid = None
        if uid != my_uid():
            log("closed a connection from another user (uid %s)" % uid)
            sock.close()
            return
        sock.setblocking(False)
        c = Conn(sock)
        self.sel.register(sock, selectors.EVENT_READ, c)

    def on_conn(self, c, mask):
        if c.closed:
            return
        if mask & selectors.EVENT_READ:
            try:
                b = c.sock.recv(1 << 20)
            except (BlockingIOError, InterruptedError):
                b = None
            except OSError:
                b = b""
            if b == b"":
                return self.drop(c)
            for m in (c.reader.feed(b) if b else ()):
                if m is TOOLARGE:
                    log("closed %s: a message over %d bytes" % (c.folder or "a connection", MAX_FROM_SERVER))
                    return self.drop(c)
                if m is BAD:
                    self.send(c, {"type": "error", "error": "a message that is not a JSON object"})
                else:
                    self.from_server(c, m)
                if c.closed:
                    return
        if mask & selectors.EVENT_WRITE:
            self.flush(c)

    def drop(self, c):
        if c.closed:
            return
        c.closed = True
        try:
            self.sel.unregister(c.sock)
        except (KeyError, ValueError):
            pass
        c.sock.close()
        c.out.clear()
        for hid in c.ids.values():
            self.pending.pop(hid, None)
        c.ids.clear()
        f = c.folder
        if f and self.servers.get(f) is c:
            del self.servers[f]
            self.shares.pop(f, None)
            log("the server for %s went away" % f)
            self.to_browser({"type": "closed", "folder": f, "hub": HUB_ID})
            if c.browser == self.browser:
                self.send_waiting()

    def from_server(self, c, m):
        t = m.get("type")
        if t == "register":
            return self.register(c, m)
        if t is not None:
            return self.send(c, {"type": "error", "error": "an unknown message type %s" % quoted(t, 40)})
        sid, cmd, args = m.get("id"), m.get("cmd"), m.get("args", {})
        if not (type(sid) is int or (isinstance(sid, str) and 0 < len(sid) <= 128)):
            return self.send(c, {"type": "error", "error": "a command needs an id: a whole number or a string"})
        if not isinstance(cmd, str) or not 0 < len(cmd) <= 128 or not isinstance(args, dict):
            return self.send(c, {"id": sid, "ok": False, "error": "a command needs cmd (a name) and args (an object)"})
        if c.folder is None:
            return self.send(c, {"id": sid, "ok": False, "error": "register first"})
        if sid in c.ids:
            return self.send(c, {"id": sid, "ok": False, "error": "a command with this id is already running"})
        if self.shares.get(c.folder) is not c:
            return self.send(c, {"id": sid, "ok": False, "error": share_line(c.folder, c.code)})
        hid = self.last_id + 1
        try:
            data = encode({"id": hid, "folder": c.folder, "hub": HUB_ID, "cmd": cmd, "args": args}, MAX_TO_CHROME)
        except TooBig:
            return self.send(c, {"id": sid, "ok": False, "error": "the command is over 1 MB, the most the browser takes"})
        except (ValueError, TypeError, RecursionError):
            return self.send(c, {"id": sid, "ok": False, "error": "the command is not plain JSON"})
        self.last_id = hid
        self.pending[hid] = (c, sid, time.monotonic() + self.answer)
        c.ids[sid] = hid
        self.write_stdout(data)

    def register(self, c, m):
        folder, hub, browser, code = m.get("folder"), m.get("hub"), m.get("browser"), m.get("code")
        err = None
        if c.folder is not None:
            err = "this connection already registered " + c.folder
        else:
            try:
                same = isinstance(hub, str) and os.path.realpath(hub) == HUB
            except (ValueError, OSError):
                same = False
            if not same:
                err = "this host serves the hub at %s, not %s" % (HUB, quoted(hub))
            elif not isinstance(folder, str) or not FOLDER_RE.fullmatch(folder) or not os.path.isfile(os.path.join(HUB, folder, "ACCESS.md")):
                err = "no folder %s in this hub (projects/<x> or ops/<x> with an ACCESS.md)" % quoted(folder)
            elif browser not in BROWSERS:
                err = "browser must be chrome or brave, not %s" % quoted(browser, 40)
            elif not isinstance(code, str) or not CODE_RE.fullmatch(code):
                err = "the code must be 4 to 32 letters, digits or -"
            elif folder in self.servers:
                err = "%s already has a server" % folder
        if err:
            return self.send(c, {"type": "error", "error": err})
        c.folder, c.browser, c.code = folder, browser, code
        self.servers[folder] = c
        log("a server registered %s for %s" % (folder, browser))
        self.send(c, {"type": "registered", "folder": folder, "hub": HUB_ID, "hubName": HUB_NAME})
        if browser == self.browser:
            self.send_waiting()


# --- start and stop
def options(rest):
    o = {"max_from_chrome": MAX_FROM_CHROME, "answer_seconds": ANSWER_SECONDS}
    if os.environ.get("AGENT_PLATFORM_TEST") != "1":
        if rest:
            log("arguments after the origin ignored")
        return o
    it = iter(rest)
    for a in it:
        if a == "--max-from-chrome":
            o["max_from_chrome"] = int(next(it))
        elif a == "--answer-seconds":
            o["answer_seconds"] = float(next(it))
        else:
            raise ValueError("unknown option " + a)
    return o


def tell(msg):                # an error for the extension, before the host exits
    try:
        os.write(1, encode({"type": "error", "error": msg}, MAX_TO_CHROME))
    except OSError:
        pass


def take_lock(d):             # the exclusive flock on browser.lock, held for the host's life; None when another holds it
    fd = os.open(os.path.join(d, LOCK_NAME), os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
    if not stat.S_ISREG(os.fstat(fd).st_mode):
        os.close(fd)
        raise OSError("%s is not a file" % LOCK_NAME)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(fd)
        return None
    return fd


def live_socket(path):        # with the lock held: True when something answers on path; a dead one is removed
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return False
    if stat.S_ISSOCK(st.st_mode):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(2)
        try:
            s.connect(path)
            return True
        except socket.timeout:
            return True
        except OSError:
            pass
        finally:
            s.close()
    os.unlink(path)           # a stale socket (or a stray file) in our own 0700 folder
    log("replaced a stale %s" % path)
    return False


def on_signal(*_):
    raise Stop()


# --- the host manifest Chrome and Brave read to start bin/browser-host (story BX4; contract "Extension install")
HOST_NAME = "dev.ade.browser"
MANIFEST, NMH = HOST_NAME + ".json", "NativeMessagingHosts"
HOST_PATH = os.path.join(HUB, "bin", "browser-host")
EXT_USAGE = "usage: bin/browser extension install [--chromium] | extension status"
SANDBOX = "it runs in a sandbox that cannot start a host from the hub"
STEPS = """Next, in Chrome or Brave (there is no store listing yet; the extension loads unpacked):
  1. git clone https://github.com/better-ade/ade-browser-extension
  2. open chrome://extensions (or brave://extensions) and turn on Developer mode
  3. choose Load unpacked and pick the clone's extension folder (ade-browser-extension/extension)"""


def say(msg, err=False):
    print("browser: " + msg, file=sys.stderr if err else sys.stdout, flush=True)


def shown(v):                 # a path read from a manifest, for the terminal: as is when plain, else JSON-quoted
    return v if isinstance(v, str) and v.isprintable() and len(v) <= 300 else quoted(v)


def browser_dirs(plat, chromium):
    """([(browser, config folder)] it serves, [(browser, folder, why)] it names and never writes for). The folders
    come from HOME, and on Linux XDG_CONFIG_HOME (as bin/lib.sh browser_root), where the browsers read them."""
    home, j = os.path.expanduser("~"), os.path.join
    if plat == "macos":
        a = j(home, "Library", "Application Support")
        return ([("Chrome", j(a, "Google", "Chrome")), ("Brave", j(a, "BraveSoftware", "Brave-Browser"))],
                [("Chrome Beta", j(a, "Google", "Chrome Beta"), "not supported yet"),
                 ("Chrome Canary", j(a, "Google", "Chrome Canary"), "not supported yet"),
                 ("Chromium", j(a, "Chromium"), "not supported on macOS yet")])
    cfg = os.environ.get("XDG_CONFIG_HOME") or j(home, ".config")
    served = [("Chrome", j(cfg, "google-chrome")), ("Brave", j(cfg, "BraveSoftware", "Brave-Browser"))]
    unserved = [("Chrome Beta", j(cfg, "google-chrome-beta"), "not supported yet"),
                ("Chrome (Flatpak)", j(home, ".var", "app", "com.google.Chrome"), SANDBOX),
                ("Brave (Flatpak)", j(home, ".var", "app", "com.brave.Browser"), SANDBOX),
                ("Chromium (Snap)", j(home, "snap", "chromium"), SANDBOX),
                ("Brave (Snap)", j(home, "snap", "brave"), SANDBOX)]
    if chromium:
        served.append(("Chromium", j(cfg, "chromium")))
    else:
        unserved.append(("Chromium", j(cfg, "chromium"), "pass --chromium to serve it"))
    return served, unserved


def manifest_state(p):
    """('none'|'this'|'other'|'link'|'bad', detail): what is at p, never following a link. detail is the other hub's
    path (None when the file names none), or why it is bad."""
    try:
        st = os.lstat(p)
    except FileNotFoundError:
        return "none", None
    except OSError as ex:
        return "bad", ex.strerror
    if stat.S_ISLNK(st.st_mode):
        return "link", None
    if not stat.S_ISREG(st.st_mode):
        return "bad", "not a file"
    try:
        with os.fdopen(os.open(p, os.O_RDONLY | os.O_NOFOLLOW), encoding="utf-8") as f:
            m = json.load(f)
        path = m.get("path") if isinstance(m, dict) else None
    except (OSError, ValueError, RecursionError):
        path = None
    return ("this", path) if path == HOST_PATH else ("other", path)


def put_manifest(d, body):
    """Writes MANIFEST into folder d (made when missing), never through a link: d is opened with O_NOFOLLOW and the file
    goes in by a rename from a new temp file beside it. False when the file already held body."""
    try:
        os.mkdir(d, 0o755)
    except FileExistsError:
        pass
    fd = os.open(d, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    tmp = ".%s.%d.tmp" % (MANIFEST, os.getpid())
    try:
        try:
            with os.fdopen(os.open(MANIFEST, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=fd), "rb") as f:
                if f.read(len(body) + 1) == body:
                    return False
        except FileNotFoundError:
            pass
        t = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644, dir_fd=fd)
        try:
            with os.fdopen(t, "wb") as f:
                f.write(body)
                os.fchmod(f.fileno(), 0o644)
            os.rename(tmp, MANIFEST, src_dir_fd=fd, dst_dir_fd=fd)
        except BaseException:
            try:
                os.unlink(tmp, dir_fd=fd)
            except OSError:
                pass
            raise
        return True
    finally:
        os.close(fd)


def ext_install(plat, chromium):
    served, unserved = browser_dirs(plat, chromium)
    try:
        ids = extension_ids(HUB)
    except (OSError, ValueError) as ex:
        say("refused: %s; nothing written" % ex, True)
        return 1
    if not os.path.isfile(HOST_PATH) or not os.access(HOST_PATH, os.X_OK):
        say("refused: %s is missing or not executable; nothing written" % HOST_PATH, True)
        return 1
    errors, plan = [], []
    for name, cfg in served:  # every check comes before any write: one refusal writes nothing anywhere
        if not os.path.isdir(cfg):
            continue
        d = os.path.join(cfg, NMH)
        p = os.path.join(d, MANIFEST)
        if os.path.islink(d):
            errors.append("%s is a link; not followed" % d)
            continue
        if os.path.lexists(d) and not os.path.isdir(d):
            errors.append("%s is not a folder" % d)
            continue
        state, detail = manifest_state(p)
        if state == "link":
            errors.append("%s is a link; not followed" % p)
        elif state == "bad":
            errors.append("%s: %s" % (p, detail))
        else:
            plan.append((name, d, p, state, detail))
    if errors:
        for e in errors:
            say("refused: " + e, True)
        say("nothing written", True)
        return 1
    for name, cfg, why in unserved:
        if os.path.isdir(cfg):
            say("not served: %s (%s): %s" % (name, cfg, why))
    if not plan:
        say("no supported browser found (Chrome or Brave%s)" % ("; Chromium with --chromium" if plat == "linux" else ""), True)
        return 1
    body = (json.dumps({"name": HOST_NAME, "description": "ADE Browser", "path": HOST_PATH, "type": "stdio",
                        "allowed_origins": ["chrome-extension://%s/" % i for i in ids]}, indent=2) + "\n").encode()
    for name, d, p, state, detail in plan:
        try:
            changed = put_manifest(d, body)
        except OSError as ex:
            say("%s: could not write %s (%s)" % (name, p, ex.strerror or ex), True)
            return 1
        if not changed:
            say("%s: %s is already in place" % (name, p))
        elif state == "other":
            say("%s: replaced %s, which pointed to another hub (%s); the last hub installed wins"
                % (name, p, shown(detail) if detail is not None else "no path in it"))
        else:
            say("%s: %s %s" % (name, "updated" if state == "this" else "wrote", p))
    print(STEPS)
    return 0


def ext_status(plat):
    for name, cfg in browser_dirs(plat, True)[0]:
        d = os.path.join(cfg, NMH)
        state, detail = ("link", None) if os.path.islink(d) else manifest_state(os.path.join(d, MANIFEST))
        text = {"none": "none", "this": "this hub", "link": "a link, not followed"}.get(state)
        if text is None:
            text = ("unreadable (%s)" % detail if state == "bad" else
                    "another hub (%s)" % (shown(detail) if detail is not None else "no path in it"))
        print("%-8s %s  %s" % (name, d, text))
    return 0


def ext_main(argv):
    if argv == ["--id"]:
        try:
            print("\n".join(extension_ids(HUB)))
        except (OSError, ValueError) as ex:
            say("refused: %s" % ex, True)
            return 1
        return 0
    action, plat, chromium = None, None, False
    it = iter(argv[1:]) if argv[:1] == ["--extension"] else None
    try:
        if it is None:
            raise ValueError(" ".join(argv))
        for a in it:
            if a == "--platform":
                plat = next(it)
            elif a == "--chromium":
                chromium = True
            elif a in ("install", "status") and action is None:
                action = a
            else:
                raise ValueError(a)
    except (StopIteration, ValueError):
        say(EXT_USAGE, True)
        return 2
    if action is None or (chromium and action != "install"):
        say(EXT_USAGE, True)
        return 2
    if plat is None:
        plat = "macos" if sys.platform == "darwin" else "linux" if sys.platform.startswith("linux") else None
    if plat not in ("macos", "linux"):
        say("macOS and Linux only", True)
        return 1
    home = os.path.expanduser("~")
    if not os.path.isabs(home) or (plat == "linux" and not os.path.isabs(os.environ.get("XDG_CONFIG_HOME") or home)):
        say("refused: HOME (and XDG_CONFIG_HOME, when set) must be an absolute path", True)
        return 1
    return ext_install(plat, chromium) if action == "install" else ext_status(plat)


def main(argv):
    if argv[:1] in (["--extension"], ["--id"]):
        return ext_main(argv)
    origin = argv[0] if argv else None
    try:
        ids = extension_ids(HUB)
    except (OSError, ValueError) as ex:
        log("refused: %s" % ex)
        return 1
    m = ORIGIN_RE.fullmatch(origin or "")
    if not m or m.group(1) not in ids:
        log("refused: the caller %s is not the ADE Browser extension" % quoted(origin))
        return 1
    try:
        o = options(argv[1:])
    except (ValueError, StopIteration) as ex:
        log("usage: browser_host.py chrome-extension://<id>/ (%s)" % ex)
        return 2
    os.umask(0o077)
    d = sock_dir()
    if d is None:
        tell("no safe folder for the socket (/tmp/ade-<uid> or ~/.ade-run); the host's log says why")
        return 1
    log("socket folder %s" % d)
    try:
        lock = take_lock(d)
    except OSError as ex:
        log("refused: the lock: %s" % ex)
        tell("the host could not take its lock")
        return 1
    path = os.path.join(d, SOCK_NAME)
    try:
        if lock is None or live_socket(path):
            log("refused: " + BUSY)
            tell(BUSY)
            return 1
        listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        old = os.umask(0o177)   # the socket is made 0600, then set so
        try:
            listener.bind(path)
        finally:
            os.umask(old)
        st = os.lstat(path)
        ident = (st.st_dev, st.st_ino)   # removed at the end only while it is still this socket
    except OSError as ex:
        log("refused: the socket: %s" % ex)
        tell("the host could not open its socket")
        return 1
    rc = 0
    try:
        os.chmod(path, 0o600)
        listener.listen(16)
        listener.setblocking(False)
        for s in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
            signal.signal(s, on_signal)
        log("listening on %s" % path)
        Host(listener, o["max_from_chrome"], o["answer_seconds"]).run()
    except (Stop, ChromeGone):
        pass
    except Exception:  # noqa: BLE001 (log it, and still remove the socket)
        import traceback
        log("stopped on an error:\n" + traceback.format_exc())
        rc = 1
    finally:
        for s in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
            signal.signal(s, signal.SIG_IGN)
        try:
            st = os.lstat(path)
            if (st.st_dev, st.st_ino) == ident:
                os.unlink(path)
        except OSError:
            pass
        listener.close()
        os.close(lock)
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
