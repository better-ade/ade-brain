"""Test kit for bin/browser-host (story BX3): a fake Chrome on the host's stdin and stdout, fake MCP servers on its
socket. Every host it starts uses $ADE_BROWSER_SOCK_DIR under $AGENT_PLATFORM_TEST=1 (tests/test_browser_host.sh sets
both), so a test never reaches the person's live host."""
import json, os, queue, socket, struct, subprocess, sys, threading, time

HUB = os.environ["HUB"]
BIN = os.path.join(HUB, "bin")
ID = "mmhmbhbnfikpmdokbgodjaifppfhaneg"
ORIGIN = "chrome-extension://%s/" % ID
HELLO = {"type": "hello", "browser": "chrome"}


def sock_dir():
    return os.environ["ADE_BROWSER_SOCK_DIR"]


def sock_path():
    return os.path.join(sock_dir(), "browser.sock")


def lock_path():
    return os.path.join(sock_dir(), "browser.lock")


def frame(obj):
    b = json.dumps(obj).encode()
    return struct.pack("=I", len(b)) + b


def raw_frame(b):
    return struct.pack("=I", len(b)) + b


def wait(pred, t=5.0, what="the condition"):
    end = time.time() + t
    while time.time() < end:
        v = pred()
        if v:
            return v
        time.sleep(0.02)
    raise AssertionError("timed out waiting for " + what)


def hub_id():
    import hashlib
    return hashlib.sha256(os.path.realpath(HUB).encode()).hexdigest()[:12]


def share_line(folder, code):
    return ("open Chrome or Brave and share a tab with %s from the ADE Browser button; the code it shows must be %s"
            % (folder, code))


class Host:
    """bin/browser-host as Chrome runs it: frames on its stdin, frames read from its stdout by a thread. `patch` runs
    the host in-process after that Python code (the module is `h`), as the story lets a test set its uid functions."""
    n = 0

    def __init__(self, *args, origin=ORIGIN, patch="", env=None):
        Host.n += 1
        argv = ([origin] if origin is not None else []) + list(args)
        if patch:
            code = ("import os, sys; sys.path.insert(0, %r); import browser_host as h\n%s\nsys.exit(h.main(sys.argv[1:]))"
                    % (BIN, patch))
            cmd = [sys.executable, "-I", "-c", code] + argv
        else:
            cmd = [os.path.join(BIN, "browser-host")] + argv
        e = dict(os.environ)
        e.update(env or {})
        for k, v in list(e.items()):
            if v is None:
                del e[k]
        self.err_path = os.path.join(os.environ["BH_BASE"], "host%d.err" % Host.n)
        self.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=open(self.err_path, "wb"), env=e)
        self.q = queue.Queue()
        self.bad = None
        self.frames = []
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        f = self.p.stdout
        while True:
            h = f.read(4)
            if not h:
                self.q.put(None)
                return
            if len(h) < 4:
                self.bad = "a cut length on stdout: %r" % h
                self.q.put(None)
                return
            n = struct.unpack("=I", h)[0]
            b = f.read(n)
            try:
                assert len(b) == n, "a cut frame"
                obj = json.loads(b)
                assert isinstance(obj, dict), "not an object"
            except Exception as ex:  # noqa: BLE001 (any of these means stdout is not frames only)
                self.bad = "stdout is not frames only (%s): %r" % (ex, b[:200])
                self.q.put(None)
                return
            self.frames.append(obj)
            self.q.put(obj)

    def write(self, b):
        self.p.stdin.write(b)
        self.p.stdin.flush()

    def send(self, obj):
        self.write(frame(obj))

    def recv(self, t=5.0):
        try:
            m = self.q.get(timeout=t)
        except queue.Empty:
            raise AssertionError("the host sent nothing in %ss; stderr: %s" % (t, self.stderr()))
        assert m is not None, "the host's stdout ended (%s); stderr: %s" % (self.bad, self.stderr())
        return m

    def next(self, kind, t=5.0):
        """The next frame of a kind (waiting, cmd, closed, error), skipping `waiting` lists; any other frame fails."""
        while True:
            m = self.recv(t)
            k = m.get("type", "cmd")
            if k == kind:
                return m
            assert k == "waiting", "wanted %s, got %r" % (kind, m)

    def quiet(self, t=0.5, allow_waiting=True):
        """Nothing (but `waiting` lists, when allowed) arrives within t seconds."""
        end = time.time() + t
        while True:
            left = end - time.time()
            if left <= 0:
                return True
            try:
                m = self.q.get(timeout=left)
            except queue.Empty:
                return True
            assert m is not None, "the host's stdout ended; stderr: %s" % self.stderr()
            assert allow_waiting and m.get("type") == "waiting", "unexpected frame: %r" % (m,)

    def hello(self, browser="chrome"):
        self.send({"type": "hello", "browser": browser})
        return self.next("waiting")

    def shared(self, folder, code, hub=None):
        self.send({"type": "shared", "folder": folder, "hub": hub or hub_id(), "origin": "https://site.test", "code": code})

    def live(self):
        wait(lambda: os.path.exists(sock_path()), what="the socket; stderr: " + self.stderr())
        return self

    def alive(self):
        return self.p.poll() is None

    def wait_exit(self, t=10.0):
        try:
            return self.p.wait(timeout=t)
        except subprocess.TimeoutExpired:
            self.p.kill()
            raise AssertionError("the host did not exit; stderr: " + self.stderr())

    def close(self, t=10.0):
        try:
            self.p.stdin.close()
        except BrokenPipeError:
            pass
        return self.wait_exit(t)

    def kill(self):
        if self.alive():
            self.p.kill()
            self.p.wait()

    def stderr(self):
        try:
            return open(self.err_path, encoding="utf-8", errors="replace").read()
        except OSError:
            return ""


class Srv:
    """An MCP server on the host's socket: frames are a 4-byte length (native order) and JSON."""

    def __init__(self, path=None):
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.settimeout(10)
        self.s.connect(path or sock_path())
        self.buf = b""

    def send(self, obj):
        self.s.sendall(frame(obj))

    def _fill(self, n, t):
        self.s.settimeout(t)
        while len(self.buf) < n:
            try:
                b = self.s.recv(1 << 20)
            except socket.timeout:
                return "timeout"
            except (ConnectionResetError, BrokenPipeError):
                return "eof"
            if not b:
                return "eof"
            self.buf += b
        return None

    def recv(self, t=5.0, eof_ok=False):
        r = self._fill(4, t)
        if r is None:
            n = struct.unpack("=I", self.buf[:4])[0]
            r = self._fill(4 + n, t)
        if r == "eof" and eof_ok:
            return None
        assert r is None, "the server got no frame (%s)" % r
        b, self.buf = self.buf[4:4 + n], self.buf[4 + n:]
        obj = json.loads(b)
        assert isinstance(obj, dict)
        return obj

    def quiet(self, t=0.5):
        r = self._fill(4, t)
        assert r == "timeout", "the server got something: %r" % (self.buf[:200] or r)
        return True

    def register(self, folder, browser="chrome", code="abcd", hub=None):
        self.send({"type": "register", "folder": folder, "hub": hub or HUB, "browser": browser, "code": code})
        return self.recv()

    def cmd(self, id, cmd="snapshot", args=None):
        self.send({"id": id, "cmd": cmd, "args": args if args is not None else {}})

    def close(self):
        self.s.close()
