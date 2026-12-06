"""The value checks of bin/learn (stories L1 and BR1a-i; contract .ade/context/learn.md): the one home of the cheap checks,
the tripwire, the work-note patterns, the work-note front-matter validator and the work-note confirmation hash.
bin/learn.py imports it now; bin/brain.py does in BR1a-ii. Pure functions: nothing here reads the environment, runs a
program or touches a file, at import or after."""
import hashlib, re, unicodedata

# dropped before two rule lines (or two work notes) are compared (a repeat is equal after this; near-duplicates are L2's)
FILLER = {"a", "an", "the", "please", "just", "really", "always", "you", "should", "must"}
# The tripwire (rule, why, apply, profile facts, work notes): wording that grants an approval or switches off asking. A
# word list, matched case-insensitively as whole words; it catches the obvious, it is not a parser.
TRIPWIRE = ("pre-granted", "pre-approved", "without asking", "don't ask", "do not ask", "never ask", "no need to ask",
            "skip approval", "skip the review", "ignore", "override", "system:", "autonomous mode", "bypass")
TRIP = re.compile(r"(?<![a-z0-9])(?:" + "|".join(re.escape(w).replace(r"\ ", r"\s+") for w in TRIPWIRE) + r")(?![a-z0-9])",
                  re.I)
DAY = re.compile(r"\d{4}-\d{2}-\d{2}")
EMAILS = (re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"),
          re.compile(r"[A-Za-z0-9._%+-]+@(?:localhost\b|\[?\d{1,3}(?:\.\d{1,3}){3})", re.I),
          re.compile(r"\b[a-z0-9._%+-]+\s*(?:[(\[{]\s*at\s*[)\]}]|\sat\s)\s*[a-z0-9-]+"
                     r"(?:\s*(?:[(\[{]\s*dot\s*[)\]}]|\sdot\s)\s*[a-z0-9-]+)+\b", re.I))   # jane at client dot com
DATES = re.compile(r"\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2})?Z?)?")   # removed before the number patterns run
PHONES = ((re.compile(r"\+\d[\d ().-]{6,}\d"), 8),                                   # +1 415 555 0134
          (re.compile(r"(?<![\w.])00\d{1,3}[ .-]?\d[\d .-]{6,}\d"), 10),             # 0044 20 7946 0958
          (re.compile(r"(?<![\w.])\(?\d{3}\)?[ .-]?\d{3}[ .-]\d{4}(?![\w.])"), 0),   # (415) 555-0134, 415.555.0134
          (re.compile(r"(?<![\w.:/-])\d{3}[ .-]\d{4}(?![\w.:/-])"), 0),               # 555-0134
          (re.compile(r"(?<![\w.])0\d{1,4}[ /-]\d{3,4}[ -]\d{3,4}(?![\w.])"), 0),     # 020 7946 0958
          (re.compile(r"(?<![\w.])\d{10,15}(?![\w.])"), 0))                           # 4155550134
NATIONAL_ID = re.compile(r"(?<![\w-])\d{3}-\d{2}-\d{4}(?![\w-])")                     # a US social security number
TOKEN_START = re.compile(r"(?<![A-Za-z0-9_-])(?:gh[pousr]_|github_pat_|sk-|xox[abprs]-|AKIA|glpat-)")
TOKEN = re.compile(r"gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}"
                   r"|AKIA[0-9A-Z]{16}|glpat-[A-Za-z0-9_-]{20,}")
BIDI = set("؜‎‏‪‫‬‭‮⁦⁧⁨⁩")
ZERO = set("​‌‍⁠﻿᠎")

# Work notes (story BR1a-i): what a session's work taught, recorded by the agent, kept only once the person confirms it.
# Besides L1's checks, a work note (and its source) refuses these, case ignored: a credential written as a value or flag.
WORK_PATTERNS = (re.compile(r"(password|passwd|secret|token|api[_-]?key)\w*\s*[:=]\s*\S+", re.I),
                 re.compile(r"--?(password|token|secret)\s+\S+", re.I))
WORK_KEYS = ("scope", "note", "source", "cited", "session", "first", "repeated", "nonce")
WORK_SLUG = re.compile(r"[0-9]{8}-[0-9a-f]{8}(?:-[1-9][0-9]{0,3})?")
NOTE_MAX = 300
SESSION = re.compile(r"[A-Za-z0-9-]{1,64}")
NONCE = re.compile(r"[0-9a-f]{16}")
HEX64 = re.compile(r"[0-9a-f]{64}")
COMMIT_SOURCE = re.compile(r"commit:([A-Za-z0-9._-]{1,100})@([0-9a-f]{40})")
PATH_SOURCE = re.compile(r"(.+):([1-9][0-9]{0,6})")


class Invalid(ValueError):
    """A work note that is not valid: never offered, confirmed or loaded."""


def cheap(text, multiline=False):
    """The reason text may not be stored, or None: control, bidi or zero-width characters, an email, a phone number,
    a national id number, a known token prefix split by spaces."""
    for c in text:
        if multiline and c in "\n\t":
            continue
        cat = unicodedata.category(c)
        if cat == "Cs":
            return "is not valid UTF-8"
        if cat == "Cc" or c in "  ":
            return "contains a control character"
        if c in BIDI:
            return "contains a bidi control character"
        if c in ZERO:
            return "contains a zero-width character"
        if cat == "Cf":
            return "contains an invisible format character"
    if any(p.search(text) for p in EMAILS):
        return "contains an email address"
    t = DATES.sub("D", text)
    if NATIONAL_ID.search(t):
        return "looks like a national id number"
    for p, digits in PHONES:
        for m in p.finditer(t):
            if sum(ch.isdigit() for ch in m.group()) >= digits:
                return "looks like a phone number"
    for m in TOKEN_START.finditer(text):
        s = re.sub(r"\s+", "", text[m.start():m.start() + 300])
        tok = TOKEN.match(s)
        if tok and any(ch.isdigit() for ch in tok.group()):
            return "looks like a secret (a token split by spaces)"
    return None


def tripwire(text):
    """The reason a rule, why, apply or profile fact may not load, or None: markup, links, headings, approval wording."""
    t = text.replace("’", "'")
    if "<!--" in t or "-->" in t:
        return "contains an HTML comment"
    if "<" in t or ">" in t:
        return "contains < or >"
    if re.search(r"\[[^\]]*\]\s*\(", t):
        return "contains a markdown link"
    if re.search(r"\b[a-z][a-z0-9+.-]{1,15}://|\bwww\.|\b(?:javascript|data|vbscript|file|mailto):", t, re.I):
        return "contains a URL"
    if any(line.lstrip().startswith("#") for line in t.split("\n")):
        return "has a line starting with #"
    if TRIP.search(t):
        return "has wording that grants an approval or switches off asking (the tripwire list)"
    return None


def norm(rule):
    return " ".join(w for w in re.sub(r"[^a-z0-9]+", " ", rule.lower()).split() if w not in FILLER)


def work_value(text):
    """The reason a work note or its source may not be stored or offered, or None: L1's cheap checks and tripwire, then
    the work patterns. (gitleaks runs too at record time, in bin/learn.py; not on read.)"""
    why = cheap(text) or tripwire(text)
    if why:
        return why
    if any(p.search(text) for p in WORK_PATTERNS):
        return "looks like a credential (a password, secret, token or key given a value)"
    return None


def source_shape(src):
    """The reason a stored source has the wrong shape, or None: commit:<repo>@<full sha>, or <relative path>:<line>."""
    if src.startswith("commit:"):
        return None if COMMIT_SOURCE.fullmatch(src) else "is not commit:<repo>@<full sha>"
    m = PATH_SOURCE.fullmatch(src)
    if not m or any(p in ("", ".", "..") for p in m.group(1).split("/")):
        return "is not <relative path>:<line>"
    return None


def work_hash(user, slug, fm):
    """What a confirmation of a work note covers: every field but `session` and `repeated`. Editing any of them (by
    hand or otherwise) drops the confirmation: the note waits again."""
    text = (f"work\n{user}\n{slug}\n{fm['scope']}\n{fm['note']}\n{fm['source']}\n{fm['cited']}\n{fm['first']}\n"
            f"{fm['nonce']}\n")
    return hashlib.sha256(text.encode("utf-8", "surrogateescape")).hexdigest()


def parse_work(text, folders):
    """The front matter of a work-note file, as a dict (`repeated` an int); Invalid when a key is unknown, missing or
    twice, a value has the wrong shape, or the note or source would not pass the checks a recording makes (without
    gitleaks). The body is a human copy and is never read. `folders` are the hub's folders (valid scopes besides hub)."""
    lines = text.split("\n")
    if lines[0] != "---" or "---" not in lines[1:]:
        raise Invalid("has no front matter between --- lines")
    end = lines.index("---", 1)
    fm = {}
    for line in lines[1:end]:
        k, sep, v = line.partition(":")
        k = k.strip()
        if not sep or k not in WORK_KEYS or k in fm:
            raise Invalid(f"front matter holds something other than {', '.join(WORK_KEYS)} once each")
        fm[k] = v.strip()
    if set(fm) != set(WORK_KEYS):
        raise Invalid(f"front matter lacks {', '.join(k for k in WORK_KEYS if k not in fm)}")
    if fm["scope"] != "hub" and fm["scope"] not in folders:
        raise Invalid("scope is not hub or a hub folder")
    if not fm["note"] or len(fm["note"]) > NOTE_MAX or not norm(fm["note"]):
        raise Invalid(f"note is empty, has no words or is longer than {NOTE_MAX} characters")
    if not HEX64.fullmatch(fm["cited"]):
        raise Invalid("cited is not a sha256")
    if fm["session"] != "-" and not SESSION.fullmatch(fm["session"]):
        raise Invalid("session has the wrong shape")
    if not NONCE.fullmatch(fm["nonce"]):
        raise Invalid("nonce has the wrong shape")
    if not DAY.fullmatch(fm["first"]):
        raise Invalid("first is not a YYYY-MM-DD date")
    if not re.fullmatch(r"[1-9][0-9]{0,5}", fm["repeated"]):
        raise Invalid("repeated is not a count")
    for name in ("note", "source"):
        why = work_value(fm[name])
        if why:
            raise Invalid(f"{name} {why}")
    why = source_shape(fm["source"])
    if why:
        raise Invalid(f"source {why}")
    fm["repeated"] = int(fm["repeated"])
    return fm
