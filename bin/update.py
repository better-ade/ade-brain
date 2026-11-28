#!/usr/bin/env python3
"""bin/update.py: the plan, the three-way merges and the settings merge of a template update (story U1, ADR 0008,
.ade/context/template-updates.md). bin/update runs it; the release's own copy renders and applies after the yes.

  update.py plan <base> <new> <out> [--apply <worktree> --record <repo> <release> <commit>]
      run in the hub; base and new are git revisions (the old release, the new one). Writes <out>/plan.tsv, one line
      per path: <A|M|D|C>\\t<kind>\\t<path> (added, changed, removed, clash), and <out>/clash/<path> (both sides).
      Exit 0, or 3 with a clash. --apply writes the changes into the worktree and records .ade/template.json.
  update.py match <newest> <tag>...   the tag whose copied files match HEAD's most (ties: the later tag)
  update.py notes <from> <new>        the release notes in <new>'s CHANGELOG.md after <from>, up to <new>'s
  update.py uncovered <owned-paths>   the paths on stdin no line of the list covers
  update.py owned <owned-paths>       the paths on stdin an update may write
Hub values for the rendered files come from the environment (HUB_NAME, HUB_PERSONA, ... as bin/init wrote them)."""
import copy, json, os, re, subprocess, sys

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
    """(kind, glob, source) for a path the update may write, else None"""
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


def tree(rev):
    rc, out = git("ls-tree", "-r", "-z", "--full-tree", rev)
    if rc != 0: raise SystemExit("update: cannot read %s" % rev)
    t = {}
    for e in out.split(b"\0"):
        if not e: continue
        meta, path = e.split(b"\t", 1)
        mode, typ, sha = meta.decode().split()
        if typ == "blob": t[path.decode("utf-8", "surrogateescape")] = (mode, sha)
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


# --- the settings merge
def hook_key(h):
    if isinstance(h, dict) and h.get("type") == "command" and isinstance(h.get("command"), str):
        # the same hook whatever the hub's path: "$CLAUDE_PROJECT_DIR"/bin/x, "$CLAUDE_PROJECT_DIR"/../../bin/x and a
        # pre-I1 hub's /abs/path/bin/x are all bin/x
        return "cmd:" + re.sub(r"^.*?/bin/", "bin/", h["command"].strip())
    return "json:" + json.dumps(h, sort_keys=True)


def hook_keys(groups):
    return {hook_key(h) for g in (groups if isinstance(groups, list) else []) if isinstance(g, dict)
            for h in (g.get("hooks") if isinstance(g.get("hooks"), list) else [])}


def key3(b, o, n):
    """one key three ways: the release's change unless the owner changed it (the owner's value wins)"""
    if o == b: return n
    return o


def merge_hooks(b, o, n):
    out = {}
    for ev in list(n) + [e for e in o if e not in n]:
        groups = copy.deepcopy(n.get(ev, []))
        if not isinstance(groups, list): groups = []
        known = hook_keys(b.get(ev, [])) | hook_keys(n.get(ev, []))
        for g in (o.get(ev) if isinstance(o.get(ev), list) else []):
            if not isinstance(g, dict): continue
            extra = []
            for h in (g.get("hooks") if isinstance(g.get("hooks"), list) else []):
                if hook_key(h) not in known: extra.append(copy.deepcopy(h)); known.add(hook_key(h))
            if not extra: continue
            tgt = next((x for x in groups if isinstance(x, dict) and x.get("matcher") == g.get("matcher")), None)
            if tgt is None:
                ng = {k: copy.deepcopy(v) for k, v in g.items() if k != "hooks"}; ng["hooks"] = extra; groups.append(ng)
            else:
                tgt.setdefault("hooks", []).extend(extra)
        if groups: out[ev] = groups
    return out


def merge_perms(b, o, n):
    out = {}
    for k in list(o) + [k for k in n if k not in o]:
        bv, ov, nv = b.get(k, MISSING), o.get(k, MISSING), n.get(k, MISSING)
        if isinstance(ov, list) or isinstance(nv, list):
            bl = bv if isinstance(bv, list) else []; ol = ov if isinstance(ov, list) else []; nl = nv if isinstance(nv, list) else []
            r = list(nl)
            for x in ol:
                if x not in bl and x not in r: r.append(x)   # the owner's own entries stay
            if r or nv is not MISSING: out[k] = r
        else:
            v = key3(bv, ov, nv)
            if v is not MISSING: out[k] = v
    return out


def merge_settings(b, o, n):
    """settings.json three ways: the release's hooks and permission entries replace the old release's; entries the
    owner added stay; any other key takes the release's change unless the owner changed it"""
    b = b if isinstance(b, dict) else {}; n = n if isinstance(n, dict) else {}
    out = {}
    for k in list(o) + [k for k in n if k not in o]:
        bv, ov, nv = b.get(k, MISSING), o.get(k, MISSING), n.get(k, MISSING)
        if k in ("hooks", "permissions") and all(isinstance(v, dict) or v is MISSING for v in (bv, ov, nv)):
            d = lambda v: v if isinstance(v, dict) else {}
            v = (merge_hooks if k == "hooks" else merge_perms)(d(bv), d(ov), d(nv))
            if v or nv is not MISSING or ov is not MISSING: out[k] = v
        else:
            v = key3(bv, ov, nv)
            if v is not MISSING: out[k] = v
    return out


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


def jload(x):
    if x is None: return None
    return json.loads(x.decode())


def plan(base, new, out, apply_to=None, record=None):
    os.makedirs(out, exist_ok=True)
    rules = rules_of((blob(new, "templates/owned-paths") or b"").decode())
    if not rules: raise SystemExit("update: the release has no templates/owned-paths")
    labels = ("this hub", "release %s" % os.path.basename(base), "release %s" % os.path.basename(new))
    P = Plan(out); bt, nt, ot = tree(base), tree(new), tree("HEAD")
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
    # settings
    for k, g, src in rules:
        if k != "settings" or not src: continue
        for p in sorted(x for x in ot if match(g, x)):
            if not classify(rules, p): continue
            folder = p[: -len("/.claude/settings.json")] if p.endswith("/.claude/settings.json") else ""
            fill = lambda raw: None if raw is None else raw.replace(b"{{FOLDER}}", folder.encode())
            try:
                b, o, n = jload(fill(blob(base, src))), jload(blob("HEAD", p)), jload(fill(blob(new, src)))
            except ValueError as e:
                P.clash("settings", p, ("not valid JSON, so it cannot be merged: %s\n" % e).encode()); continue
            if n is None or not isinstance(o, dict): continue
            m = merge_settings(b or {}, o, n)
            if m != o: P.add("M", "settings", p, (json.dumps(m, indent=2) + "\n").encode())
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
        for st, kind, p in P.rows:
            dst = os.path.join(apply_to, p)
            if st == "D":
                if os.path.lexists(dst): os.remove(dst)
                continue
            data, mode = P.files[p]
            os.makedirs(os.path.dirname(dst) or ".", exist_ok=True)
            keep = os.stat(dst).st_mode & 0o777 if os.path.exists(dst) else 0o644
            if os.path.islink(dst): os.remove(dst)
            open(dst, "wb").write(data)
            os.chmod(dst, 0o755 if mode == "100755" else (0o644 if mode == "100644" else keep))
        repo, release, commit = record
        tj = os.path.join(apply_to, ".ade", "template.json"); os.makedirs(os.path.dirname(tj), exist_ok=True)
        open(tj, "w").write(json.dumps({"repo": repo, "release": release, "commit": commit}, indent=2) + "\n")
    return 3 if clash else 0


def vkey(v):
    return tuple(int(x) for x in v.split("."))


def main(a):
    if not a: raise SystemExit(__doc__)
    if a[0] == "plan" and len(a) in (4, 10) and (len(a) == 4 or (a[4] == "--apply" and a[6] == "--record")):
        return plan(a[1], a[2], a[3], a[5] if len(a) == 10 else None, a[7:10] if len(a) == 10 else None)
    if a[0] == "match" and len(a) >= 3:
        rules = rules_of((blob(a[1], "templates/owned-paths") or b"").decode())
        ot, best, score = tree("HEAD"), None, -1
        for t in a[2:]:
            tt = tree(t)
            s = sum(1 for p, (m, sha) in tt.items() if (classify(rules, p) or ("",))[0] == "copied" and ot.get(p, ("", ""))[1] == sha)
            if s >= score: best, score = t, s
        print(best); return 0
    if a[0] == "notes" and len(a) == 3:
        ch = (blob(a[2], "CHANGELOG.md") or b"").decode()
        to = re.sub(r"^.*/v", "", a[2]); keep, out = False, []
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
    sys.exit(main(sys.argv[1:]))
