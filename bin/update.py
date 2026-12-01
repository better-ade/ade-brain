#!/usr/bin/env python3
"""bin/update.py: the plan, the three-way merges and the settings merge of a template update (story U1, ADR 0008,
.ade/context/template-updates.md). bin/update runs it; the release's own copy renders and applies after the yes.

  update.py plan <base> <new> <out> [--apply <worktree> --record <repo> <release> <commit>]
      run in the hub; base and new are git revisions (the old release, the new one). Writes <out>/plan.tsv, one line
      per path: <A|M|D|C>\\t<kind>\\t<path> (added, changed, removed, clash), and <out>/clash/<path> (both sides).
      Exit 0, 3 with a clash, 2 an unsafe path (nothing written). --apply writes the changes into the worktree and
      records .ade/template.json. Also writes <out>/settings.txt (path, sign, where, what: each settings entry the
      release adds +, removes -, changes ~, a conflict !, not applied =) and <out>/yes (reasons that need a yes).
      This command line is a contract: an older bin/update runs a newer release's update.py with it.
  update.py match <newest> <tag>...   the commit on <newest>'s first-parent history (or tag) whose copied files match
      HEAD's most (best_base: ties as it says): prints the tag when one points at it, else the commit id (story U7)
  update.py check <base> <new> [<plan.tsv>]   exit 2 if a release has an unsafe path (.., absolute, .git, a symlink
      out of the hub), or the plan writes a path the update may not (by this hub's own copy: run before the release's)
  update.py notes <from> <new> [<version>]    the release notes in <new>'s CHANGELOG.md after <from>, up to <new>'s
  update.py uncovered <owned-paths>   the paths on stdin no line of the list covers
  update.py owned <owned-paths>       the paths on stdin an update may write
Hub values for the rendered files come from the environment (HUB_NAME, HUB_PERSONA, ... as bin/init wrote them)."""
import copy, json, os, posixpath, re, subprocess, sys, unicodedata

# the owner's, whatever templates/owned-paths says
DENY = ["hub.conf", ".local/**", "journal/**", "memory/**", "STATE.md", "**/STATE.md", "**/memory/**", "repos/**", ".git/**"]
MISSING = object()


def glob_re(g):
    out, i = "", 0
    while i < len(g):
        if g.startswith("**", i): out += ".*"; i += 2
        elif g[i] == "*": out += "[^/]*"; i += 1
        else: out += re.escape(g[i]); i += 1
    return re.compile(out + r"\Z")


def rules_of(text):
    rules = []
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"): continue
        p = line.split()
        if p[0] not in ("copied", "rendered", "settings", "exclude") or len(p) < 2: continue
        rules.append((p[0], p[1].replace("{{SLUG}}", os.environ.get("HUB_PERSONA", "") or "{{SLUG}}"), p[2] if len(p) > 2 else ""))
    return rules


def match(g, path): return bool(glob_re(g).match(path))


def classify(rules, path):
    """(kind, glob, source) for a path the update may write, else None (an unsafe path never)"""
    if unsafe_path(path): return None
    path = posixpath.normpath(path)
    if any(match(g, path) for g in DENY): return None
    if any(k == "exclude" and match(g, path) for k, g, _ in rules): return None
    for k, g, s in rules:
        if k != "exclude" and match(g, path): return (k, g, s)
    return None


def git(*a, inp=None):
    r = subprocess.run(["git"] + list(a), input=inp, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return r.returncode, r.stdout


def blob(rev, path):
    rc, out = git("cat-file", "blob", "%s:%s" % (rev, path))
    return out if rc == 0 else None


class Unsafe(Exception):
    pass


def unsafe_path(p):
    """why a path from a release may not be written, else None: absolute, a . or .. or .git component (however
    spelled: case, the characters HFS+ ignores), a backslash"""
    if not p or p.startswith("/") or "\\" in p or "\0" in p: return "not a plain relative path"
    for c in p.split("/"):
        bare = "".join(x for x in c if unicodedata.category(x) != "Cf").rstrip(" .").lower()
        if c in ("", ".", ".."): return "a '%s' component" % c
        if bare in (".git", "git~1"): return "a .git component"
    return None


def tree(rev, check=False):
    """{path: (mode, sha)} of a revision's files; check: refuse (Unsafe) a path or a symlink that leaves the tree"""
    rc, out = git("ls-tree", "-r", "-z", "--full-tree", rev)
    if rc != 0: raise SystemExit("update: cannot read %s" % rev)
    t = {}
    for e in out.split(b"\0"):
        if not e: continue
        meta, path = e.split(b"\t", 1)
        mode, typ, sha = meta.decode().split()
        p = path.decode("utf-8", "surrogateescape")
        if check:
            why = unsafe_path(p) if typ in ("blob", "commit") else None
            if why: raise Unsafe("%s: %s" % (p, why))
            if mode == "120000":
                rc2, tgt = git("cat-file", "blob", sha); tgt = tgt.decode("utf-8", "surrogateescape")
                to = posixpath.normpath(posixpath.join(posixpath.dirname(p), tgt))
                if tgt.startswith("/") or to == ".." or to.startswith("../") or unsafe_path(to):
                    raise Unsafe("%s: a symlink to %s, outside the hub" % (p, tgt))
        if typ == "blob": t[p] = (mode, sha)
    return t


# --- rendering: bin/init's render(), with the hub's values
def persona_text(rev):
    raw = blob(rev, "personas/%s.md" % os.environ.get("HUB_PERSONA", ""))
    if raw is None: return ""
    n, out = 0, []
    for l in raw.decode().split("\n")[:-1] if raw.endswith(b"\n") else raw.decode().split("\n"):
        if l == "---": n += 1; continue
        if n >= 2: out.append(l)
    s = "".join(l + "\n" for l in out)
    s = s.replace("{{CLIENT}}", os.environ.get("HUB_CLIENT", "")).replace("{{OWNER}}", os.environ.get("HUB_OWNER", ""))
    return s.rstrip("\n")


def render(text, rev):
    e = lambda k: os.environ.get(k, "")
    key = e("HUB_REMOTE_KEY"); home = os.environ.get("HOME", "")
    if home and key.startswith(home + "/"): key = "~" + key[len(home):]
    remote = "none configured"
    if e("HUB_REMOTE_HOST"):
        remote = (e("HUB_REMOTE_USER") + "@" if e("HUB_REMOTE_USER") else "") + e("HUB_REMOTE_HOST") + " port " + e("HUB_REMOTE_PORT")
        remote += (", key `%s`" % key if e("HUB_REMOTE_KEY") else "") + (", dir `%s`" % e("HUB_REMOTE_DIR") if e("HUB_REMOTE_DIR") else "")
    folders = "".join("- `%s`\n" % f for f in e("UPD_FOLDERS").split())
    vals = [("NAME", e("HUB_NAME")), ("TITLE", e("HUB_PERSONA_TITLE")), ("CLIENT", e("HUB_CLIENT")), ("OWNER", e("HUB_OWNER")),
            ("PERSONA", persona_text(rev)), ("SLUG", e("HUB_PERSONA")), ("MODEL", e("HUB_MODEL") or "inherit"),
            ("REPO_ROWS", ""), ("REMOTE", remote), ("STAGING", e("HUB_STAGING_URL") or "none"),
            ("SECRETS", e("HUB_SECRETS") or "none yet"), ("FOLDER_LIST", folders)]
    for k, v in vals: text = text.replace("{{%s}}" % k, v)
    return text


# --- the settings merge: only the release's own change (base -> new) is applied to the owner's file
HUBP = "<hub>/"


def norm_cmd(c, depth=0):
    """a hook command with only the hub-root prefix made canonical: "$CLAUDE_PROJECT_DIR"/ (and ../ per folder level)
    or the hub's absolute path (UPD_HUB_ROOT, a hub from before story I1). Nothing else: /opt/x/bin/y stays itself."""
    c = c.strip()
    for q in ('"$CLAUDE_PROJECT_DIR"', "$CLAUDE_PROJECT_DIR", '"${CLAUDE_PROJECT_DIR}"', "${CLAUDE_PROJECT_DIR}"):
        pre = q + "/" + "../" * depth
        if c.startswith(pre): return HUBP + c[len(pre):]
    root = os.environ.get("UPD_HUB_ROOT", "").rstrip("/")
    if root and c.startswith(root + "/"): return HUBP + c[len(root) + 1:]
    return c


def is_cmd(h): return isinstance(h, dict) and h.get("type") == "command" and isinstance(h.get("command"), str)


def hook_key(h, depth=0):
    return "cmd:" + norm_cmd(h["command"], depth) if is_cmd(h) else "json:" + json.dumps(h, sort_keys=True)


def hook_norm(h, depth=0):
    """a hook compared by value, its command's hub prefix made canonical"""
    if not is_cmd(h): return h
    x = dict(h); x["command"] = norm_cmd(h["command"], depth); return x


def program(key):
    """the hub script a hook runs (<hub>/bin/x), else None: an owner's tweak of a template hook keeps its program"""
    if not key.startswith("cmd:" + HUBP): return None
    return key[4:].split()[0] if key[4:].split() else None


def show(v): return v if isinstance(v, str) else json.dumps(v, sort_keys=True)


def groups_of(v): return [g for g in v if isinstance(g, dict)] if isinstance(v, list) else []


def flat(groups, depth):
    """{key: (matcher, hook)}: the first hook with each key"""
    d = {}
    for g in groups_of(groups):
        for h in (g.get("hooks") if isinstance(g.get("hooks"), list) else []):
            d.setdefault(hook_key(h, depth), (g.get("matcher", MISSING), h))
    return d


def merge_event(ev, b, o, n, depth, ch):
    bf, nf = flat(b, depth), flat(n, depth)
    groups = copy.deepcopy(groups_of(o)) if o is not MISSING else []
    where = "hooks.%s" % ev
    hooks = lambda g: g["hooks"] if isinstance(g.get("hooks"), list) else []
    cmd = lambda h: show(h.get("command", h)) if isinstance(h, dict) else show(h)
    nh_ = lambda h: hook_norm(h, depth)

    def find(key):   # (group, hook) of the owner's hook with this key
        for g in groups:
            for h in hooks(g):
                if hook_key(h, depth) == key: return g, h
        return None

    def tweak(key):  # the owner's own hook running the same hub script as the template's <key> (its flags edited)
        pr = program(key)
        if pr is None: return None
        for g in groups:
            for h in hooks(g):
                k = hook_key(h, depth)
                if k not in bf and k not in nf and program(k) == pr: return g, h
        return None

    def ngroup(key):
        return next((g for g in groups_of(n) if any(hook_key(h, depth) == key for h in hooks(g))), {})

    def put(matcher, key, hook, after=None):
        if after is not None and after[0].get("matcher", MISSING) == matcher:
            hs = hooks(after[0]); hs.insert(next(i for i, h in enumerate(hs) if h is after[1]) + 1, copy.deepcopy(hook)); return
        same = [g for g in groups if g.get("matcher", MISSING) == matcher]
        tgt = next((g for g in same if any(hook_key(h, depth) in bf for h in hooks(g))), same[0] if same else None)
        if tgt is None:
            tgt = {k: copy.deepcopy(v) for k, v in ngroup(key).items() if k != "hooks"}
            tgt.pop("matcher", None)
            if matcher is not MISSING: tgt["matcher"] = matcher
            groups.append(tgt)
        tgt.setdefault("hooks", []).append(copy.deepcopy(hook))

    drop, replaced, gone = [], {}, set()
    for key, (bm, bh) in bf.items():
        at = find(key); tw = None if at else tweak(key)
        if key in nf:   # the release kept it, maybe changed
            nm, nh = nf[key]
            if (bm, nh_(bh)) == (nm, nh_(nh)): continue
            if at is None and tw is None: continue          # the owner removed it: it stays removed
            g, oh = at or tw; om = g.get("matcher", MISSING)
            if (om, nh_(oh)) == (nm, nh_(nh)): continue
            hook_conf = tw is not None or (nh_(oh) != nh_(bh) and nh_(nh) != nh_(bh))
            match_conf = om != bm and nm != bm
            if hook_conf or match_conf:
                ch.append(("!", where, "your edit of %s is replaced by the release's: %s" % (cmd(oh), cmd(nh))))
            else: ch.append(("~", where, cmd(nh)))
            new_h = copy.deepcopy(nh) if (nh_(nh) != nh_(bh) or hook_conf) else oh
            new_m = nm if (nm != bm) else om
            hs = hooks(g); i = next(j for j, h in enumerate(hs) if h is oh)
            if new_m != om: hs.pop(i); put(new_m, key, new_h)
            else: hs[i] = new_h
        else:           # the release removed it (or replaced it with another command)
            if at is None and tw is None:
                if program(key): gone.add(program(key))       # the owner removed it already
                continue
            g, oh = at or tw
            if at is not None and nh_(oh) == nh_(bh): ch.append(("-", where, cmd(bh)))
            else: ch.append(("!", where, "your edit of %s is removed: the release changes that hook" % cmd(oh)))
            drop.append(oh)
            if program(key): replaced[program(key)] = (g, oh)
    for key, (nm, nh) in nf.items():
        if key in bf or find(key) is not None: continue
        pr = program(key)
        if pr in gone and pr not in replaced:
            ch.append(("=", where, "not added: %s replaces a hook you removed" % cmd(nh))); continue
        put(nm, key, nh, replaced.get(pr))
        ch.append(("+", where, cmd(nh)))
    for oh in drop:
        for g in groups:
            hs = hooks(g); i = next((j for j, h in enumerate(hs) if h is oh), None)
            if i is not None: hs.pop(i); break
    out = [g for g in groups if hooks(g)]
    return out if out else MISSING


def merge_hooks(b, o, n, depth, ch):
    out = {} if not isinstance(o, dict) else copy.deepcopy(o)
    for ev in list(b) + [e for e in n if e not in b]:
        bv, ov, nv = b.get(ev, MISSING), out.get(ev, MISSING), n.get(ev, MISSING)
        if bv == nv: continue
        v = merge_event(ev, bv, ov, nv, depth, ch)
        if v is MISSING: out.pop(ev, None)
        else: out[ev] = v
    return out


def three(where, b, o, n, ch):
    """one value three ways: the release's change unless it is already there; a change the owner made too is a
    conflict, and the release's value is taken (the change needs a yes)"""
    if b == n or o == n: return o
    if o != b: ch.append(("!", where, "yours %s, the release's %s" % (show(o) if o is not MISSING else "(none)", show(n) if n is not MISSING else "(none)")))
    else: ch.append(("~", where, show(n) if n is not MISSING else "(removed)"))
    return n


def strings(v): return isinstance(v, list) and all(isinstance(x, str) for x in v)


def merge_val(where, b, o, n, depth, ch):
    if b == n: return o
    if where == "hooks" and all(isinstance(v, dict) or v is MISSING for v in (b, o, n)):
        r = merge_hooks(b if b is not MISSING else {}, o, n if n is not MISSING else {}, depth, ch)
        return r if (r or o is not MISSING) else MISSING
    if all(isinstance(v, dict) or v is MISSING for v in (b, o, n)) and n is not MISSING:
        bb = b if b is not MISSING else {}
        if o is MISSING and b is not MISSING: oo = {}   # the owner removed it: only the release's additions come in
        else: oo = o if o is not MISSING else {}
        out = dict(oo)
        for k in list(bb) + [k for k in n if k not in bb]:
            v = merge_val((where + "." + k).lstrip("."), bb.get(k, MISSING), oo.get(k, MISSING), n.get(k, MISSING), depth, ch)
            if v is MISSING: out.pop(k, None)
            else: out[k] = v
        return out if (out or o is not MISSING) else MISSING
    if all(strings(v) or v is MISSING for v in (b, o, n)) and n is not MISSING:
        bl, ol, nl = (v if v is not MISSING else [] for v in (b, o, n))
        r = []
        for x in ol:
            if x in bl and x not in nl: ch.append(("-", where, x))
            else: r.append(x)
        for x in nl:
            if x not in bl and x not in r: r.append(x); ch.append(("+", where, x))
        return r if (r or o is not MISSING or b is MISSING) else MISSING
    return three(where, b, o, n, ch)


def settings_delta(b, o, n, depth=0):
    """settings.json three ways: the release's change from b to n applied to the owner's o. An entry the release added
    is added, one it removed is removed, one the owner removed stays removed; the owner's own entries and edits stay,
    unless the release changed the same entry (a conflict: the release's is taken, and it needs a yes). Hooks are the
    same hook by their exact command, its hub-root prefix made canonical (norm_cmd). Returns (merged, changes): each
    change is (sign, where, what), sign + added, - removed, ~ changed, ! a conflict, = not applied."""
    ch = []
    b = b if isinstance(b, dict) else {}; n = n if isinstance(n, dict) else {}
    m = merge_val("", b, o, n, depth, ch)
    m = m if isinstance(m, dict) else {}
    return m, ch


def merge_settings(b, o, n, depth=0): return settings_delta(b, o, n, depth)[0]


# --- the plan
class Plan:
    def __init__(self, out):
        self.out, self.rows, self.files = out, [], {}

    def add(self, st, kind, path, data=None, mode=None):
        self.rows.append((st, kind, path)); self.files[path] = (data, mode)

    def clash(self, kind, path, text):
        self.rows.append(("C", kind, path))
        p = os.path.join(self.out, "clash", path); os.makedirs(os.path.dirname(p), exist_ok=True)
        open(p, "wb").write(text)


def merge3(plan, kind, path, b, o, n, mode, labels):
    """b, o, n: bytes or None (absent). Adds the outcome to the plan."""
    if n == b or o == n: return
    if o == b:
        if n is None: plan.add("D", kind, path)
        else: plan.add("A" if o is None else "M", kind, path, n, mode)
        return
    if b is None or o is None or n is None:
        side = lambda x, w: (b"(%s: no such file)\n" % w.encode()) if x is None else x
        plan.clash(kind, path, b"<<<<<<< this hub\n" + side(o, "this hub") + b"=======\n" + side(n, labels[2]) + b">>>>>>> " + labels[2].encode() + b"\n")
        return
    d = os.path.join(plan.out, "m"); os.makedirs(d, exist_ok=True)
    fs = []
    for i, x in enumerate((o, b, n)):
        f = os.path.join(d, str(i)); open(f, "wb").write(x); fs.append(f)
    r = subprocess.run(["git", "merge-file", "-p", "-L", "this hub", "-L", labels[1], "-L", labels[2]] + fs,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if r.returncode != 0: plan.clash(kind, path, r.stdout or r.stderr)
    elif r.stdout != o: plan.add("M", kind, path, r.stdout, mode)


AGENT_KEYS = ("permissionMode", "hooks", "tools", "disallowedTools", "model", "mcpServers")


def front(raw):
    """a markdown file's front matter, {key: its lines}"""
    if raw is None: return {}
    lines = raw.decode("utf-8", "replace").split("\n")
    if not lines or lines[0].strip() != "---": return {}
    d, k = {}, None
    for l in lines[1:]:
        if l.strip() == "---": break
        m = re.match(r"^([A-Za-z_][\w-]*):", l)
        if m: k = m.group(1); d[k] = l[m.end():].strip()
        elif k: d[k] += "\n" + l
    return d


def inside(root, p):
    """why writing <root>/<p> would leave root (an existing symlink on the way), else None"""
    cur = root
    for c in p.split("/")[:-1]:
        cur = os.path.join(cur, c)
        if os.path.islink(cur): return "%s is a symlink" % cur[len(root) + 1:]
    return None


def jload(x):
    if x is None: return None
    return json.loads(x.decode())


def plan(base, new, out, apply_to=None, record=None):
    os.makedirs(out, exist_ok=True)
    rules = rules_of((blob(new, "templates/owned-paths") or b"").decode())
    if not rules: raise SystemExit("update: the release has no templates/owned-paths")
    labels = ("this hub", "release %s" % (os.environ.get("UPD_BASE_NAME") or os.path.basename(base)),
              "release %s" % (os.environ.get("UPD_NEW_NAME") or os.path.basename(new)))
    bt, nt, ot = tree(base, True), tree(new, True), tree("HEAD")   # before anything is written
    P = Plan(out)
    content = lambda t, rev, p: blob(rev, p) if p in t else None
    # copied
    for p in sorted(set(bt) | set(nt)):
        c = classify(rules, p)
        if not c or c[0] != "copied": continue
        b, n, o = bt.get(p), nt.get(p), ot.get(p)
        sha = lambda x: x[1] if x else None
        if sha(n) == sha(b) or sha(o) == sha(n): continue
        merge3(P, "copied", p, content(bt, base, p), content(ot, "HEAD", p), content(nt, new, p), n[0] if n else None, labels)
    # rendered
    for k, g, src in rules:
        if k != "rendered" or "*" in g or "{{" in g or not src: continue
        if not classify(rules, g): continue
        bs, ns = blob(base, src), blob(new, src)
        if ns is None: continue
        b = render(bs.decode(), base).encode() if bs is not None else None
        merge3(P, "rendered", g, b, blob("HEAD", g), render(ns.decode(), new).encode(), None, labels)
    # the persona agent's front matter decides its permissions and model: a change there needs a yes
    for st, kind, p in P.rows:
        if kind == "rendered" and p.startswith(".claude/agents/") and st in ("A", "M"):
            was, now = front(blob("HEAD", p)), front(P.files[p][0])
            keys = sorted(k for k in set(was) | set(now) if k in AGENT_KEYS and was.get(k) != now.get(k))
            if keys: open(os.path.join(out, "yes"), "a").write("a change to %s (%s)\n" % (p, ", ".join(keys)))
    # settings
    for k, g, src in rules:
        if k != "settings" or not src: continue
        for p in sorted(x for x in ot if match(g, x)):
            if not classify(rules, p): continue
            folder = p[: -len("/.claude/settings.json")] if p.endswith("/.claude/settings.json") else ""
            fill = lambda raw: None if raw is None else raw.replace(b"{{FOLDER}}", folder.encode())
            braw, nraw = fill(blob(base, src)), fill(blob(new, src))
            if braw == nraw: continue   # the release did not change it: the owner's file stays exactly as it is
            try:
                b, o, n = jload(braw), jload(blob("HEAD", p)), jload(nraw)
            except ValueError as e:
                P.clash("settings", p, ("not valid JSON, so it cannot be merged: %s\n" % e).encode()); continue
            if n is None or not isinstance(o, dict): continue
            m, ch = settings_delta(b or {}, o, n, len(folder.split("/")) if folder else 0)
            if m != o: P.add("M", "settings", p, (json.dumps(m, indent=2) + "\n").encode())
            if ch:
                with open(os.path.join(out, "settings.txt"), "a") as f:
                    for sg, w, x in ch: f.write("%s\t%s\t%s\t%s\n" % (p, sg, w, x.replace("\t", " ").replace("\n", " ")))
    # hub.conf: new keys with their defaults; an existing value is never changed
    d, cur = blob(new, "templates/hub.conf.defaults"), blob("HEAD", "hub.conf")
    if d is not None and cur is not None:
        add, com = [], []
        for l in d.decode().splitlines():
            m = re.match(r"^([A-Z][A-Z0-9_]*)=", l)
            if l.startswith("#"): com.append(l)
            elif m:
                if not re.search(r"(?m)^\s*(export\s+)?%s=" % m.group(1), cur.decode()): add += com + [l]
                com = []
            else: com = []
        if add:
            s = cur.decode(); s += ("" if s.endswith("\n") or not s else "\n") + "\n".join(add) + "\n"
            P.add("M", "conf", "hub.conf", s.encode())
    with open(os.path.join(out, "plan.tsv"), "w") as f:
        for r in P.rows: f.write("\t".join(r) + "\n")
    clash = any(r[0] == "C" for r in P.rows)
    if apply_to and not clash:
        for st, kind, p in P.rows:   # every path checked before the first write
            why = unsafe_path(p) or inside(apply_to, p)
            if why: raise Unsafe("%s: %s" % (p, why))
        for st, kind, p in P.rows:
            dst = os.path.join(apply_to, p)
            if st == "D":
                if os.path.lexists(dst): os.remove(dst)
                continue
            data, mode = P.files[p]
            os.makedirs(os.path.dirname(dst) or ".", exist_ok=True)
            keep = os.stat(dst).st_mode & 0o777 if os.path.exists(dst) else 0o644
            if os.path.islink(dst): os.remove(dst)
            if mode == "120000":
                if os.path.lexists(dst): os.remove(dst)
                os.symlink(data.decode("utf-8", "surrogateescape"), dst); continue
            open(dst, "wb").write(data)
            os.chmod(dst, 0o755 if mode == "100755" else (0o644 if mode == "100644" else keep))
        repo, release, commit = record
        tj = os.path.join(apply_to, ".ade", "template.json"); os.makedirs(os.path.dirname(tj), exist_ok=True)
        open(tj, "w").write(json.dumps({"repo": repo, "release": release, "commit": commit}, indent=2) + "\n")
    return 3 if clash else 0


def best_base(newest, tags):
    """the template commit a hub with no .ade/template.json came from (stories U1, U7): every commit on <newest>'s
    first-parent history and every tag, scored by the hub's copied files whose blob is that commit's. The most wins;
    then the fewest copied files the commit has and the hub lacks (a later commit that only adds a file is not the
    hub's); then a tag (a commit after a release that changed none of the hub's files is that release); then the later
    commit. A hub without bin/update.py is never on a commit that has it (review F1). Returns the tag (as given) when
    one points at the winner, else the commit id."""
    rules = rules_of((blob(newest, "templates/owned-paths") or b"").decode())
    ot, kinds = tree("HEAD"), {}
    def copied(p):
        if p not in kinds: kinds[p] = (classify(rules, p) or ("",))[0] == "copied"
        return kinds[p]
    have = {p: sha for p, (m, sha) in ot.items() if copied(p)}
    rc, out = git("rev-list", "--first-parent", "--reverse", newest)
    if rc != 0: raise SystemExit("update: cannot read the history of %s" % newest)
    line = out.decode().split()
    tag_at = {}
    for i, t in enumerate(tags):   # (in version order: a later tag on the same commit wins)
        rc, c = git("rev-parse", "-q", "--verify", t + "^{commit}")
        if rc != 0: raise SystemExit("update: cannot read %s" % t)
        tag_at[c.decode().strip()] = (i, t)
    cands = []   # ((score, -missing, is a tag, position, tag order), name, has bin/update.py)
    def add(n, c, score, missing, upd):
        tg = tag_at.get(c)
        cands.append(((score, -missing, tg is not None, n, tg[0] if tg else -1), tg[1] if tg else c, upd))
    # the line walked once: each commit diffed against its first parent, the counts carried along
    inp = "".join((c if i == 0 else "%s %s" % (c, line[i - 1])) + "\n" for i, c in enumerate(line))
    rc, out = git("diff-tree", "--stdin", "-r", "--root", "--no-renames", "--always", "-z", inp=inp.encode())
    if rc != 0: raise SystemExit("update: cannot read the history of %s" % newest)
    toks, i, n, score, missing, upd = out.split(b"\0"), 0, -1, 0, 0, False
    while i < len(toks):
        t = toks[i]
        if t.startswith(b":"):   # :<old mode> <new mode> <old sha> <new sha> <status>, then the path
            om, nm, osha, nsha = t[1:].decode().split()[:4]
            p = toks[i + 1].decode("utf-8", "surrogateescape"); i += 2
            was = osha if om not in ("000000", "160000") else None
            now = nsha if nm not in ("000000", "160000") else None
            if p == "bin/update.py": upd = now is not None
            if not copied(p): continue
            if p in have: score += (now == have[p]) - (was == have[p])
            else: missing += (now is not None) - (was is not None)
            continue
        if t:   # the next commit's header: the one before is complete
            if n >= 0: add(n, line[n], score, missing, upd)
            n += 1
        i += 1
    if n >= 0: add(n, line[n], score, missing, upd)
    if n + 1 != len(line): raise SystemExit("update: cannot read the history of %s" % newest)
    on_line = set(line)
    for c, (k, t) in tag_at.items():   # a tag off that line (a release branch): scored on its own
        if c in on_line: continue
        tt = tree(t)
        add(-1, c, sum(1 for p, (m, sha) in tt.items() if have.get(p) == sha),
            sum(1 for p in tt if p not in ot and copied(p)), "bin/update.py" in tt)
    ok = [x for x in cands if "bin/update.py" in ot or not x[2]] or cands
    return max(ok, key=lambda x: x[0])[1]


def vkey(v):
    return tuple(int(x) for x in v.split("."))


def main(a):
    if not a: raise SystemExit(__doc__)
    if a[0] == "plan" and len(a) in (4, 10) and (len(a) == 4 or (a[4] == "--apply" and a[6] == "--record")):
        return plan(a[1], a[2], a[3], a[5] if len(a) == 10 else None, a[7:10] if len(a) == 10 else None)
    if a[0] == "match" and len(a) >= 3:
        print(best_base(a[1], a[2:])); return 0
    if a[0] == "check" and len(a) in (3, 4):
        tree(a[1], True); tree(a[2], True)
        if len(a) == 4:   # the plan another update.py made: only paths the update may write (by this hub's rules)
            rules = rules_of((blob(a[2], "templates/owned-paths") or b"").decode())
            for l in open(a[3]).read().splitlines():
                st, kind, p = (l.split("\t") + ["", "", ""])[:3]
                why = unsafe_path(p)
                if not why and not (kind == "conf" and p == "hub.conf") and not classify(rules, p): why = "not a path the update may write"
                if why: raise Unsafe("%s: %s" % (p, why))
        return 0
    if a[0] == "notes" and len(a) in (3, 4):
        ch = (blob(a[2], "CHANGELOG.md") or b"").decode()
        to = a[3] if len(a) == 4 else re.sub(r"^.*/v", "", a[2]); keep, out = False, []
        for l in ch.splitlines():
            m = re.match(r"^## (\d+\.\d+\.\d+)\b", l)
            if m: keep = vkey(a[1]) < vkey(m.group(1)) <= vkey(to)
            elif l.startswith("## "): keep = False
            if keep: out.append(l)
        print("\n".join(out[:60])); return 0
    if a[0] in ("uncovered", "owned") and len(a) == 2:
        rules = rules_of(open(a[1]).read())
        for p in sys.stdin.read().splitlines():
            if not p: continue
            if a[0] == "owned" and classify(rules, p): print(p)
            if a[0] == "uncovered" and not any(match(g, p) for _, g, _ in rules) and not any(match(g, p) for g in DENY): print(p)
        return 0
    raise SystemExit(__doc__)


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Unsafe as e:
        print("update: refused: the release has an unsafe path (nothing written): %s" % e, file=sys.stderr); sys.exit(2)
