#!/usr/bin/env python3
"""bin/choose's work (story PK1; contract .ade/context/choose.md). Run only by bin/choose, with python3 -I.

  choose.py page <file> <template> <out dir>   check the file, write one page (<date>-<slug>.html), print its path
  choose.py chat <file>                        check the file, print the numbered message (at most 15 lines)
  choose.py text <file>                        check the file, print every text in it, one per line (the secret check)

A refused file: exit 2 and one line on stderr naming the problem; nothing is written. Every value from the file
reaches the page as escaped text, and none reaches the page's script."""
import datetime, html, json, os, re, sys, tempfile, unicodedata

MAX_BYTES = 2 * 1024 * 1024
MAX_OPTIONS = 26
CHAT_LINES = 15
HEX = ('<svg viewBox="0 0 40 44" aria-hidden="true"><path class="poly" '
       'd="M20 2.5 L37.3 12.5 V31.5 L20 41.5 L2.7 31.5 V12.5 Z"/></svg>')


class Bad(Exception):
    pass


def e(s):
    return html.escape(str(s), quote=True)


def one_line(s):
    return " ".join(str(s).split())


def show(v):
    """a value as it is named in a refusal: short, one line"""
    s = json.dumps(v, ensure_ascii=True)
    return s if len(s) <= 24 else s[:23] + "…"


def text(v, what, required=False):
    if v is None and not required:
        return ""
    if not isinstance(v, str) or (required and not v.strip()):
        raise Bad("%s is missing" % what if v is None or isinstance(v, str) else "%s must be text" % what)
    return v


def texts(v, what):
    if v is None:
        return []
    if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
        raise Bad("%s must be a list of texts" % what)
    return v


def flag(v, what):
    if v is None:
        return None
    if not isinstance(v, bool):
        raise Bad("%s must be true or false" % what)
    return v


def load(path):
    try:
        with open(path, "rb") as f:
            raw = f.read(MAX_BYTES + 1)
    except OSError as err:
        raise Bad("cannot read %s (%s)" % (path, err.strerror))
    if len(raw) > MAX_BYTES:
        raise Bad("the file is over 2 MB")

    def no_constant(c):
        raise ValueError("%s is not JSON" % c)
    try:
        d = json.loads(raw.decode("utf-8"), parse_constant=no_constant)
    except UnicodeDecodeError:
        raise Bad("the file is not valid JSON (not UTF-8)")
    except RecursionError:
        raise Bad("the file is not valid JSON for bin/choose (nested too deep)")
    except ValueError as err:
        raise Bad("the file is not valid JSON (%s)" % one_line(err))
    return check(d)


def check(d):
    """the document, checked: every option as a dict of known fields; the recommended one first"""
    if not isinstance(d, dict):
        raise Bad("the file is not valid JSON for bin/choose: it must be one object")
    doc = {"question": text(d.get("question"), "the question", True)}
    doc["title"] = text(d.get("title"), "the title") or doc["question"]
    if d.get("pick") not in ("one", "many"):
        raise Bad('pick must be "one" or "many" (got %s)' % show(d.get("pick")))
    doc["pick"] = d["pick"]
    opts = d.get("options")
    if not isinstance(opts, list):
        raise Bad("options must be a list")
    if len(opts) < 2:
        raise Bad("at least two options are needed (found %d)" % len(opts))
    if len(opts) > MAX_OPTIONS:
        raise Bad("more than %d options (found %d): one letter each" % (MAX_OPTIONS, len(opts)))
    seen, out = set(), []
    for n, o in enumerate(opts, 1):
        if not isinstance(o, dict):
            raise Bad("option %d is not an object" % n)
        oid = o.get("id")
        if not isinstance(oid, str) or not re.fullmatch(r"[A-Z]", oid):
            raise Bad("option %d: the id must be one capital letter (got %s)" % (n, show(oid)))
        if oid in seen:
            raise Bad("option %d: the id %s is used twice" % (n, oid))
        seen.add(oid)
        w = "option " + oid
        opt = {"id": oid, "title": text(o.get("title"), w + ": the title", True),
               "verdict": text(o.get("verdict"), w + ": the verdict"),
               "recommended": bool(flag(o.get("recommended"), w + ": recommended")),
               "pros": texts(o.get("pros"), w + ": pros"), "cons": texts(o.get("cons"), w + ": cons")}
        rows = o.get("rows") if o.get("rows") is not None else []
        if not isinstance(rows, list) or not all(isinstance(r, list) and len(r) == 2 and all(isinstance(x, str) for x in r) for r in rows):
            raise Bad("%s: rows must be a list of [label, value] pairs of text" % w)
        opt["rows"] = rows
        src = o.get("source") if o.get("source") is not None else []
        if not isinstance(src, list):
            raise Bad("%s: source must be a list" % w)
        opt["source"] = []
        for i, s in enumerate(src, 1):
            if not isinstance(s, dict):
                raise Bad("%s: source %d is not an object" % (w, i))
            path = text(s.get("path"), "%s: source %d's path" % (w, i), True)
            if "\n" in path:
                raise Bad("%s: source %d's path is more than one line" % (w, i))
            opt["source"].append({"path": path, "current": text(s.get("current"), "%s: source %d's current" % (w, i)),
                                  "diff": text(s.get("diff"), "%s: source %d's diff" % (w, i), True)})
        # every option with code shows it: an option with no code says so ("code": false)
        if not opt["source"] and flag(o.get("code"), w + ": code") is not False:
            raise Bad('%s has code but no source: give its source, or "code": false when it has none' % w)
        out.append(opt)
    rec = [o["id"] for o in out if o["recommended"]]
    if len(rec) > 1:
        raise Bad("options %s are all recommended: one at most" % ", ".join(rec))
    doc["options"] = [o for o in out if o["recommended"]] + [o for o in out if not o["recommended"]]
    return doc


def slug(s):
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().lower()
    s = re.sub(r"[^a-z0-9]+", "-", s).strip("-")
    if len(s) > 48:
        s = s[:48].rsplit("-", 1)[0] if "-" in s[:48] else s[:48]
    return s or "choice"


def lines(s, kind):
    """a block of code as one span per line; a diff's added and deleted lines marked"""
    out = []
    for ln in s.replace("\r\n", "\n").rstrip("\n").split("\n"):
        c = ""
        if kind == "diff":
            if ln.startswith(("+++", "---", "@@")):
                c = "h"
            elif ln.startswith("+"):
                c = "a"
            elif ln.startswith("-"):
                c = "d"
        out.append('<span%s>%s</span>' % (' class="%s"' % c if c else "", e(ln)))
    return "".join(out)


def card(o, many):
    kind = "checkbox" if many else "radio"
    tag = '<span class="tag">Recommended</span>' if o["recommended"] else ""
    rows = "".join("<div><dt>%s</dt><dd>%s</dd></div>" % (e(a), e(b)) for a, b in o["rows"])
    pc = ""
    if o["pros"] or o["cons"]:
        pc = ('<ul class="pros" aria-label="Pros">%s</ul><ul class="cons" aria-label="Cons">%s</ul>'
              % ("".join("<li>%s</li>" % e(x) for x in o["pros"]), "".join("<li>%s</li>" % e(x) for x in o["cons"])))
    src = ""
    for s in o["source"]:
        src += '<div class="path mono">%s</div>' % e(s["path"])
        if s["current"].strip("\n"):
            src += '<pre class="cur" aria-label="Current lines">%s</pre>' % lines(s["current"], "current")
        src += '<pre class="diff" aria-label="Diff">%s</pre>' % lines(s["diff"], "diff")
    if not src:
        src = '<p class="none">No code in this option.</p>'
    i = e(o["id"])
    return ('<label class="opt">\n<input type="%s" name="pick" value="%s" id="opt-%s">\n'
            '<div class="oh"><div class="hex">%s<span>%s</span></div>\n<div><div class="ot">%s</div>%s</div></div>\n'
            '<p class="verdict">%s</p>\n<dl class="rows">%s</dl>\n<div class="pc">%s</div>\n'
            '<div class="src"><h3>Source</h3>\n%s</div>\n'
            '<div class="pick"><div class="pk"><span class="k">Pick %s <kbd>%s</kbd></span><span class="c">Picked</span></div></div>\n'
            '</label>\n') % (kind, i, i, HEX, i, e(o["title"]), tag, e(o["verdict"]), rows, pc, src, i, i)


def ask(doc):
    ids = sorted(o["id"] for o in doc["options"])
    which = ", ".join(ids[:-1]) + " or " + ids[-1] if len(ids) <= 5 else "press a letter"
    return ("Pick one or more (%s)" if doc["pick"] == "many" else "Pick one (%s)") % which


def page(doc, template, outdir):
    many = doc["pick"] == "many"
    name = "%s-%s.html" % (datetime.date.today().isoformat(), slug(doc["title"]))
    shown = os.path.join(".local", "choices", name)
    lead = ("Pick one or more options: click them, or press their letters." if many else
            "Pick one option: click it, or press its letter.")
    vals = {"TITLE": e(doc["title"]), "QUESTION": e(doc["question"]), "FILE": e(shown), "PICK": e(doc["pick"]),
            "LEAD": e(lead), "ASK": e(ask(doc)), "CARDS": "".join(card(o, many) for o in doc["options"]),
            "NONE": e("pick one or more options first" if many else "pick one option first")}
    try:
        with open(template, encoding="utf-8") as f:
            tpl = f.read()
    except OSError as err:
        print("choose: cannot read the page template %s (%s)" % (template, err.strerror), file=sys.stderr)
        return 1
    # one pass over the template only: a value that holds "{{...}}" is never filled in again
    out = re.sub(r"\{\{([A-Z]+)\}\}", lambda m: vals[m.group(1)], tpl)
    os.makedirs(outdir, mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=outdir, prefix=".choose.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(out)
        dest = os.path.join(outdir, name)
        os.replace(tmp, dest)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    print(dest)
    return 0


def clip(s, n):
    s = one_line("".join(c if c.isprintable() else " " for c in s))
    return s if len(s) <= n else s[: n - 1] + "…"


def chat(doc):
    opts = doc["options"]
    if len(opts) + 2 > CHAT_LINES:
        raise Bad("--chat sends one message of at most %d lines: %d options at most (found %d); use the page"
                  % (CHAT_LINES, CHAT_LINES - 2, len(opts)))
    out = [clip(doc["question"], 500)]
    for o in opts:
        s = "%s. %s%s" % (o["id"], o["title"], " (recommended)" if o["recommended"] else "")
        out.append(clip(s + (": " + o["verdict"] if o["verdict"].strip() else ""), 300))
    out.append("Reply with one or more letters (such as A, C), and a note if you like." if doc["pick"] == "many"
               else "Reply with a letter, and a note if you like.")
    print("\n".join(out))
    return 0


def every_text(v):
    if isinstance(v, str):
        yield v
    elif isinstance(v, list):
        for x in v:
            yield from every_text(x)
    elif isinstance(v, dict):
        for k, x in v.items():
            yield k
            yield from every_text(x)


def main(a):
    done = "nothing written" if a[:1] == ["page"] else "nothing sent"
    try:
        if len(a) == 4 and a[0] == "page":
            return page(load(a[1]), a[2], a[3])
        if len(a) == 2 and a[0] == "chat":
            return chat(load(a[1]))
        if len(a) == 2 and a[0] == "text":
            load(a[1])
            with open(a[1], encoding="utf-8") as f:
                d = json.load(f)
            print("\n".join(every_text(d)))
            return 0
    except Bad as err:
        print("choose: refused: %s; %s" % (err, done), file=sys.stderr)
        return 2
    print("usage: choose.py page <file> <template> <out dir> | chat <file> | text <file>", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
