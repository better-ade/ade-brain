"""The hub's searchable memory: Markdown sections in SQLite, with FTS5 keyword search and vectors from a local
Ollama embedding model, ranked together. Files stay the source of truth; this index is rebuilt from them.

Run through bin/brain, which passes the hub's settings as environment variables:
  BRAIN_HUB, BRAIN_PATHS (extra dirs/files, space-separated), BRAIN_OLLAMA_URL, BRAIN_MODEL,
  BRAIN_CHECKOUTS ("<folder>\t<checkout>" lines: only each checkout's .ade/context and .ade/knowledge Markdown, read-only),
  BRAIN_FOLDERS (the hub's folders, one per line: eval's per-folder scores; story BR2, .ade/context/brain.md),
  BRAIN_USER (this person: memory/users/<user>/ only), BRAIN_CONFIRMED (their confirmed file, $(state_dir)/learn/
  confirmed.<user>; read only) and BRAIN_HERE (the folder a search runs in: a folder, root or empty).
Work notes (story BR1a-ii, .ade/context/brain.md): only this person's confirmed, valid notes are indexed, from their
front matter only; bin/brain search rebuilds each from its file, marks it and keeps it to its folder.
"""
import array
import glob
import hashlib
import json
import os
import re
import sqlite3
import stat
import subprocess
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request

# python3 -I leaves this script's folder off sys.path: learncheck (the work-note checks' one home) sits beside it
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
from learncheck import HEX64, WORK_SLUG, parse_work, work_hash  # noqa: E402

HUB = os.environ["BRAIN_HUB"]
USER = os.environ.get("BRAIN_USER", "")
FOLDERS = [f for f in os.environ.get("BRAIN_FOLDERS", "").splitlines() if f]
DB = os.path.join(HUB, ".local", "brain.db")
EVAL_FILE = os.path.join("memory", "brain-eval.md")   # bin/brain eval's questions (hub-relative); never indexed
EVAL_LOG = os.path.join(HUB, ".local", "brain-eval.log")   # one line per eval run; local, never committed
URL = os.environ.get("BRAIN_OLLAMA_URL", "http://localhost:11434").rstrip("/")
MODEL = os.environ.get("BRAIN_MODEL", "nomic-embed-text")
SKIP_DIRS = {".git", ".claude", "_bmad", "_bmad-output", "repos", "node_modules", ".local", "hubs", "templates",
             "personas", "tests", "test", "launchd", "dist", "build", "runs", "vendor", "target"}
EXTS = (".md", ".txt")
PROJECT_DIRS = (".ade/context", ".ade/knowledge")   # the only parts of a code checkout the brain reads (story C4)
MAX_CHUNK = 2000
# A chunk that looks like it holds a secret is never indexed (gitleaks guards commits; this guards the index).
SECRET = re.compile(r"AKIA[0-9A-Z]{16}|(?:secret|password|passwd|token|api[_-]?key)[\w-]*\s*[:=]\s*['\"]?[A-Za-z0-9/+_=-]{16,}"
                    r"|-----BEGIN [A-Z ]*PRIVATE KEY|\bsk-[A-Za-z0-9_-]{20,}|\bghp_[A-Za-z0-9]{30,}|\bxox[abp]-[A-Za-z0-9-]{10,}"
                    r"|\bpat-[a-z0-9]{2,}-[0-9a-f-]{20,}", re.I)


def die(msg, code=2):
    print(f"brain: {msg}", file=sys.stderr)
    sys.exit(code)


def connect():
    os.makedirs(os.path.dirname(DB), exist_ok=True)
    db = sqlite3.connect(DB)
    db.executescript("""
      CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT);
      CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, hash TEXT);
      CREATE TABLE IF NOT EXISTS chunks(id INTEGER PRIMARY KEY, path TEXT, line INTEGER, heading TEXT, text TEXT, vec BLOB);
      CREATE INDEX IF NOT EXISTS chunks_path ON chunks(path);
      CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(heading, text);
    """)
    return db


def sources(conf=None):
    """{display path: absolute path} for the hub's Markdown plus BRAIN_PATHS and the checkouts' context. Never another
    person's file, and under a work/ folder only this person's confirmed, valid notes (story BR1a-ii). A file two walks
    reach (the same file: file_id) is taken once, from the first: the hub, then BRAIN_PATHS in order, then the
    checkouts."""
    out, seen = {}, set()
    conf = confirmed() if conf is None else conf

    def walk(root, rel_to):
        got = {}
        if os.path.isfile(root):
            if root.endswith(EXTS):
                got[display(root, rel_to)] = root
            return got
        for d, dirs, files in os.walk(root):
            dirs[:] = sorted(x for x in dirs if x not in SKIP_DIRS and not x.startswith("."))
            if rel_to == HUB and os.path.relpath(d, HUB) == os.path.join("memory", "users"):   # story L1: this person's only
                dirs[:] = [x for x in dirs if x == USER]
            for f in sorted(files):
                if f.endswith(EXTS):
                    p = os.path.join(d, f)
                    got[display(p, rel_to)] = p
        return got

    def take(got):
        before = set(seen)
        for k, p in got.items():
            key = file_id(p)
            if key not in before:
                out[k] = p
                seen.add(key)

    take(walk(HUB, HUB))
    out.pop(EVAL_FILE, None)   # the eval questions (story BR2) would match themselves
    for pat in os.environ.get("BRAIN_PATHS", "").split():
        # a folder (walked), a file, or a glob such as ~/docs/*.md (matches may contain spaces)
        for p in sorted(glob.glob(os.path.expanduser(pat))) if any(c in pat for c in "*?[") else [os.path.expanduser(pat)]:
            if os.path.exists(p):
                take(walk(os.path.abspath(p), None))
    for line in os.environ.get("BRAIN_CHECKOUTS", "").splitlines():
        folder, _, repo = line.partition("\t")
        if not repo:
            continue
        name = os.path.basename(repo.rstrip(os.sep))
        got = {}
        for sub in PROJECT_DIRS:
            # a missing or unreadable checkout yields nothing: os.walk skips what it cannot list
            for d, dirs, files in os.walk(os.path.join(repo, sub)):
                dirs.sort()
                for f in sorted(files):
                    if f.endswith(".md"):
                        p = os.path.join(d, f)
                        got[f"{folder}: {name}/{os.path.relpath(p, repo)}"] = p
        take(got)
    return {k: p for k, p in out.items() if not others(p) and (not work_note(p) or note_of(p, conf))}


# Whose a file is, and whether it is a work note, is decided by identity, not spelling (story BR1a-ii, fix round): on
# macOS (APFS is case-insensitive) <parent>/HUB/memory is the hub's memory, and realpath keeps the case typed.
_STAT, _UNDER, _PARTS = {}, {}, {}


def file_id(p):
    """The file p names, by identity: (device, inode), links followed; its realpath when it cannot be stat'ed."""
    try:
        st = os.stat(p)
    except (OSError, ValueError):
        return os.path.realpath(p)
    return (st.st_dev, st.st_ino)


def stat_of(p):
    """os.stat(p), links followed, once per run (a walk asks about the same folders again and again); None if it
    fails."""
    if p not in _STAT:
        try:
            _STAT[p] = os.stat(p)
        except (OSError, ValueError):
            _STAT[p] = None
    return _STAT[p]


def same_dir(a, b):
    """True when a and b are the same file (device and inode), however spelled or linked; False when either fails."""
    x, y = stat_of(a), stat_of(b)
    return x is not None and y is not None and os.path.samestat(x, y)


def under_users(d):
    """[(u, parts)]: for each folder from d up to / that is the same folder as <hub>/memory/users, however spelled
    (case, Unicode form) or linked, that folder u and d's parts below it. Cached per folder: one stat per folder per
    run."""
    users = os.path.join(HUB, "memory", "users")
    todo, x = [], d
    while x not in _UNDER:
        todo.append(x)
        up = os.path.dirname(x)
        if up == x:
            break
        x = up
    for x in reversed(todo):
        up = os.path.dirname(x)
        got = [] if up == x else [(u, r + (os.path.basename(x),)) for u, r in _UNDER[up]]
        _UNDER[x] = got + ([(x, ())] if same_dir(x, users) else [])
    return _UNDER[d]


def hub_parts(p):
    """[(u, parts)]: each way p is below <hub>/memory/users, as written and once links are resolved. By identity: a
    folder above p that is the same folder as <hub>/memory/users (under_users). By spelling, as before: p's path below
    the hub's starts with memory/users, case ignored (so a path no longer there is still caught). u is that users
    folder, parts p's parts below it. Identity only adds to the spelling check: it never lets through what that
    drops."""
    if p not in _PARTS:
        out = []
        for q in (os.path.abspath(p), os.path.realpath(p)):
            out += [(u, r + (os.path.basename(q),)) for u, r in under_users(os.path.dirname(q))]
        for q, root in ((os.path.abspath(p), os.path.abspath(HUB)), (os.path.realpath(p), os.path.realpath(HUB))):
            r = os.path.relpath(q, root).split(os.sep)
            if len(r) > 2 and [x.casefold() for x in r[:2]] == ["memory", "users"]:
                out.append((os.path.join(root, r[0], r[1]), tuple(r[2:])))
        _PARTS[p] = out
    return _PARTS[p]


def others(p):
    """True for another person's file: below <hub>/memory/users/ (hub_parts) in a folder that is not this person's
    own, which must be named <user> and be the same folder as <hub>/memory/users/<user> (a stat that fails: not their
    own)."""
    own = os.path.join(HUB, "memory", "users", USER) if USER else None
    return any(len(r) >= 2 and not (own and r[0] == USER and same_dir(os.path.join(u, r[0]), own))
               for u, r in hub_parts(p))


def work_note(p):
    """True for a path in a work folder of anyone's below <hub>/memory/users/ (hub_parts): one named work, case ignored,
    or the same folder as that person's work/."""
    return any(len(r) >= 3 and (r[1].casefold() == "work"
                                or same_dir(os.path.join(u, r[0], r[1]), os.path.join(u, r[0], "work")))
               for u, r in hub_parts(p))


def read_regular(p, errors="strict"):
    """The text of p when it is a regular file (never a link, a folder or a FIFO: opened without following or blocking),
    read as bin/learn reads it (UTF-8, universal newlines), else None: unreadable, or not UTF-8 under errors="strict"."""
    try:
        fd = os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except (OSError, ValueError):
        return None
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return None
        with os.fdopen(fd, encoding="utf-8", errors=errors) as f:
            fd = None
            return f.read()
    except (OSError, ValueError):
        return None
    finally:
        if fd is not None:
            os.close(fd)


def confirmed():
    """The hashes in this person's confirmed file (BRAIN_CONFIRMED), read only (never written, learn.lock never taken).
    Empty, so no work note is indexed or shown, when it is unset or not a readable regular file (fail closed)."""
    p = os.environ.get("BRAIN_CONFIRMED", "")
    text = read_regular(p, "replace") if p and USER else None
    if text is None:
        return set()
    return {h for h in (line.strip().partition(" ")[0] for line in text.split("\n")) if HEX64.fullmatch(h)}


def note_of(p, conf):
    """(slug, front matter) when p is one of this person's work notes that is confirmed now and passes learncheck's checks
    on read: a top-level <YYYYMMDD>-<8 hex>[-n].md in <hub>/memory/users/<user>/work/ (no link on the way), a regular
    file, UTF-8. Else None (fail closed)."""
    if not USER or not conf:
        return None
    work = os.path.join(os.path.realpath(HUB), "memory", "users", USER, "work")
    name = os.path.basename(p)
    if (os.path.realpath(os.path.join(HUB, "memory", "users", USER, "work")) != work or not name.endswith(".md")
            or not WORK_SLUG.fullmatch(name[:-3]) or os.path.islink(p) or os.path.dirname(os.path.realpath(p)) != work):
        return None
    text = read_regular(p)
    if text is None:
        return None
    try:
        fm = parse_work(text, FOLDERS)
    except ValueError:   # learncheck.Invalid
        return None
    slug = name[:-3]
    return (slug, fm) if work_hash(USER, slug, fm) in conf else None


def display(p, rel_to):
    if rel_to and p.startswith(rel_to + os.sep):
        return os.path.relpath(p, rel_to)
    home = os.path.expanduser("~")
    return "~" + p[len(home):] if p.startswith(home + os.sep) else p


def chunks_of(text):
    """Split Markdown into (line, heading, body) sections at headings; long sections split at blank lines."""
    out, head, start, buf = [], "", 1, []

    def flush():
        body = "\n".join(buf).strip()
        if not body and not head:
            return
        while len(body) > MAX_CHUNK:
            cut = body.rfind("\n\n", 0, MAX_CHUNK)
            cut = cut if cut > 0 else MAX_CHUNK
            out.append((start, head, body[:cut].strip()))
            body = body[cut:].strip()
        out.append((start, head, body))

    lines = text.splitlines()
    # YAML front matter (memory files): its name and description title the first section; the block itself is dropped
    first = 0
    if lines and lines[0].strip() == "---" and "---" in [l.strip() for l in lines[1:]]:
        end = [l.strip() for l in lines[1:]].index("---") + 1
        fm = dict(re.match(r"(\w+):\s*(.*)", l).groups() for l in lines[1:end] if re.match(r"\w+:\s*\S", l))
        name, desc = fm.get("name", "").strip('"'), fm.get("description", "").strip('"')
        head = f"{name}: {desc}" if name and desc else name or desc
        first = end + 1
    for i, line in enumerate(lines, 1):
        if i <= first:
            continue
        if re.match(r"#{1,6}\s", line):
            flush()
            head, start, buf = line.lstrip("#").strip(), i, []
        else:
            buf.append(line)
    flush()
    return [c for c in out if not SECRET.search(c[1] + "\n" + c[2])]


class Embedder:
    def __init__(self):
        self.ok, self.why = True, ""

    def __call__(self, texts, prefix):
        if not self.ok or not texts:
            return None
        vecs = []
        try:
            for i in range(0, len(texts), 32):
                body = json.dumps({"model": MODEL, "input": [prefix + t for t in texts[i:i + 32]]}).encode()
                req = urllib.request.Request(URL + "/api/embed", body, {"Content-Type": "application/json"})
                with urllib.request.urlopen(req, timeout=60) as r:
                    vecs += json.load(r)["embeddings"]
        except (urllib.error.URLError, OSError, ValueError, KeyError) as e:
            self.ok, self.why = False, f"Ollama not reachable at {URL} with model {MODEL} ({e.__class__.__name__})"
            return None
        return [normalize(v) for v in vecs]


def normalize(v):
    n = sum(x * x for x in v) ** 0.5 or 1.0
    return array.array("f", (x / n for x in v))


def file_hash(p):
    """sha1 of the file, or None when it cannot be read (it is then skipped, not indexed)."""
    try:
        with open(p, "rb") as f:
            return hashlib.sha1(f.read()).hexdigest()
    except OSError:
        return None


def cmd_index(args):
    db, emb = connect(), Embedder()
    if "--full" in args:
        db.executescript("DELETE FROM files; DELETE FROM chunks; DELETE FROM fts; DELETE FROM meta;")
    conf = confirmed()
    src, known = sources(conf), dict(db.execute("SELECT path, hash FROM files"))
    changed = 0
    for path in set(known) - set(src):
        drop(db, path)
    for path, real in src.items():
        h = file_hash(real)
        if h is None or known.get(path) == h:
            continue
        if work_note(real):   # story BR1a-ii: one section from the front matter only, checked again as it is read
            note = note_of(real, conf)
            if note is None:
                drop(db, path)
                continue
            parts = [(1, work_heading(note[1]), work_text(note[1]))]
            parts = [c for c in parts if not SECRET.search(c[1] + "\n" + c[2])]
        else:
            with open(real, encoding="utf-8", errors="replace") as f:
                parts = chunks_of(f.read())
        drop(db, path)
        for line, head, body in parts:
            cur = db.execute("INSERT INTO chunks(path, line, heading, text) VALUES(?,?,?,?)", (path, line, head, body))
            db.execute("INSERT INTO fts(rowid, heading, text) VALUES(?,?,?)", (cur.lastrowid, head, body))
        db.execute("INSERT INTO files(path, hash) VALUES(?,?)", (path, h))
        changed += 1
    # embed every chunk that has no vector yet (new, changed, or left over from a run without Ollama)
    todo = db.execute("SELECT id, heading, text FROM chunks WHERE vec IS NULL").fetchall()
    vecs = emb([f"{h}\n{t}" for _, h, t in todo], "search_document: ") if todo else []
    if vecs:
        for (cid, _, _), v in zip(todo, vecs):
            db.execute("UPDATE chunks SET vec=? WHERE id=?", (v.tobytes(), cid))
        db.execute("INSERT OR REPLACE INTO meta VALUES('model', ?), ('dim', ?)", (MODEL, str(len(vecs[0]))))
    db.commit()
    n = db.execute("SELECT count(*) FROM chunks").fetchone()[0]
    mode = "keyword + vector" if emb.ok else f"keyword only: {emb.why}"
    print(f"indexed {changed} changed file(s); {n} sections; {mode}")


def drop(db, path):
    ids = [r[0] for r in db.execute("SELECT id FROM chunks WHERE path=?", (path,))]
    db.executemany("DELETE FROM fts WHERE rowid=?", [(i,) for i in ids])
    db.execute("DELETE FROM chunks WHERE path=?", (path,))
    db.execute("DELETE FROM files WHERE path=?", (path,))


def work_heading(fm):
    return f"Work note ({fm['scope']})"


def work_text(fm):
    return f"{fm['note']}\nSource: {fm['source']}"


def search(db, q, n, emb=None):
    """The top n sections for q, best first: keyword (FTS5) and vector ranks merged. bin/brain search and eval use it.
    emb: an Embedder shared across calls (eval), so a failed Ollama turns the vector side off for the rest of the run."""
    ranks = {}
    words = re.findall(r"\w+", q)
    if words:
        match = " OR ".join('"%s"' % w for w in words)
        for r, (cid,) in enumerate(db.execute("SELECT rowid FROM fts WHERE fts MATCH ? ORDER BY bm25(fts) LIMIT 50", (match,))):
            ranks[cid] = ranks.get(cid, 0) + 1 / (60 + r)
    meta = dict(db.execute("SELECT k, v FROM meta"))
    if meta.get("model") == MODEL and db.execute("SELECT 1 FROM chunks WHERE vec IS NOT NULL LIMIT 1").fetchone():
        qv = (emb or Embedder())([q], "search_query: ")
        if qv and str(len(qv[0])) == meta.get("dim"):
            qv, scored = qv[0], []
            for cid, blob in db.execute("SELECT id, vec FROM chunks WHERE vec IS NOT NULL"):
                v = array.array("f")
                v.frombytes(blob)
                scored.append((sum(a * b for a, b in zip(qv, v)), cid))
            for r, (_, cid) in enumerate(sorted(scored, reverse=True)[:50]):
                ranks[cid] = ranks.get(cid, 0) + 1 / (60 + r)
    top = sorted(ranks.items(), key=lambda x: -x[1])[:n]
    rows = []
    for cid, score in top:
        path, line, head, text = db.execute("SELECT path, line, heading, text FROM chunks WHERE id=?", (cid,)).fetchone()
        rows.append({"path": path, "line": line, "heading": head, "score": round(score, 5),
                     "snippet": " ".join(text.split())[:200]})
    return rows


def cmd_search(args):
    as_json = "--json" in args
    args = [a for a in args if a != "--json"]
    n = 8
    if "-n" in args:
        i = args.index("-n")
        try:
            n = int(args[i + 1])
        except (IndexError, ValueError):
            die("-n needs a number")
        del args[i:i + 2]
    q = " ".join(args).strip()
    if not q:
        die("usage: bin/brain search [-n N] [--json] <query>")
    if not os.path.exists(DB):
        die("no index yet: run bin/brain index", 1)
    # search() ranks every section; this filter (story BR1a-ii) asks it for more until n rows survive or the candidates
    # (at most 50 keyword and 50 vector) run out
    db, emb, conf, here = connect(), Embedder(), confirmed(), os.environ.get("BRAIN_HERE", "")
    m = n
    while True:
        got = search(db, q, m, emb)
        rows = [r for r in (shown_row(r, conf, here) for r in got) if r]
        if len(rows) >= n or len(got) < m:
            break
        m = len(got) + 100
    rows = rows[:n]
    if as_json:
        print(json.dumps(rows, indent=1))
        return
    for r in rows:
        mark = r["marker"] + " " if "marker" in r else ""   # first on the line: no heading or path text can put it there
        print(f"{mark}{one_line(r['path'])}:{r['line']}  {one_line(r['heading'])}\n    {one_line(r['snippet'])}")


def one_line(s):
    """s as a text row prints it: each character that is not printable (a control such as a newline, a carriage return
    or an escape, a line or paragraph separator, a format character) as its Python escape, so one row stays one line
    and nothing in it moves the cursor. --json needs none: JSON escapes them."""
    s = str(s)
    if s.isprintable():
        return s
    return "".join(c if c.isprintable() else c.encode("unicode_escape").decode("ascii") for c in s)


def marker_shaped(path):
    """True when path starts like the marker as it is read: NFKC (a fullwidth parenthesis is "("), case ignored, past
    any leading space, control, format character or combining mark."""
    s = unicodedata.normalize("NFKC", path).casefold()
    i = 0
    while i < len(s) and (s[i].isspace() or not s[i].isprintable() or unicodedata.category(s[i])[0] == "M"):
        i += 1
    return s.startswith("(work note", i)


def row_files(path):
    """The files a row's display path can name: hub-relative, ~/..., absolute, or "<folder>: <name>/<rel>" (a checkout)."""
    out = [os.path.expanduser(path) if path.startswith("~") else os.path.join(HUB, path)]
    folder, sep, rest = path.partition(": ")
    for line in os.environ.get("BRAIN_CHECKOUTS", "").splitlines() if sep else []:
        f, _, repo = line.partition("\t")
        name = os.path.basename(repo.rstrip(os.sep))
        if repo and f == folder and rest.startswith(name + "/"):
            out.append(os.path.join(repo, rest[len(name) + 1:]))
    return out


def shown_row(r, conf, here):
    """A search row as bin/brain search shows it, or None. A row naming another person's file, a work/ folder file that
    is no work note confirmed now, or a path that starts like the marker (marker_shaped), never shows. A work note is
    rebuilt from its file (never the index's text), marked,
    and shown only when scoped hub or here (here "root": every scope; empty: hub only)."""
    files = row_files(r["path"])
    if any(others(p) for p in files):
        return None
    if not any(work_note(p) for p in files):
        # a path shaped like the marker would print it first on the line, where only a work note's marker goes
        return None if marker_shaped(r["path"]) else r
    note = next((x for x in (note_of(p, conf) for p in files) if x), None)
    if note is None:
        return None
    fm = note[1]
    if fm["scope"] != "hub" and here != "root" and fm["scope"] != here:
        return None
    return dict(r, heading=work_heading(fm), snippet=" ".join(work_text(fm).split()),
                marker=f"(work note, recorded {fm['first']})")


def eval_rows():
    """(owner rows as (question, expected), agent rows waiting, malformed rows skipped), or None with no eval file."""
    try:
        with open(os.path.join(HUB, EVAL_FILE), encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    except OSError:
        return None
    rows, waiting, skipped = [], 0, 0
    for line in lines:
        line = line.strip()
        if not line.startswith("|"):
            continue
        cells = re.split(r"(?<!\\)\|", line)[1:]   # split on unescaped pipes; a cell's "\|" is a literal pipe
        if cells and not cells[-1].strip():
            cells = cells[:-1]
        cells = [c.strip().replace("\\|", "|") for c in cells]
        if all(c and set(c) <= set("-: ") for c in cells):
            continue   # the separator row
        if [c.lower() for c in cells] == ["question", "expected", "by"]:
            continue   # the header row
        if len(cells) != 3 or not cells[0] or not cells[1] or cells[2].lower() not in ("owner", "agent"):
            skipped += 1
        elif cells[2].lower() == "agent":
            waiting += 1
        else:
            rows.append((cells[0], cells[1]))
    return rows, waiting, skipped


def matches(expected, r):
    """A result matches path, path:<line> (same line) or path#<heading> (heading contains it, case ignored)."""
    m = re.match(r"^(.*):(\d+)$", expected)
    if m:
        return r["path"] == m.group(1) and r["line"] == int(m.group(2))
    path, sep, head = expected.partition("#")
    if sep:
        return r["path"] == path and head.strip().lower() in (r["heading"] or "").lower()
    return r["path"] == expected


def folder_of(expected):
    folders = [f for f in os.environ.get("BRAIN_FOLDERS", "").splitlines() if f]
    hits = [f for f in folders if expected.startswith(f + "/") or expected.startswith(f + ":")]
    return max(hits, key=len) if hits else "(hub)"


def scores(ranks):
    k = len(ranks) or 1
    return {"n": len(ranks), "hit1": round(sum(1 for r in ranks if r and r <= 1) / k, 3),
            "hit5": round(sum(1 for r in ranks if r and r <= 5) / k, 3),
            "mrr": round(sum(1 / r for r in ranks if r) / k, 3)}


def hub_head():
    try:
        out = subprocess.run(["git", "-C", HUB, "rev-parse", "HEAD"], capture_output=True, text=True, timeout=10)
        return out.stdout.strip()[:12] if out.returncode == 0 and out.stdout.strip() else "-"
    except (OSError, subprocess.SubprocessError):
        return "-"


def log_lines():
    try:
        with open(EVAL_LOG, encoding="utf-8", errors="replace") as f:
            return [l.rstrip("\n") for l in f if l.strip()]
    except OSError:
        return []


def cmd_eval(args):
    for a in args:
        if a not in ("--json", "--trend", "--check"):
            die("usage: bin/brain eval [--json | --trend | --check]")
    if "--trend" in args:
        lines = log_lines()[-10:]
        print("\n".join(lines) if lines else "no eval runs yet")
        return
    check = "--check" in args
    got = eval_rows()
    if not got or not got[0]:
        if check:
            return   # nothing to compare: --check is quiet
        waiting = f" (waiting: {got[1]})" if got and got[1] else ""
        die(f"no questions: {EVAL_FILE}{waiting}", 1)
    rows, waiting, skipped = got
    if not os.path.exists(DB):
        die("no index yet: run bin/brain index", 1)
    db = sqlite3.connect("file:%s?mode=ro" % urllib.parse.quote(DB), uri=True)   # read-only: eval never changes the index
    results, by_folder, emb = [], {}, Embedder()   # one embedder: a hung Ollama costs one timeout, not one per question
    for q, expected in rows:
        top = search(db, q, 10, emb)
        rank = next((i for i, r in enumerate(top, 1) if matches(expected, r)), None)
        results.append({"question": q, "expected": expected, "rank": rank,
                        "top": [{"path": r["path"], "line": r["line"], "heading": r["heading"]} for r in top[:3]]})
        by_folder.setdefault(folder_of(expected), []).append(rank)
    db.close()
    total = scores([r["rank"] for r in results])
    prev = log_lines()
    with open(EVAL_LOG, "a", encoding="utf-8") as f:
        f.write("%s %s hit1=%.3f hit5=%.3f mrr=%.3f n=%d\n" % (
            time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), hub_head(), total["hit1"], total["hit5"], total["mrr"],
            total["n"]))
    if check:
        m = re.search(r"\bhit5=([0-9.]+)", prev[-1]) if prev else None
        if m and round(float(m.group(1)) - total["hit5"], 3) > 0.05:
            print("brain eval: hit@5 %.2f -> %.2f (%d questions)" % (float(m.group(1)), total["hit5"], total["n"]))
        return
    misses = [r for r in results if not r["rank"] or r["rank"] > 5]
    folders = {f: scores(v) for f, v in sorted(by_folder.items())}
    if "--json" in args:
        print(json.dumps(dict(total, waiting=waiting, skipped=skipped, folders=folders, misses=misses), indent=1))
        return
    print(f"brain eval: {total['n']} questions; waiting: {waiting}; skipped: {skipped}")
    width = max(len(f) for f in ["overall"] + list(folders))
    for name, s in [("overall", total)] + list(folders.items()):
        print("%-*s  hit@1 %.3f  hit@5 %.3f  mrr %.3f  (%d)" % (width, name, s["hit1"], s["hit5"], s["mrr"], s["n"]))
    if misses:
        print("misses (not in the top 5):")
    for r in misses:   # one_line: as in bin/brain search, a path or heading never breaks a line
        print(f"- {one_line(r['question'])}  (expected {one_line(r['expected'])})")
        for i, t in enumerate(r["top"], 1):
            print(f"    {i}. {one_line(t['path'])}:{t['line']}  {one_line(t['heading'])}")


def cmd_status(_):
    db = connect()
    known = dict(db.execute("SELECT path, hash FROM files"))
    src = sources()
    stale = sum(1 for p, real in src.items() if known.get(p) != file_hash(real))
    meta = dict(db.execute("SELECT k, v FROM meta"))
    one = lambda sql: db.execute(sql).fetchone()[0]
    print(f"files     {len(known)}\nsections  {one('SELECT count(*) FROM chunks')}\n"
          f"embedded  {one('SELECT count(*) FROM chunks WHERE vec IS NOT NULL')}\nstale     {stale}\n"
          f"model     {meta.get('model', '(none yet)')} via {URL}\ndb        {DB}")


if __name__ == "__main__":
    cmds = {"index": cmd_index, "search": cmd_search, "status": cmd_status, "eval": cmd_eval}
    if len(sys.argv) < 2 or sys.argv[1] not in cmds:
        die("usage: bin/brain index [--full] | search [-n N] [--json] <query> | status | eval [--json | --trend | --check]")
    cmds[sys.argv[1]](sys.argv[2:])
