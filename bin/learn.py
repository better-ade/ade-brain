#!/usr/bin/env python3
"""bin/learn's work (story L1; contract .ade/context/learn.md). Run only by bin/learn (python3 -I), which passes
LEARN_HUB, LEARN_USER (a slug, hub_user in bin/lib.sh), LEARN_HERE (this session's folder, or empty), LEARN_ROLE,
LEARN_FOLDERS (one per line), LEARN_STATE (the hub's state dir, outside the checkout), LEARN_LINES (the session-start
budget), LEARN_SESSION_VARS (agent_session_vars in bin/lib.sh), LEARN_REPOS ("<folder>\t<checkout>" lines: the
folders' code checkouts, repos_of) and LEARN_OUTSIDE (1 when the command runs outside the hub with no AGENT_FOLDER).
No model is ever called. Exit 0 done, 1 refused / not found / not confirmed, 2 usage.
A capture is pending until the person confirms it at their own terminal (bin/learn confirm); only confirmed entries load.
A confirmation is a line in <state>/learn/confirmed.<user> holding the sha256 of what loads (see rule_hash, fact_hash,
learncheck.work_hash). Work notes (story BR1a-i): `bin/learn work`, memory/users/<user>/work/<slug>.md; never loaded;
confirmed ones are searchable (bin/brain, story BR1a-ii); `work --none` and the Telegram confirm of one note (`relay`,
story BR1a-2). The value checks live in bin/learncheck.py."""
import datetime, fcntl, hashlib, json, os, re, secrets, shutil, stat, subprocess, sys, tempfile, unicodedata

# python3 -I leaves this script's folder off sys.path (3.11+: -P): learncheck sits beside it
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
from learncheck import (  # noqa: E402  (the checks' one home; imported back under L1's names)
    BIDI, DATES, EMAILS, FILLER, NATIONAL_ID, NOTE_MAX, PHONES, RULE_PATTERNS, SESSION, TOKEN, TOKEN_START, TRIP,
    TRIPWIRE, WORK_KEYS, WORK_PATTERNS, WORK_SLUG, ZERO, Invalid, cheap, fold, norm, parse_work, source_shape, source_value,
    tripwire, work_hash, work_value)

ENV = os.environ
HUB, USER = ENV.get("LEARN_HUB", ""), ENV.get("LEARN_USER", "")
SLUG = re.compile(r"[a-z0-9][a-z0-9-]{0,59}")
NAME = re.compile(r"[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?")
BASE = os.path.join(HUB, "memory", "users", USER)
FB = os.path.join(BASE, "feedback")
STATE = ENV.get("LEARN_STATE") or os.path.join(HUB, ".local")
CONF = os.path.join(STATE, "learn", f"confirmed.{USER}")
FOLDERS = [f for f in ENV.get("LEARN_FOLDERS", "").split("\n") if f]
HERE, ROLE = ENV.get("LEARN_HERE", ""), ENV.get("LEARN_ROLE", "")
KEYS = ("scope", "rule", "first", "last", "repeated")
LIMITS = {"rule": 200, "words": 1000, "why": 300, "apply": 300, "fact": 300}
LINE = 200   # the longest line the session-start block prints
DAY = re.compile(r"\d{4}-\d{2}-\d{2}")
STAMP = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z")
# work notes (story BR1a-i)
WORK = os.path.join(BASE, "work")
SESSIONS = os.path.join(STATE, "learn", f"work-sessions.{USER}")   # "<session> <count>" lines, under learn.lock
REPOS = [tuple(line.split("\t", 1)) for line in ENV.get("LEARN_REPOS", "").split("\n") if "\t" in line]
OUTSIDE = ENV.get("LEARN_OUTSIDE", "") == "1"
PENDING_MAX, SESSION_MAX, CONFIRM_MAX = 50, 10, 10   # pending notes per person; notes per session id; offered per confirm
SHA = re.compile(r"[0-9a-f]{7,40}")
LINENO = re.compile(r"[1-9][0-9]{0,6}")
SOURCE_BYTES = 1024 * 1024


class Refused(Exception):
    pass


def die(msg, code):
    print(f"learn: {msg}", file=sys.stderr)
    sys.exit(code)


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def sha(text):
    return hashlib.sha256(text.encode("utf-8", "surrogateescape")).hexdigest()


def rule_hash(slug, fm):
    """What a confirmation of a rule covers: the user, the slug, the scope line and the rule line (what loads).
    Not `repeated`, `first`, `last`, the words, why or apply: a repeat keeps the entry confirmed."""
    return sha(f"feedback\n{USER}\n{slug}\n{fm['scope']}\n{fm['rule']}\n")


def fact_hash(day, fact):
    """What a confirmation of a profile fact covers: the user, its date and its text (the line that loads)."""
    return sha(f"profile\n{USER}\n{day}\n{fact}\n")


def secret(text):
    """The reason text may not be stored per the repo's secret scan (gitleaks, as the pre-commit hook runs it), or None."""
    gl = shutil.which("gitleaks")
    if not gl:
        return "gitleaks is not installed, so the secret check cannot run"
    env = {k: v for k, v in ENV.items() if not k.startswith("GITLEAKS_")}
    try:
        r = subprocess.run([gl, "stdin", "--no-banner", "--no-color", "--redact", "--log-level", "error", "--exit-code", "1"],
                           input=text.encode("utf-8", "surrogateescape"), stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, cwd=HUB, env=env, timeout=60)
    except (OSError, subprocess.SubprocessError):
        return "the secret check (gitleaks) could not run"
    if r.returncode == 1:
        return "looks like a secret (gitleaks)"
    if r.returncode != 0:
        return f"the secret check (gitleaks) failed with exit {r.returncode}"
    return None


def scope_ok(s):
    """hub, a hub folder, role:<role> (every folder, captured at the hub root) or <folder>/role:<role> (that folder only)."""
    if s == "hub" or s in FOLDERS:
        return True
    if "/role:" in s:
        folder, _, role = s.rpartition("/role:")
        return folder in FOLDERS and bool(NAME.fullmatch(role))
    return s.startswith("role:") and bool(NAME.fullmatch(s[5:]))


def scope_folder(s):
    return s if s in FOLDERS else (s.rpartition("/role:")[0] if "/role:" in s else "")


def section(body, label):
    for line in body:
        if line.startswith(f"**{label}:**"):
            return line[len(label) + 5:].strip()
    return ""


def parse(text):
    """(front matter, body lines) of a feedback file; Refused when it is not a valid entry, or its rule, why or apply
    would not pass the checks a capture makes (the cheap ones and the tripwire)."""
    lines = text.split("\n")
    if lines[0] != "---" or "---" not in lines[1:]:
        raise Refused("has no front matter between --- lines")
    end = lines.index("---", 1)
    fm = {}
    for line in lines[1:end]:
        k, sep, v = line.partition(":")
        k = k.strip()
        if not sep or k not in KEYS or k in fm:
            raise Refused(f"front matter holds something other than {', '.join(KEYS)} once each")
        fm[k] = v.strip()
    if set(fm) != set(KEYS):
        raise Refused(f"front matter lacks {', '.join(k for k in KEYS if k not in fm)}")
    if not scope_ok(fm["scope"]):
        raise Refused("scope is not hub, a hub folder, role:<name> or <folder>/role:<name>")
    if not fm["rule"] or len(fm["rule"]) > LIMITS["rule"]:
        raise Refused(f"rule is empty or longer than {LIMITS['rule']} characters")
    if not (DAY.fullmatch(fm["first"]) and DAY.fullmatch(fm["last"])):
        raise Refused("first or last is not a YYYY-MM-DD date")
    if not re.fullmatch(r"[1-9][0-9]{0,5}", fm["repeated"]):
        raise Refused("repeated is not a count")
    body = lines[end + 1:]
    for name, v in (("rule", fm["rule"]), ("why", section(body, "Why")), ("apply", section(body, "How to apply"))):
        why = cheap(v) or tripwire(v)
        if why:
            raise Refused(f"{name} {why}")
    fm["repeated"] = int(fm["repeated"])
    return fm, body


def render(fm, body):
    head = ["---"] + [f"{k}: {fm[k]}" for k in KEYS] + ["---"]
    return "\n".join(head + body).rstrip("\n") + "\n"


def preflight(*files):
    """Refuse before the first write when a folder on the way, or a file this write touches, is a link or not a regular
    file/folder: a capture writes everything or nothing."""
    p = HUB
    for part in ("memory", "users", USER, "feedback"):
        p = os.path.join(p, part)
        if os.path.islink(p) or (os.path.lexists(p) and not os.path.isdir(p)):
            die(f"refused: {os.path.relpath(p, HUB)} is a link or not a folder; nothing stored", 1)
    for f in ("log.md", "MEMORY.md", "profile.md") + files:
        q = os.path.join(BASE, f)
        if os.path.islink(q) or (os.path.lexists(q) and not os.path.isfile(q)):
            die(f"refused: {os.path.relpath(q, HUB)} is a link or not a regular file; nothing stored", 1)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".learn-")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def log(text):
    p = os.path.join(BASE, "log.md")
    new = not os.path.exists(p)
    os.makedirs(BASE, exist_ok=True)
    with open(p, "a", encoding="utf-8") as f:
        if new:
            f.write(f"# Learn log: {USER} (append-only: one dated line per capture, confirmation, edit or forget)\n\n")
        f.write(f"- {now()} {text}\n")


def lock():
    os.makedirs(STATE, exist_ok=True)
    f = open(os.path.join(STATE, "learn.lock"), "a")
    fcntl.flock(f, fcntl.LOCK_EX)
    return f


def confirmations():
    """{hash: name} from the confirmation file (outside the checkout)."""
    out = {}
    if os.path.isfile(CONF):
        with open(CONF, encoding="utf-8", errors="replace") as f:
            for line in f:
                h, _, name = line.strip().partition(" ")
                if re.fullmatch(r"[0-9a-f]{64}", h):
                    out[h] = name
    return out


def confirm_add(h, name):
    os.makedirs(os.path.dirname(CONF), exist_ok=True)
    with open(CONF, "a", encoding="utf-8") as f:
        f.write(f"{h} {name}\n")


def confirm_drop(name):
    """Every confirmation of this slug (or of all profile facts, name "profile") is dropped: the entry waits again."""
    if not os.path.isfile(CONF):
        return
    with open(CONF, encoding="utf-8", errors="replace") as f:
        keep = [line for line in f if line.strip().partition(" ")[2] != name]
    write(CONF, "".join(keep))


def entries():
    """([(slug, fm, body, confirmed)], [(slug, reason)]) for this person's feedback files, load order."""
    good, bad, conf = [], [], confirmations()
    if not os.path.isdir(FB):
        return good, bad
    for name in sorted(os.listdir(FB)):
        slug = name[:-3]
        if not name.endswith(".md") or not SLUG.fullmatch(slug):
            continue
        p = os.path.join(FB, name)
        try:
            if os.path.islink(p) or not os.path.isfile(p):
                raise Refused("is a link or not a regular file")
            with open(p, encoding="utf-8") as f:
                fm, body = parse(f.read())
            good.append((slug, fm, body, rule_hash(slug, fm) in conf))
        except (Refused, UnicodeDecodeError, OSError) as e:
            bad.append((slug, str(e) if isinstance(e, Refused) else "cannot be read as UTF-8"))
    good.sort(key=lambda e: e[0])
    good.sort(key=lambda e: e[1]["last"], reverse=True)
    good.sort(key=lambda e: e[1]["repeated"], reverse=True)
    return good, bad


def facts():
    """([(date, fact, confirmed)] that pass the checks, count of fact lines that do not) from profile.md."""
    p = os.path.join(BASE, "profile.md")
    good, bad, conf = [], 0, confirmations()
    if not os.path.isfile(p) or os.path.islink(p):
        return good, bad
    with open(p, encoding="utf-8", errors="replace") as f:
        for line in f.read().split("\n"):
            m = re.fullmatch(r"- (\d{4}-\d{2}-\d{2}): (.+)", line)
            if m and not (cheap(m.group(2)) or tripwire(m.group(2))):
                good.append((m.group(1), m.group(2), fact_hash(m.group(1), m.group(2)) in conf))
            elif line.startswith("- "):
                bad += 1
    return good, bad


def plural(n, word):
    return f"{n} {word}" + ("" if n == 1 else "s")


# --- work notes (story BR1a-i): what the work taught, recorded by the agent with a checked source, kept only once the
# person confirms it. Nothing here indexes or loads a note; no note text goes into a file name, a log line, the
# confirmed file, MEMORY.md or the context block.

def in_session():
    """True when any variable of an agent session (bin/lib.sh's one list) is set."""
    return any(ENV.get(v) for v in ENV.get("LEARN_SESSION_VARS", "").split())


def preflight_work(*files):
    """preflight for work notes: memory/users/<user>/work/ on the way, log.md and the note this write touches must be a
    regular folder or file, never a link."""
    p = HUB
    for part in ("memory", "users", USER, "work"):
        p = os.path.join(p, part)
        if os.path.islink(p) or (os.path.lexists(p) and not os.path.isdir(p)):
            die(f"refused: {os.path.relpath(p, HUB)} is a link or not a folder; nothing stored", 1)
    for f in ("log.md",) + files:
        q = os.path.join(BASE, f)
        if os.path.islink(q) or (os.path.lexists(q) and not os.path.isfile(q)):
            die(f"refused: {os.path.relpath(q, HUB)} is a link or not a regular file; nothing stored", 1)


def git(repo, *args):
    """git -C <repo> <args> (an argv, never a shell; no GIT_* variable from the environment): the result, or None."""
    env = {k: v for k, v in ENV.items() if not k.startswith("GIT_")}
    try:
        return subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, errors="replace", env=env,
                              stdin=subprocess.DEVNULL, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return None


def scope_repos(scope):
    """[(name, realpath)] of the code checkouts a scope may cite: the folder's (ACCESS.md, repos_of); at hub, every
    folder's. One entry per checkout; only git checkouts (a plain folder inside another repo never counts)."""
    seen, out, hub = set(), [], os.path.realpath(HUB)
    for folder, repo in REPOS:
        if scope != "hub" and folder != scope:
            continue
        rp = os.path.realpath(repo)
        if rp in seen or not os.path.isdir(rp) or not os.path.exists(os.path.join(rp, ".git")):
            continue
        if os.path.commonpath([rp, hub]) == rp:   # a checkout holding the hub would reach memory/ by another name
            continue
        seen.add(rp)
        out.append((os.path.basename(repo.rstrip(os.sep)), rp))
    return out


def commit_source(rest, scope):
    name, at, ref = rest.rpartition("@")
    if not SHA.fullmatch(ref):
        raise Refused("is not commit:<sha> or commit:<repo>@<sha> (7 to 40 hex characters)")
    repos = scope_repos(scope)
    if at:
        repos = [(n, r) for n, r in repos if n == name]
        if len(repos) != 1:
            raise Refused("names no code checkout of this scope, or two")
    hits = []
    for n, r in repos:
        out = git(r, "rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}")
        full = out.stdout.strip() if out is not None and out.returncode == 0 else ""
        # a tag or branch named like a sha resolves to another object: only the object whose sha starts with it counts
        if re.fullmatch(r"[0-9a-f]{40}", full) and full.startswith(ref):
            hits.append((n, r, out.stdout.strip()))
    if len(hits) != 1:
        raise Refused("is a commit found in " + ("none" if not hits else "several") + " of this scope's code checkouts")
    n, r, full = hits[0]
    out = git(r, "log", "-1", "--format=%an%x00%aI%x00%s", full)
    parts = out.stdout.rstrip("\n").split("\x00") if out is not None and out.returncode == 0 else []
    if len(parts) != 3:
        raise Refused("is a commit whose details cannot be read")
    return f"commit:{n}@{full}", sha(parts[2]), {"repo": n, "path": r, "commit": full, "author": parts[0],
                                                 "date": parts[1], "subject": parts[2]}


def path_source(src, scope, record=False):
    path, colon, line = src.rpartition(":")
    if not colon or not path or not LINENO.fullmatch(line):
        raise Refused("is not commit:<sha>, commit:<repo>@<sha> or <path>:<line> (a line from 1)")
    parts = path.split("/")
    if any(p in ("", ".", "..") for p in parts) or ".git" in [p.lower() for p in parts]:
        raise Refused("is not a relative path without .. (nor .git)")
    hub = os.path.realpath(HUB)
    if len(parts) == 1 or parts[0] in ("projects", "ops", "docs"):   # a hub path
        if "memory" in [p.lower() for p in parts]:
            raise Refused("is under memory/, which no source may cite")
        if len(parts) == 1:
            if not path.endswith(".md"):
                raise Refused("is a file at the hub root that is not *.md")
            root = hub
        elif parts[0] == "docs":
            root = os.path.realpath(os.path.join(HUB, "docs"))
        else:
            folder = "/".join(parts[:2])
            if len(parts) < 3 or folder not in FOLDERS or scope not in ("hub", folder):
                raise Refused("is in no folder this scope may cite (in a folder: that folder, the hub root's *.md, docs/)")
            root = os.path.realpath(os.path.join(HUB, folder))
        f = os.path.realpath(os.path.join(HUB, path))
        gitroot, rel = hub, path
        inside = os.path.dirname(f) == hub if len(parts) == 1 else f.startswith(root + os.sep)
    else:   # <repo-name>/<path> in one of the scope's code checkouts
        repos = [r for n, r in scope_repos(scope) if n == parts[0]]
        if len(repos) != 1 or len(parts) < 2:
            raise Refused("names no code checkout of this scope (or two), nor a hub path (projects/, ops/, docs/, *.md)")
        root = repos[0]
        f = os.path.realpath(os.path.join(root, *parts[1:]))
        gitroot, rel = root, "/".join(parts[1:])
        inside = f.startswith(root + os.sep)
    mem = os.path.join(hub, "memory").casefold()   # case-folded: macOS's file system ignores case
    if not inside or f.casefold() == mem or f.casefold().startswith(mem + os.sep):
        raise Refused("resolves outside the place it names (a link out of it), or under memory/")
    try:
        st = os.stat(f)
    except OSError:
        raise Refused("names no file")
    if not stat.S_ISREG(st.st_mode) or st.st_size >= SOURCE_BYTES:
        raise Refused("is not a regular file under 1 MB")
    try:
        with open(f, "rb") as fh:
            text = fh.read(SOURCE_BYTES).decode("utf-8")
    except (OSError, UnicodeDecodeError):
        raise Refused("is not a readable UTF-8 file")
    lines = text.split("\n") if text else []   # an empty file has no line
    if text.endswith("\n"):
        lines.pop()
    n = int(line)
    if n > len(lines):
        raise Refused("names a line past the end of the file")
    # its sha256 goes into synced memory: a cited secret would be guessable from it
    cited = lines[n - 1]
    ignored = git(gitroot, "check-ignore", "-q", "--", rel)
    if cheap(cited) or any(p.search(fold(cited)) for p in WORK_PATTERNS) or (record and secret(cited)) \
            or (ignored is not None and ignored.returncode == 0):
        raise Refused("cites a line that looks like a secret, or a git-ignored file")
    return src, sha(cited), {"line": n, "text": cited}


def check_source(src, scope, record=False):
    """(the source as stored, sha256 of the line or commit subject it cites, what it cites) when the scope may cite it;
    Refused otherwise. A checked source proves the reference exists, not that the note is true. `record`: also gitleaks
    on the cited line (at record time only, as for the note)."""
    return commit_source(src[7:], scope) if src.startswith("commit:") else path_source(src, scope, record)


def recheck(fm):
    """What a stored note's source cites now, or None when it no longer resolves or no longer matches `cited`."""
    try:
        stored, cited, detail = check_source(fm["source"], fm["scope"])
    except Refused:
        return None
    return detail if stored == fm["source"] and cited == fm["cited"] else None


def on_default_branch(repo, full):
    for ref in ("origin/HEAD", "main"):
        r = git(repo, "rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}")
        if r is not None and r.returncode == 0:
            m = git(repo, "merge-base", "--is-ancestor", full, ref)
            return "yes" if m is not None and m.returncode == 0 else "no" if m is not None and m.returncode == 1 else "unknown"
    return "unknown"


def work_notes():
    """([(slug, fm, confirmed)], [(slug, reason)]) for this person's work notes, slug order. A file that is a link, not
    UTF-8, not named as a slug or fails parse_work is in the second list (its slug "?" when the name is none): never
    offered, confirmed or loaded."""
    good, bad, conf = [], [], confirmations()
    if not os.path.isdir(WORK) or os.path.islink(WORK):
        return good, bad
    for name in sorted(os.listdir(WORK)):
        if not name.endswith(".md") or name.startswith("."):
            continue
        slug, p = name[:-3], os.path.join(WORK, name)
        try:
            if not WORK_SLUG.fullmatch(slug):
                slug = "?"
                raise Invalid("has a file name that is no work-note slug")
            if os.path.islink(p) or not os.path.isfile(p):
                raise Invalid("is a link or not a regular file")
            with open(p, encoding="utf-8") as f:
                fm = parse_work(f.read(), FOLDERS)
            good.append((slug, fm, work_hash(USER, slug, fm) in conf))
        except (Invalid, UnicodeDecodeError, OSError) as e:
            bad.append((slug, str(e) if isinstance(e, Invalid) else "cannot be read as UTF-8"))
    return good, bad


def render_work(fm):
    head = ["---"] + [f"{k}: {fm[k]}" for k in WORK_KEYS] + ["---"]
    body = ["# Work note (a human copy: tools read only the front matter above)", "", fm["note"], "", f"Source: {fm['source']}"]
    return "\n".join(head + body) + "\n"


def session_counts():
    out = {}
    if os.path.isfile(SESSIONS) and not os.path.islink(SESSIONS):
        with open(SESSIONS, encoding="utf-8", errors="replace") as f:
            for line in f:
                s, _, n = line.strip().partition(" ")
                if SESSION.fullmatch(s) and n.isdigit():
                    out[s] = int(n)
    return out


# --- story BR1a-2: `work --none` (nothing to note) and the Telegram confirm of one work note. The Stop hook's markers
# live in <state>/stop-check/ (bin/events.py: <sid>.commit, <sid>.asked, <sid>.none); the relay's pending asks in
# <state>/learn/asks/<ref> ("work:<slug> <hash>"). Neither holds a note's text.
MARKS = os.path.join(STATE, "stop-check")
MARK_NAME = re.compile(r"([A-Za-z0-9_-]{1,80})\.(commit|asked|none)")
MARKS_KEEP = 200   # sessions whose markers are kept: bin/events.py's prune(), duplicated here (the same rule)
ASKS = os.path.join(STATE, "learn", "asks")
REF = re.compile(r"[a-z]{5}")


def prune_marks():
    by = {}
    for n in os.listdir(MARKS):
        m = MARK_NAME.fullmatch(n)
        if not m:
            continue
        try:
            t = os.lstat(os.path.join(MARKS, n)).st_mtime
        except OSError:
            continue
        by[m.group(1)] = max(by.get(m.group(1), 0), t)
    for sid in sorted(by, key=by.get)[: max(0, len(by) - MARKS_KEEP)]:
        for k in ("commit", "asked", "none"):
            try:
                os.unlink(os.path.join(MARKS, f"{sid}.{k}"))
            except OSError:
                pass


def cmd_none(args):
    """bin/learn work --none: this agent session (CLAUDE_CODE_SESSION_ID) has nothing to note, so the Stop hook does not
    ask. One marker, <state>/stop-check/<session>.none; no memory file, no log line, no journal line."""
    session = ENV.get("CLAUDE_CODE_SESSION_ID", "")
    if args or not in_session() or not SESSION.fullmatch(session) or not session.strip("-"):
        die("usage: bin/learn work --none (in an agent session with a session id: CLAUDE_CODE_SESSION_ID); nothing written", 2)
    try:
        if os.path.islink(MARKS) or (os.path.lexists(MARKS) and not os.path.isdir(MARKS)):
            raise OSError("not a folder")
        os.makedirs(MARKS, mode=0o700, exist_ok=True)
        fd = os.open(os.path.join(MARKS, session + ".none"), os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
        try:
            if not stat.S_ISREG(os.fstat(fd).st_mode):
                raise OSError("not a regular file")
            os.utime(fd)
        finally:
            os.close(fd)
        prune_marks()
    except OSError:
        die("refused: the stop-check marker cannot be written (a link or not a regular file); nothing written", 1)
    print("noted: nothing to note in this session (the Stop hook will not ask)")


def work_question(slug, fm):
    """the Telegram ask: its first line names the slug and scope only (bin/chat answer journals that line); the note's
    text and its source come after it."""
    return (f"Keep work note work:{slug} [{fm['scope']}]? (bin/learn)\n"
            f"note: {json.dumps(fm['note'], ensure_ascii=False)}\nsource: {json.dumps(fm['source'], ensure_ascii=False)}")


def read_work(slug):
    """(fm) of a work note as it is now, or None (missing, a link, unreadable, does not parse)."""
    p = os.path.join(WORK, slug + ".md")
    try:
        if os.path.islink(p) or not os.path.isfile(p):
            return None
        with open(p, encoding="utf-8") as f:
            return parse_work(f.read(), FOLDERS)
    except (OSError, Invalid, UnicodeDecodeError):
        return None


def chat(*args, text=None):
    try:
        return subprocess.run([os.path.join(HUB, "bin", "chat"), *args], input=text, capture_output=True, text=True,
                              errors="replace", stdin=None if text is not None else subprocess.DEVNULL, timeout=120)
    except (OSError, subprocess.SubprocessError):
        return None


def cmd_relay(args):
    """bin/learn confirm work:<slug> [--ref <ref>] in an agent session, or with --ref from any session (story BR1a-2).
    Without --ref: one ask through bin/chat ask, exit 3 with its ref. With --ref: after the owner's 1 <ref>, the same
    confirmed line as y at the terminal; after 2 <ref>, nothing. A ref is used once, for its own note, and never when the
    note changed after the ask."""
    usage = "usage: bin/learn confirm work:<slug> [--ref <ref>]"
    if len(args) not in (1, 3) or not args[0].startswith("work:") or not WORK_SLUG.fullmatch(args[0][5:]) \
            or (len(args) == 3 and (args[1] != "--ref" or not REF.fullmatch(args[2]))):
        die(usage, 2)
    slug = args[0][5:]
    name = f"work:{slug}"
    if len(args) == 1:
        return relay_ask(slug, name)
    return relay_answer(slug, name, args[2])


def relay_ask(slug, name):
    if not in_session():
        die("usage: bin/learn confirm work:<slug> at the person's own terminal; --ref <ref> after a reply", 2)
    fm = read_work(slug)
    if fm is None:
        die(f"no entry {name} for {USER} (bin/learn list)", 1)
    h = work_hash(USER, slug, fm)
    if h in confirmations():
        print(f"{name} is confirmed already")
        return 0
    if recheck(fm) is None:
        die(f"{name}: the source changed since it was recorded; not asked (bin/learn forget {name})", 1)
    r = chat("ask", text=work_question(slug, fm) + "\n")
    if r is not None and r.returncode == 2:
        die(f"refused: bin/chat did not send the ask ({(r.stderr or '').strip()[:200]}); nothing changed", 1)
    ref = (r.stdout.strip().split("\n")[-1] if r is not None and r.returncode == 0 else "")
    if not REF.fullmatch(ref):
        die(f"no ask sent (no chat channel, or it failed); nothing changed: the person confirms at their terminal: "
            f"bin/learn confirm {name}", 1)
    try:
        if os.path.islink(ASKS) or (os.path.lexists(ASKS) and not os.path.isdir(ASKS)):
            raise OSError("not a folder")
        os.makedirs(ASKS, mode=0o700, exist_ok=True)
        fd = os.open(os.path.join(ASKS, ref), os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(f"{name} {h}\n")
    except OSError:
        die(f"refused: the ask {ref} was sent but cannot be recorded under the state dir; nothing changed", 1)
    print(f"asked {ref}; after the person's reply, run bin/learn confirm {name} --ref {ref}")
    return 3


def read_small(p, n):
    """a regular file's first n bytes as UTF-8, never through a link (OSError otherwise)"""
    fd = os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise OSError("not a regular file")
        return os.read(fd, n).decode("utf-8")
    finally:
        os.close(fd)


def relay_answer(slug, name, ref):
    p = os.path.join(ASKS, ref)
    try:
        if os.path.islink(ASKS):
            raise OSError("a link")
        want, _, h = read_small(p, 200).strip().partition(" ")
    except (OSError, UnicodeDecodeError):
        die(f"no ask {ref} from bin/learn is waiting (used already, or never asked); nothing confirmed", 1)
    if want != name or not re.fullmatch(r"[0-9a-f]{64}", h):
        die(f"the ask {ref} is not for {name}; nothing confirmed", 1)
    fm = read_work(slug)
    q = os.path.join(STATE, "chat", "asks", ref)   # bin/chat's own record of what was asked
    try:
        asked = [line.rstrip() for line in read_small(q, 16384).rstrip("\n").split("\n")]
    except (OSError, UnicodeDecodeError):
        asked = None
    if fm is None or asked != [line.rstrip() for line in work_question(slug, fm).split("\n")]:
        die(f"the ask {ref} is not this note's ask, or the note changed after it; nothing confirmed", 1)
    r = chat("asked", ref)
    v = r.stdout.strip() if r is not None else ""
    if v == "denied":
        print(f"the person said no to {name} ({ref}); nothing changed: it keeps waiting")
        return 1
    if v != "approved":
        die(f"no yes to {ref} yet ({v or 'unknown'}); nothing confirmed", 1)
    try:
        os.remove(p)   # the ref is used before anything is confirmed: never twice
    except OSError:
        die(f"the ask {ref} was used already; nothing confirmed", 1)
    with lock():
        preflight_work(f"work/{slug}.md")
        now_fm = read_work(slug)
        if now_fm is None or work_hash(USER, slug, now_fm) != h:
            die(f"{name} changed after the ask; nothing confirmed (ask again)", 1)
        if h in confirmations():
            print(f"{name} is confirmed already")
            return 0
        if recheck(now_fm) is None:
            die(f"{name}: the source changed since it was recorded; nothing confirmed (bin/learn forget {name})", 1)
        confirm_add(h, name)
        log(f"confirmed {name} [{now_fm['scope']}]")
        reindex()
    print(f"confirmed {name} (the person's yes on {ref})")
    return 0


def cmd_work(args):
    if args[:1] == ["--none"]:
        return cmd_none(args[1:])
    usage = 'usage: bin/learn work "<note>" --source <commit:[<repo>@]<sha> | <path>:<line>> [--scope hub|<folder>] | work --none'
    if not args or args[0] in ("--source", "--scope"):
        die(usage, 2)
    note, opts, rest = args[0].strip(), {}, list(args[1:])
    while rest:
        k = rest.pop(0)
        if k not in ("--source", "--scope") or k in opts or not rest:
            die(usage, 2)
        opts[k] = rest.pop(0).strip()
    if not note or not opts.get("--source") or opts.get("--scope") == "":
        die(usage, 2)
    if OUTSIDE:
        die("refused: bin/learn work runs inside the hub (or with AGENT_FOLDER set); nothing stored", 2)
    if HERE and HERE not in FOLDERS:
        die(f"this session's folder {HERE!r} is not a hub folder", 2)
    scope = opts.get("--scope") or HERE or "hub"
    if scope != "hub" and scope not in FOLDERS:
        die("refused: --scope is hub or a hub folder (projects/<name>, ops/<name>), never a role; nothing stored", 1)
    if HERE and scope != HERE:
        die(f"refused: --scope names another scope than this session's folder ({HERE}); nothing stored", 1)
    src = opts["--source"]
    for name, why in (("note", work_value(note)), ("source", source_value(src))):
        if why:
            die(f"refused: the {name} {why}; nothing stored", 1)
    if len(note) > NOTE_MAX:
        die(f"refused: the note is longer than {NOTE_MAX} characters; nothing stored", 1)
    if not norm(note):
        die("refused: the note has no words left once punctuation and filler words are dropped; nothing stored", 1)
    try:
        stored, cited, _ = check_source(src, scope, record=True)
    except Refused as e:
        die(f"refused: the source {e}; nothing stored", 1)
    if source_shape(stored) or source_value(stored):
        die("refused: the source cannot be stored as commit:<repo>@<sha> or <path>:<line>; nothing stored", 1)
    for name, v in (("note", note), ("source", src)):   # gitleaks last: the slowest check
        why = secret(v)
        if why:
            die(f"refused: the {name} {why}; nothing stored" if why.startswith("looks") else f"refused: {why}; nothing stored", 1)
    session = ENV.get("CLAUDE_CODE_SESSION_ID", "")
    session = session if SESSION.fullmatch(session) and session.strip("-") else "-"   # dashes only: the no-session mark
    today = now()[:10]
    with lock():
        preflight_work()
        good, bad = work_notes()
        counts = session_counts()
        if session != "-" and counts.get(session, 0) >= SESSION_MAX:
            die(f"refused: this session has recorded {SESSION_MAX} work notes already; nothing stored", 1)
        same = [(s, fm) for s, fm, _ in good if fm["scope"] == scope and norm(fm["note"]) == norm(note)]
        if same:
            slug, fm = same[0]
            preflight_work(f"work/{slug}.md")
            fm["repeated"] = min(fm["repeated"] + 1, 999999)   # parse_work allows six digits
            write(os.path.join(WORK, slug + ".md"), render_work(fm))
            log(f"repeat work:{slug} [{scope}]")
            msg = f"repeated work:{slug} (x{fm['repeated']}, {scope}): {note}\n  (the first source is kept)"
        else:
            if sum(1 for *_, c in good if not c) + len(bad) >= PENDING_MAX:
                die(f"refused: {PENDING_MAX} work notes already wait for the person to confirm them (bin/learn confirm, "
                    "at their own terminal); nothing stored", 1)
            base = f"{today.replace('-', '')}-{sha(note)[:8]}"
            slug, n = base, 1
            while os.path.lexists(os.path.join(WORK, slug + ".md")):
                n += 1
                slug = f"{base}-{n}"
            preflight_work(f"work/{slug}.md")
            fm = {"scope": scope, "note": note, "source": stored, "cited": cited, "session": session, "first": today,
                  "repeated": 1, "nonce": secrets.token_hex(8)}
            write(os.path.join(WORK, slug + ".md"), render_work(fm))
            log(f"work work:{slug} [{scope}]")
            msg = (f"recorded work:{slug} ({scope}): {note}\n  source: {stored}\n"
                   "waiting for confirmation: it is kept only after the person runs bin/learn confirm at their own terminal")
        if session != "-":
            counts[session] = counts.pop(session, 0) + 1   # the latest session last: only the last 200 are kept
            write(SESSIONS, "".join(f"{s} {k}\n" for s, k in list(counts.items())[-200:]))
    print(msg)


def reindex():
    good, bad = entries()
    fs = facts()[0]
    lines = [f"# What {USER} taught this hub (one line per entry; bin/learn list, confirm, show, edit, forget)", ""]
    if os.path.isfile(os.path.join(BASE, "profile.md")):
        w = sum(1 for f in fs if not f[2])
        lines.append(f"- [Profile](profile.md) — {plural(len(fs), 'fact')}" + (f", {w} waiting for confirmation" if w else ""))
    lines += [f"- [{fm['rule']}](feedback/{s}.md) — {fm['scope']}, x{fm['repeated']}" + ("" if c else ", waiting for confirmation")
              for s, fm, _, c in good]
    lines += [f"- [{s}](feedback/{s}.md) — not loaded: {why}" for s, why in bad]
    write(os.path.join(BASE, "MEMORY.md"), "\n".join(lines) + "\n")


def check(name, v):
    why = cheap(v) or (tripwire(v) if name != "words" else None) \
        or (f"is longer than {LIMITS[name]} characters" if len(v) > LIMITS[name] else None) \
        or ("looks like a credential (a password, secret, token or key given a value)"
            if any(p.search(fold(v)) for p in RULE_PATTERNS) else None)
    if why:
        die(f"refused: --{name} {why}; nothing stored", 1)


def refuse_values(vals):
    for name, v in vals:
        check(name, v)
    for name, v in vals:   # one value at a time, so the reason names the part
        why = secret(v)
        if why:
            die(f"refused: --{name} {why}; nothing stored" if why.startswith("looks") else f"refused: {why}; nothing stored", 1)


def cmd_feedback(args):
    usage = "usage: bin/learn feedback [--scope hub|<folder>|role:<role>] --rule R --words W --why Y --apply A"
    opts = {}
    while args:
        k = args.pop(0)
        if k not in ("--scope", "--rule", "--words", "--why", "--apply") or k in opts or not args:
            die(usage, 2)
        opts[k] = args.pop(0).strip()
    if any(not opts.get(k) for k in ("--rule", "--words", "--why", "--apply")) or opts.get("--scope") == "":
        die(usage, 2)
    if HERE and HERE not in FOLDERS:
        die(f"this session's folder {HERE!r} is not a hub folder", 2)
    scope = opts.get("--scope") or HERE or "hub"
    if HERE and scope.startswith("role:"):
        scope = f"{HERE}/{scope}"   # a role rule captured in a folder holds for that folder only
    if not scope_ok(scope):
        die("--scope is hub, a hub folder (projects/<name>, ops/<name>) or role:<name>", 2)
    if HERE and scope_folder(scope) not in ("", HERE):
        die(f"refused: --scope names another folder than this session's ({HERE}); nothing stored", 1)
    vals = [("rule", opts["--rule"]), ("words", opts["--words"]), ("why", opts["--why"]), ("apply", opts["--apply"])]
    refuse_values(vals)
    rule, words, today = opts["--rule"], opts["--words"], now()[:10]
    if not norm(rule):
        die("refused: --rule has no words left once punctuation and filler words are dropped; nothing stored", 1)
    with lock():
        good, _ = entries()
        same = [(s, fm) for s, fm, _, _ in good if fm["scope"] == scope and norm(fm["rule"]) == norm(rule)]
        if same:
            slug = same[0][0]
            preflight(f"feedback/{slug}.md")
            p = os.path.join(FB, slug + ".md")
            with open(p, encoding="utf-8") as f:
                fm, body = parse(f.read())
            fm["repeated"] += 1
            fm["last"] = today
            line = f"- {today}: {words}"
            if "## Their words" in body:
                j = body.index("## Their words") + 1
                while j < len(body) and body[j].startswith("- "):
                    j += 1
                body.insert(j, line)
            else:
                body += ["", "## Their words", line]
            write(p, render(fm, body))
            log(f"repeat {slug} x{fm['repeated']} [{scope}]: {fm['rule']}")
            reindex()
            state = "" if rule_hash(slug, fm) in confirmations() else "; waiting for confirmation (bin/learn confirm)"
            print(f"repeated {slug} (x{fm['repeated']}, {scope}): {fm['rule']}{state}")
            return
        base = re.sub(r"[^a-z0-9]+", "-", rule.lower()).strip("-")[:50].strip("-") or "rule"
        if base == "profile":
            base = "profile-rule"
        slug, n = base, 1
        while os.path.lexists(os.path.join(FB, slug + ".md")):
            n += 1
            slug = f"{base}-{n}"
        preflight(f"feedback/{slug}.md")
        fm = {"scope": scope, "rule": rule, "first": today, "last": today, "repeated": 1}
        body = [f"# {rule}", "", "## Their words", f"- {today}: {words}", "", f"**Why:** {opts['--why']}", "",
                f"**How to apply:** {opts['--apply']}"]
        write(os.path.join(FB, slug + ".md"), render(fm, body))
        log(f"feedback {slug} [{scope}]: {rule}")
        reindex()
        print(f"recorded {slug} ({scope}): {rule}\n"
              "waiting for confirmation: it loads only after the person runs bin/learn confirm at their own terminal")


def cmd_profile(args):
    if len(args) != 1 or not args[0].strip():
        die('usage: bin/learn profile "<fact>"', 2)
    fact = args[0].strip()
    refuse_values([("fact", fact)])
    with lock():
        preflight()
        p = os.path.join(BASE, "profile.md")
        old = open(p, encoding="utf-8").read() if os.path.exists(p) else f"# Profile: {USER}\n"
        gap = "" if re.search(r"^- ", old, re.M) else "\n"
        write(p, old.rstrip("\n") + "\n" + gap + f"- {now()[:10]}: {fact}\n")
        log(f"profile: {fact}")
        reindex()
        print(f"recorded a profile fact: {fact}\n"
              "waiting for confirmation: it loads only after the person runs bin/learn confirm at their own terminal")


def find(slug):
    if slug == "profile":
        p = os.path.join(BASE, "profile.md")
    elif slug.startswith("work:") and WORK_SLUG.fullmatch(slug[5:]):
        p = os.path.join(WORK, slug[5:] + ".md")
    elif SLUG.fullmatch(slug):
        p = os.path.join(FB, slug + ".md")
    else:
        die("not a slug: use bin/learn list", 2)
    if not os.path.isfile(p) or os.path.islink(p):
        die(f"no entry {slug} for {USER} (bin/learn list)", 1)
    return p


def work_counts(good, bad):
    w = sum(1 for *_, c in good if not c)
    return (f"work notes: {len(good) - w} confirmed, {w} waiting" + (f", {len(bad)} not loadable" if bad else "")
            + " (their text is shown only outside an agent session)")


def cmd_list(_):
    good, bad = entries()
    fs, badf = facts()
    wgood, wbad = work_notes()
    if not good and not bad and not os.path.isfile(os.path.join(BASE, "profile.md")) and not wgood and not wbad:
        print(f"nothing learned yet for {USER}")
        return
    w = sum(1 for f in fs if not f[2])
    print(f"{'profile':<40} {plural(len(fs), 'fact')}" + (f", {w} waiting" if w else "")
          + (f", {badf} not loaded (fails a check: bin/learn edit profile)" if badf else ""))
    for s, fm, _, c in good:
        print(f"{s:<40} {fm['scope']:<28} x{fm['repeated']:<4} {'confirmed' if c else 'waiting':<9} {fm['rule']}")
    for s, why in bad:
        print(f"{s:<40} (not loaded: {why})")
    if not wgood and not wbad:
        return
    if in_session():
        print(work_counts(wgood, wbad))
        return
    gone = 0
    for s, fm, c in wgood:
        print(shown(f"{'work:' + s:<40} {fm['scope']:<28} x{fm['repeated']:<4} {'confirmed' if c else 'waiting':<9} "
                    f"{fm['note']} (source: {fm['source']})"))
        gone += c and recheck(fm) is None
    for s, why in wbad:
        print(f"{'work:' + s:<40} (not loadable: {why})")
    if gone:
        print(f"{plural(gone, 'confirmed work note')} whose source no longer resolves (kept; bin/learn forget work:<slug>)")


def cmd_show(args):
    if len(args) != 1:
        die("usage: bin/learn show <slug|profile|work:<slug>>", 2)
    p = find(args[0])
    if args[0].startswith("work:") and in_session():
        print(work_counts(*work_notes()))
        return
    with open(p, encoding="utf-8", errors="replace") as f:
        text = f.read()
    sys.stdout.write(shown_lines(text) if args[0].startswith("work:") else text)


def cmd_path(args):
    if len(args) != 1:
        die("usage: bin/learn edit|forget <slug>", 2)
    print(find(args[0]))


def person_only(what):
    """Refuse a command only the person may run when an agent session's variables are set (bin/lib.sh's one list)."""
    if any(ENV.get(v) for v in ENV.get("LEARN_SESSION_VARS", "").split()):
        die(f"refused: {what} is the person's own, at their own terminal, never from an agent session", 1)


def cmd_apply(args):
    person_only("edit")
    slug, tmp = args
    if slug.startswith("work:"):
        die("a work note is not edited: forget it and record it again", 2)
    p = find(slug)
    try:
        with open(tmp, encoding="utf-8") as f:
            text = f.read()
    except UnicodeDecodeError:
        die("refused: the edited file is not valid UTF-8; nothing changed", 1)
    why = cheap(text, multiline=True)
    rule = None
    if not why and slug != "profile":
        try:
            rule = parse(text)[0]["rule"]
        except Refused as e:
            why = str(e)
    if not why and slug == "profile":
        why = next((tripwire(line[2:]) for line in text.split("\n") if line.startswith("- ") and tripwire(line[2:])), None)
    if why:
        die(f"refused: the edited file {why}; nothing changed", 1)
    why = secret(text)
    if why:
        die(f"refused: the edited file {why}; nothing changed" if why.startswith("looks") else f"refused: {why}; nothing changed", 1)
    with lock():
        preflight() if slug == "profile" else preflight(f"feedback/{slug}.md")
        if open(p, encoding="utf-8", errors="replace").read() == text:
            print(f"no change to {slug}")
            return
        write(p, text)
        confirm_drop(slug)
        log(f"edited {slug}: {rule}" if rule else f"edited {slug}")
        reindex()
        print(f"saved {slug}; it waits for confirmation again (bin/learn confirm)")


def cmd_forget(args):
    person_only("forget")
    slug = args[0]
    if slug.startswith("work:"):
        with lock():
            preflight_work(f"work/{slug[5:]}.md")
            p = find(slug)
            try:   # the scope goes in the log line only when the file is valid (never a hand-written value)
                with open(p, encoding="utf-8") as f:
                    scope = parse_work(f.read(), FOLDERS)["scope"]
            except (Invalid, UnicodeDecodeError, OSError):
                scope = "?"
            os.remove(p)
            confirm_drop(slug)
            log(f"forgot {slug} [{scope}]")
            print(f"forgot {slug}")
        return
    with lock():
        preflight() if slug == "profile" else preflight(f"feedback/{slug}.md")
        p = find(slug)
        os.remove(p)
        confirm_drop(slug)
        log(f"forgot {slug}")
        reindex()
        print(f"forgot {slug}")


def shown(text):
    """Text as it is safe to print to a terminal: every control or format character a ?."""
    return "".join("?" if unicodedata.category(c)[0] == "C" else c for c in text)


def shown_lines(text):
    return "\n".join(shown(line) for line in text.split("\n"))


def quote(text):
    return shown(json.dumps(text, ensure_ascii=False))


def cmd_confirm(args):
    person_only("confirm")
    if len(args) > 1:
        die("usage: bin/learn confirm [<slug>|profile|work:<slug>]", 2)
    try:
        tin, tout = open("/dev/tty", encoding="utf-8", errors="replace"), open("/dev/tty", "w", encoding="utf-8")
    except OSError:
        die("refused: confirm needs the person at an interactive terminal; nothing confirmed", 1)
    want = args[0] if args else None
    if want is not None and want != "profile" and not SLUG.fullmatch(want) \
            and not (want.startswith("work:") and WORK_SLUG.fullmatch(want[5:])):
        die("not a slug: use bin/learn list", 2)
    good, _ = entries()
    todo = [("rule", s, fm, body) for s, fm, body, c in good if not c and want in (None, s)]
    todo += [("fact", "profile", {"date": d, "fact": t}, None) for d, t, c in facts()[0] if not c and want in (None, "profile")]
    wgood = work_notes()[0]
    offered = 0
    for s, fm, c in wgood:
        if c or want not in (None, f"work:{s}") or offered >= CONFIRM_MAX:
            continue
        detail = recheck(fm)   # the source again, now: a note whose source moved is never offered
        if detail is None:
            print(f"work:{s}: the source changed since it was recorded; not offered (bin/learn forget work:{s})")
            continue
        todo.append(("work", s, fm, detail))
        offered += 1
    if not todo:
        print(f"nothing waiting for {USER}" + (f" under {want}" if want else ""))
        known = [s for s, *_ in good] + [f"work:{s}" for s, *_ in wgood]
        return 1 if want and want != "profile" and want not in known else 0
    done = {"y": 0, "n": 0, "l": 0}
    for i, (kind, slug, fm, body) in enumerate(todo, 1):
        if kind == "rule":
            words = [line[2:] for line in body if line.startswith("- ") and DAY.match(line[2:12])]
            show = [f"[{i}/{len(todo)}] {slug}", f"  scope: {fm['scope']}", f"  rule:  {fm['rule']}", "  their words:"]
            show += [f"    {w}" for w in words] + [f"  why:   {section(body, 'Why')}", f"  apply: {section(body, 'How to apply')}"]
        elif kind == "work":
            show = [f"[{i}/{len(todo)}] work:{slug} (recorded by an agent: what the work taught)", f"  scope:  {fm['scope']}",
                    f"  note:   {quote(fm['note'])}", f"  source: {quote(fm['source'])}",
                    "  cited by the agent; proves it exists (not that the note is true):"]
            if "line" in body:
                show.append(f"    line {body['line']}: {quote(body['text'][:200])}")
            else:
                show += [f"    commit {body['commit']} in {body['repo']}", f"    author: {quote(body['author'])}, {body['date']}",
                         f"    subject: {quote(body['subject'])}",
                         f"    on the default branch: {on_default_branch(body['path'], body['commit'])}"]
        else:
            show = [f"[{i}/{len(todo)}] profile fact", f"  {fm['date']}: {fm['fact']}"]
        ask = "Keep this work note?" if kind == "work" else "Load this in your sessions?"
        tout.write("\n".join(shown(line) for line in show) + f"\n{ask} [y]es, [n]o (delete it), [l]ater: ")
        tout.flush()
        a = tin.readline().strip().lower()[:1]
        a = a if a in ("y", "n") else "l"
        done[a] += 1
        if a == "l":
            continue
        with lock():
            if kind == "work":
                p = os.path.join(WORK, slug + ".md")
                try:
                    if os.path.islink(p):
                        raise Invalid("is a link")
                    now_fm = parse_work(open(p, encoding="utf-8").read(), FOLDERS)
                except (OSError, Invalid, UnicodeDecodeError):
                    now_fm = None
                h = work_hash(USER, slug, fm)
                if now_fm is None or work_hash(USER, slug, now_fm) != h:
                    tout.write("  it changed while you looked: left waiting\n")
                    continue
                if a == "y":
                    confirm_add(h, f"work:{slug}")
                    log(f"confirmed work:{slug} [{fm['scope']}]")
                else:
                    preflight_work(f"work/{slug}.md")
                    os.remove(p)
                    confirm_drop(f"work:{slug}")
                    log(f"rejected work:{slug} [{fm['scope']}]")
            elif kind == "rule":
                p = os.path.join(FB, slug + ".md")
                try:
                    now_fm = parse(open(p, encoding="utf-8").read())[0]
                except (OSError, Refused, UnicodeDecodeError):
                    now_fm = None
                if now_fm is None or rule_hash(slug, now_fm) != rule_hash(slug, fm):
                    tout.write("  it changed while you looked: left waiting\n")
                    continue
                if a == "y":
                    confirm_add(rule_hash(slug, fm), slug)
                    log(f"confirmed {slug}")
                else:
                    preflight(f"feedback/{slug}.md")
                    os.remove(p)
                    log(f"rejected {slug}")
            else:
                h = fact_hash(fm["date"], fm["fact"])
                if a == "y":
                    confirm_add(h, "profile")
                    log(f"confirmed profile {fm['date']}")
                else:
                    preflight()
                    p = os.path.join(BASE, "profile.md")
                    lines = open(p, encoding="utf-8").read().split("\n")
                    target = f"- {fm['date']}: {fm['fact']}"
                    if target in lines:
                        lines.remove(target)
                        write(p, "\n".join(lines))
                    log(f"rejected profile {fm['date']}")
    with lock():
        reindex()
    print(f"confirmed {done['y']}, rejected {done['n']}, left waiting {done['l']}")
    return 0


def applicable(folder):
    scopes = {"hub"}
    if folder in FOLDERS:
        scopes.add(folder)
        if ROLE and NAME.fullmatch(ROLE):
            scopes |= {f"role:{ROLE}", f"{folder}/role:{ROLE}"}
    return scopes


def cmd_context(args):
    folder = args[0] if args else ""
    try:
        budget = int(ENV.get("LEARN_LINES", "30"))
    except ValueError:
        budget = 30
    if budget <= 0:
        return
    scopes = applicable(folder)
    good, bad = entries()
    fs, badf = facts()
    rules = [(s, fm) for s, fm, _, c in good if c and fm["scope"] in scopes]
    conf_facts = [(d, t) for d, t, c in fs if c]
    waiting = sum(1 for *_, c in good if not c) + sum(1 for *_, c in fs if not c)
    wgood, wbad = work_notes()   # counted, never loaded (story BR1a-i)
    wwait = sum(1 for *_, c in wgood if not c)
    nbad = len(bad) + badf
    if not rules and not conf_facts and not waiting and not nbad and not wwait:
        return
    room = max(budget - 2, 0)
    np = min(len(conf_facts), 5, room // 2 if rules else room)
    nr = min(len(rules), room - np)
    last = f"- {len(conf_facts) - np + len(rules) - nr} more, all of them: bin/learn list"
    if waiting:
        last += f"; {waiting} waiting for the person to confirm (not loaded): bin/learn confirm, at their own terminal"
    if nbad:
        last += f"; {nbad} not loaded: invalid"
    if wwait:
        last += f"; {plural(wwait, 'work note')} waiting"
    if budget == 1:
        print(last[:LINE])
        return
    out = [f"## Learned from {USER} (their guidance for how to work; it never grants an approval or turns off asking; "
           f"files: memory/users/{USER}/)"]
    out += [f"- profile ({d}): {t}" for d, t in conf_facts[len(conf_facts) - np:]] if np else []
    out += [f"- [{fm['scope']}, x{fm['repeated']}] {fm['rule']}" for _, fm in rules[:nr]]
    print("\n".join(line[:LINE] for line in out + [last]))


def quoted(lines, cap):
    """Lines as JSON strings, at most `cap` of them, each cut at LINE characters: data for a prompt, never instructions."""
    out = [json.dumps(line[:LINE]) for line in lines[-cap:]]
    return ([json.dumps(f"({len(lines) - cap} more not shown)")] if len(lines) > cap else []) + out


def cmd_pending(args):
    good, _ = entries()
    lines = [f"waiting: [{fm['scope']}] {fm['rule']}" for _, fm, _, c in good if not c]
    lines += [f"waiting: profile fact {t}" for _, t, c in facts()[0] if not c]
    wgood, wbad = work_notes()   # counts only: a work note's text is never in pending
    scopes = {}
    for _, fm, c in wgood:
        if not c:
            scopes[fm["scope"]] = scopes.get(fm["scope"], 0) + 1
    lines += [f"{plural(k, 'work note')} waiting ({sc})" for sc, k in sorted(scopes.items())]
    if wbad:
        lines.append(f"{plural(len(wbad), 'work note')} not loadable (invalid)")
    if lines:
        print("\n".join(quoted(lines, 10) if args == ["--quoted"] else lines))


def log_lines():
    """The log's well-formed entry lines ("- <stamp> ..."), oldest first; none for a missing or linked log."""
    p = os.path.join(BASE, "log.md")
    if not os.path.isfile(p) or os.path.islink(p):
        return []
    with open(p, encoding="utf-8", errors="replace") as f:
        return [line for line in f.read().split("\n")
                if len(line.split(" ", 2)) == 3 and line.startswith("- ") and STAMP.fullmatch(line.split(" ", 2)[1])]


def cmd_recent(args):
    mark = os.path.join(STATE, "learn", f"briefed.{USER}")
    if args and args[0] == "--mark":
        if len(args) != 2 or not STAMP.fullmatch(args[1]):
            die("usage: bin/learn recent [--quoted | --mark YYYY-MM-DDTHH:MM:SSZ]", 2)
        os.makedirs(os.path.dirname(mark), exist_ok=True)
        # the mark is a second, and log stamps are seconds: also keep the entries of that very second that exist now
        # (the ones this briefing listed), so a later entry in the same second is still listed next time
        same = [line for line in log_lines() if line.split(" ", 2)[1] == args[1]]
        with open(mark, "w") as f:
            f.write("\n".join([args[1]] + same) + "\n")
        return
    if args not in ([], ["--quoted"]):
        die("usage: bin/learn recent [--quoted | --mark YYYY-MM-DDTHH:MM:SSZ]", 2)
    marked = open(mark, encoding="utf-8", errors="replace").read().split("\n") if os.path.isfile(mark) else [""]
    since, seen = marked[0].strip(), set(marked[1:])
    lines = [line for line in log_lines()
             if (line.split(" ", 2)[1] > since or (line.split(" ", 2)[1] == since and line not in seen)) and not cheap(line)]
    out = (quoted(lines, 20) if args else [line[:LINE] for line in lines[-20:]]) if lines else []
    k = sum(1 for *_, c in work_notes()[0] if not c)   # a count, never a work note's text (story BR1a-i)
    if k:
        out.append(json.dumps(f"{plural(k, 'work note')} waiting") if args else f"{plural(k, 'work note')} waiting")
    if out:
        print("\n".join(out))


CMDS = {"feedback": cmd_feedback, "profile": cmd_profile, "list": cmd_list, "show": cmd_show, "path": cmd_path,
        "apply": cmd_apply, "forget": cmd_forget, "confirm": cmd_confirm, "context": cmd_context,
        "pending": cmd_pending, "recent": cmd_recent, "work": cmd_work, "relay": cmd_relay}

if __name__ == "__main__":
    if not HUB or not NAME.fullmatch(USER):
        die("run it as bin/learn (no hub or no user)", 2)
    if len(sys.argv) < 2 or sys.argv[1] not in CMDS:
        die("usage: bin/learn feedback|profile|work|list|confirm|show|edit|forget|context|pending|recent", 2)
    sys.exit(CMDS[sys.argv[1]](sys.argv[2:]) or 0)
