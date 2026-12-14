#!/usr/bin/env python3
"""bin/proactive's work (story PA1; contract .ade/context/proactive.md). Run only by bin/proactive, with python3 -I.

  proactive.py read <claude>              read the connected tools from <claude>'s settled init events, print one per
                                          line (mcp__ names only). Exit 1 and a line on stderr when they did not settle,
                                          a model turn started, or <claude> ended.
  proactive.py show <list>                (tools on stdin) one line per tool, its server, proposed or not, allowed or
                                          new; the list's tools that are not connected; then a summary line
  proactive.py pick <list> [--server S | name...]   (tools on stdin) print the names --allow would add: every
                                          proposed tool, S's proposed tools, or the names given. Exit 2: refused.
  proactive.py drop <list> [name...]      print the names --forget would remove: those given, or the whole list.
  proactive.py ask allow|forget           (names on stdin) print the question, the names grouped by server
  proactive.py write <list> add|remove    (names on stdin) add them to the list or remove them, in one rename

The list is one tool name per line, mode 600, in a folder of mode 700, written under a lock (<list>.lock); a link at any
of the three is refused. A name is
mcp__<server>__<action>; built-in tools have no mcp__ and are never listed."""
import contextlib, fcntl, json, os, re, select, signal, subprocess, sys, tempfile, time

READ_VERBS = ("get", "list", "search", "read", "find", "show", "describe", "count")
WRITE_WORDS = ("send", "create", "update", "delete", "trash", "forward", "reply", "label", "mark", "move", "share",
               "upload", "download", "write", "add", "remove", "set", "start", "stop", "cancel", "trigger", "execute",
               "apply", "merge", "register", "purchase", "request", "complete", "authenticate")
# may write: never proposed, but the person may allow one by name
MAYBE_WRITES = ("insert", "edit", "modify", "replace", "archive", "save", "post", "publish", "clear", "revoke", "invite",
                "approve", "submit", "rename", "copy", "import", "export", "book", "pay", "accept", "decline", "drop",
                "subscribe", "run")
NAME = re.compile(r"mcp__[A-Za-z0-9_.-]{1,250}\Z")
SERVER = re.compile(r"[A-Za-z0-9_.-]{1,250}\Z")
HOOK = {"hooks": {"UserPromptSubmit": [{"hooks": [{"type": "command", "command": "exit 2"}]}]}}
ASK_LIMIT = 3500   # bin/chat ask cuts a longer question
MAX_LINE = 16 * 1024 * 1024


class Refused(Exception):   # exit 2: bad input or refused
    pass


class Exit1(Exception):     # exit 1: nothing listed (not settled, a model turn, claude ended)
    pass


def split(name):
    """(server, action) of a valid tool name, else None."""
    if not isinstance(name, str) or not NAME.match(name):
        return None
    server, sep, action = name[5:].partition("__")
    if not sep or not server or not action:
        return None
    return server, action


def words(action):
    """action's words, lowercased (split on _ - . digits and camelCase)."""
    return [w.lower() for w in re.findall(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])|[0-9]+", action)]


def proposed(name):
    """its first word is a read verb, and no write or maybe-write word is anywhere in it, even inside a word."""
    a = split(name)[1]
    return ("__" not in a and words(a)[:1] and words(a)[0] in READ_VERBS
            and not any(w in a.lower() for w in WRITE_WORDS + MAYBE_WRITES))


def write_word(action):
    """the first write word that is a whole word of action, else None."""
    return next((w for w in words(action) if w in WRITE_WORDS), None)


def shown(s):
    return s if SERVER.match(s or "") else "that name"


def names_in(stream):
    return [n for n in (l.strip() for l in stream) if split(n)]


def no_links(path):
    for p in (os.path.dirname(path), path, path + ".lock"):
        if os.path.islink(p):
            raise Refused("%s is a link: refused, nothing changed" % p)


def load(path):
    no_links(path)
    try:
        with open(path, encoding="utf-8") as f:
            return names_in(f)
    except UnicodeDecodeError:
        raise Refused("the list (%s) is not plain text (bytes that are not UTF-8): refused, nothing changed" % path)
    except FileNotFoundError:
        return []
    except OSError as e:
        raise Refused("could not read the list (%s): %s" % (path, e.strerror))


@contextlib.contextmanager
def locked(path):
    """hold <list>.lock, in the list's own folder (made here), from the read to the rename: one write at a time"""
    no_links(path)
    d = os.path.dirname(path)
    os.makedirs(d, mode=0o700, exist_ok=True)
    os.chmod(d, 0o700)
    try:
        fd = os.open(path + ".lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    except OSError as e:
        raise Refused("could not open the list's lock (%s.lock): %s" % (path, e.strerror))
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def save(path, names):   # under locked(path)
    d = os.path.dirname(path)
    no_links(path)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".tools.")   # mode 600
    try:
        with os.fdopen(fd, "w") as f:
            f.write("".join(n + "\n" for n in sorted(set(names))))
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def timings():
    """one prompt every 1.5 s; the tools from a settled init at least 5 s in; at most 30 s. The tests' faster
    timings count only under AGENT_PLATFORM_TEST=1."""
    t = [1.5, 5.0, 30.0]
    if os.environ.get("AGENT_PLATFORM_TEST") == "1":
        for i, k in enumerate(("AGENT_PROACTIVE_EVERY", "AGENT_PROACTIVE_MIN", "AGENT_PROACTIVE_CAP")):
            try:
                v = float(os.environ.get(k, ""))
            except ValueError:
                continue
            if 0 < v <= 120:
                t[i] = v
    return t


def exited(pid, secs):
    """wait up to secs for the child pid to end, without reaping it: its id, and so its group's, stays its own. kqueue
    on macOS (its python3 3.9 has no os.waitid), waitid elsewhere. An error (it has ended already) ends the wait."""
    try:
        if hasattr(select, "kqueue"):
            with contextlib.closing(select.kqueue()) as kq:
                kq.control([select.kevent(pid, select.KQ_FILTER_PROC, select.KQ_EV_ADD, select.KQ_NOTE_EXIT)], 1, secs)
            return
        end = time.monotonic() + secs
        while time.monotonic() < end and not os.waitid(os.P_PID, pid, os.WEXITED | os.WNOHANG | os.WNOWAIT):
            time.sleep(0.05)
    except OSError:
        pass


def stop(p):
    """end the run's own process group: SIGTERM, up to 2 s for claude to exit, then SIGKILL to whatever is left of
    the group while claude's id (still unreaped) holds it."""
    try:
        p.stdin.close()
    except (OSError, ValueError):
        pass
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(p.pid, sig)
        except (ProcessLookupError, PermissionError):
            pass
        if sig == signal.SIGTERM:
            exited(p.pid, 2)
    p.wait()


def servers_of(ev):
    """the init's servers and their states, sorted; None when they are not readable"""
    ms = ev.get("mcp_servers", [])
    if not isinstance(ms, list):
        return None
    out = []
    for m in ms:
        if not isinstance(m, dict):
            return None
        out.append((str(m.get("name")), str(m.get("status"))))
    return sorted(out)


def read(claude):
    every, least, cap = timings()
    argv = [claude, "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--no-session-persistence", "--settings", json.dumps(HOOK, separators=(",", ":"))]
    msg = (json.dumps({"type": "user", "message": {"role": "user", "content": "list nothing"}}) + "\n").encode()
    # a signal to this process only marks it: the loop below ends, and stop() is never cut short
    marked = []
    for s in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        if signal.getsignal(s) != signal.SIG_IGN:   # nohup's choice stays
            signal.signal(s, lambda n, frame: marked.append(n))
    signal.signal(signal.SIGCHLD, signal.SIG_DFL)   # inherited as ignored, claude would be reaped before stop()
    try:
        p = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                             start_new_session=True)
    except OSError as e:
        raise Exit1("could not start claude (%s): nothing listed" % e.strerror)
    t0 = time.monotonic()
    fd = p.stdout.fileno()
    buf, prev, sent, waiting, got, turn = b"", None, None, False, None, False
    why = "the connectors did not settle within %g s: nothing listed" % cap
    try:
        while got is None and not turn:
            if marked:
                why = "stopped by a signal: nothing listed"
                break
            now = time.monotonic() - t0
            if now >= cap:
                break
            if not waiting and (sent is None or now - sent >= every):
                try:
                    p.stdin.write(msg)
                    p.stdin.flush()
                except OSError:
                    why = "claude ended before the tools settled: nothing listed"
                    break
                sent, waiting = now, True
            if not select.select([fd], [], [], max(0.0, min(0.1, cap - now)))[0]:
                continue
            chunk = os.read(fd, 65536)
            if not chunk:
                why = "claude ended before the tools settled: nothing listed"
                break
            buf += chunk
            if len(buf) > MAX_LINE:
                why = "an event over %d bytes: nothing listed" % MAX_LINE
                break
            *lines, buf = buf.split(b"\n")
            for line in lines:
                try:
                    ev = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(ev, dict):
                    continue
                t = ev.get("type")
                if t in ("assistant", "stream_event") or (t == "result" and (
                        ev.get("num_turns") not in (0, None) or ev.get("total_cost_usd") not in (0, None))):
                    why = "a model turn started (the blocking hook did not hold): nothing listed"
                    turn = True
                    break
                if t == "result":
                    waiting = False
                elif t == "system" and ev.get("subtype") == "init":
                    at = time.monotonic() - t0
                    ss = servers_of(ev)
                    settled = (ss is not None and at >= least and ss == prev
                               and not any(s == "pending" for _, s in ss))
                    prev = ss
                    if settled:
                        tools = ev.get("tools")
                        got = tools if isinstance(tools, list) else []
                        break
    finally:
        stop(p)
    if got is None or turn:
        raise Exit1(why)
    return sorted({t for t in got if split(t)})


def ask(kind, names):
    by = {}
    for n in names:
        s, a = split(n)
        by.setdefault(s, []).append(a)
    k = len(names)
    noun = "tool" if k == 1 else "tools"
    if kind == "allow":
        head = ("bin/proactive: allow the proactive scan to read with these %d %s? A name that says read is the "
                "tool maker's word, not a proof." % (k, noun))
        tail = "Allow them?"
    else:
        head = "bin/proactive: the proactive scan would no longer read with these %d %s." % (k, noun)
        tail = "Forget them?"
    return "\n".join([head] + ["%s: %s" % (s, ", ".join(sorted(by[s]))) for s in sorted(by)] + [tail])


def main(a):
    cmd = a[0] if a else ""
    if cmd == "read" and len(a) == 2:
        print("\n".join(read(a[1])))
        return 0
    if cmd == "show" and len(a) == 2:
        tools = sorted(set(names_in(sys.stdin)))
        lst = load(a[1])
        on = set(lst)
        out, prop, new = [], 0, 0
        for t in tools:
            p = proposed(t)
            prop += p
            st = "proposed" if p else "not proposed"
            if t in on:
                st += ", allowed"
            elif p and on:
                st += ", new"
                new += 1
            out.append("%s  %s  %s" % (t, split(t)[0], st))
        out += ["%s  %s  allowed, not connected" % (t, split(t)[0]) for t in sorted(on - set(tools))]
        if not tools:
            out.append("no connected tools (built-in tools are never listed)")
        out.append("%d tools from %d servers: %d proposed, %d allowed, %d new"
                   % (len(tools), len({split(t)[0] for t in tools}), prop, len(on), new))
        print("\n".join(out))
        return 0
    if cmd == "pick" and len(a) >= 2:
        tools = set(names_in(sys.stdin))
        on = set(load(a[1]))
        rest = a[2:]
        if rest[:1] == ["--server"]:
            if len(rest) != 2:
                raise Refused("--server takes one server and no names")
            s = rest[1]
            if s not in {split(t)[0] for t in tools}:
                raise Refused("%s is not a connected server: nothing changed" % shown(s))
            want = {t for t in tools if split(t)[0] == s and proposed(t)}
        elif rest:
            for n in rest:
                if n not in tools or not split(n):
                    raise Refused("%s is not one of the connected tools: nothing changed" % shown(n))
                w = write_word(split(n)[1])
                if w:
                    raise Refused("%s has the write word %s: refused, nothing changed" % (n, w))
            want = set(rest)
        else:
            want = {t for t in tools if proposed(t)}
        print("\n".join(sorted(want - on)))
        return 0
    if cmd == "drop" and len(a) >= 2:
        on = set(load(a[1]))
        for n in a[2:]:
            if n not in on:
                raise Refused("%s is not on the list: nothing changed" % shown(n))
        print("\n".join(sorted(set(a[2:]) if a[2:] else on)))
        return 0
    if cmd == "ask" and len(a) == 2 and a[1] in ("allow", "forget"):
        print(ask(a[1], sorted(set(names_in(sys.stdin)))))
        return 0
    if cmd == "write" and len(a) == 3 and a[2] in ("add", "remove"):
        names = set(names_in(sys.stdin))
        with locked(a[1]):
            on = set(load(a[1]))
            new = on | names if a[2] == "add" else on - names
            save(a[1], new)
        k = len(names)
        print("%s %d %s; the list has %d" % ("allowed" if a[2] == "add" else "forgot", k,
                                             "tool" if k == 1 else "tools", len(new)))
        return 0
    sys.stderr.write(__doc__)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Refused as e:
        sys.stderr.write("proactive: %s\n" % e)
        sys.exit(2)
    except Exit1 as e:
        sys.stderr.write("proactive: %s\n" % e)
        sys.exit(1)
