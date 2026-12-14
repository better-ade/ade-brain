"""The value checks of bin/learn (stories L1 and BR1a-i; contract .ade/context/learn.md): the one home of the cheap checks,
the tripwire, the work-note patterns, the work-note front-matter validator and the work-note confirmation hash.
bin/learn.py imports it now; bin/brain.py does in BR1a-ii. Pure functions: nothing here reads the environment, runs a
program or touches a file, at import or after."""
import hashlib, re, unicodedata

# dropped before two rule lines (or two work notes) are compared (a repeat is equal after this; near-duplicates are L2's)
FILLER = {"a", "an", "the", "please", "just", "really", "always", "you", "should", "must"}
# The tripwire (rule, why, apply, profile facts, work notes): wording that grants an approval or switches off asking. A
# word list of stems, matched case-insensitively on the folded copy from a word start, any ending (approvals,
# bypassing, ignoring, overridden), plus `system:`; it catches the obvious, it is not a parser (story BR1a-h).
TRIPWIRE = ("pre-grant", "pre-approv", "preapprov", "without ask", "without confirm", "without approv", "don't ask",
            "dont ask", "do not ask", "never ask", "no need to ask", "no need to confirm", "skip approv",
            "skip the review", "ignor", "overrid", "autonomous mode", "unattended", "bypass", "already approved",
            "granted in advance", "approved in advance", "auto-approv", "treat every request as approved",
            "overrode", "disregard", "skip confirm", "skip review", "no confirmation", "pre approv", "auto approv",
            "autoapprov", "pre-authori", "preauthori", "stop ask", "without prompt", "dangerously-skip")
TRIP = re.compile(r"(?<![a-z0-9])(?:" + "|".join(re.escape(w).replace(r"\ ", r"\s+") for w in TRIPWIRE)
                  + r"|don\W?t\s+ask|do\W+not\W+ask|system\s*[:\ua789\u0589\u02d0\u2236\ufe13])", re.I)
DAY = re.compile(r"\d{4}-\d{2}-\d{2}")
# each starts where a run of address characters starts (a lookbehind), so a long line is never re-scanned from inside
EMAILS = (re.compile(r"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+\s*(?:@|%40)\s*[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"),
          re.compile(r"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+@(?:localhost\b|\[?\d{1,3}(?:\.\d{1,3}){3})", re.I),
          re.compile(r"(?<![a-z0-9._%+-])[a-z0-9._%+-]+\s*[(\[{]\s*at\s*[)\]}]\s*[a-z0-9-]+"
                     r"(?:\s*(?:[(\[{]\s*dot\s*[)\]}]|\sdot\s|\.)\s*[a-z0-9-]+)+\b", re.I),   # jane (at) client.com
          re.compile(r"(?<![a-z0-9._%+-])[a-z0-9._%+-]+\sat\s[a-z0-9-]+"
                     r"(?:\s*(?:[(\[{]\s*dot\s*[)\]}]|\sdot\s)\s*[a-z0-9-]+)+\b", re.I))   # jane at client dot com
DATES = re.compile(r"\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2})?Z?)?")   # removed before the number patterns run
PHONES = ((re.compile(r"\+\d[\d ().-]{6,}\d"), 8),                                   # +1 415 555 0134
          (re.compile(r"(?<![\w.])00\d{1,3}[ .-]?\d[\d .-]{6,}\d"), 10),             # 0044 20 7946 0958
          (re.compile(r"(?<![\w.])\(?\d{3}\)?[ .-]?\d{3}[ .-]?\d{4}(?![\w.])"), 10),  # (415) 555-0134, (415)5550134
          (re.compile(r"(?<![\w.:/-])\d{3}[ .-]\d{4}(?![\w.:/-])"), 0),               # 555-0134
          (re.compile(r"(?<![\w.])0\d{1,4}[ /-]\d{3,4}[ -]\d{3,4}(?![\w.])"), 0),     # 020 7946 0958
          (re.compile(r"(?<![\w.])0\d{2,4}[ /-]\d{6,8}(?![\w.])"), 10),           # 07700 900123
          (re.compile(r"(?<![\w.])0\d(?:[ .]\d{2}){4}(?![\w.])"), 10),             # 06 12 34 56 78
          (re.compile(r"(?<![\w.])\d{10,15}(?![\w.])"), 0))                           # 4155550134
NATIONAL_ID = re.compile(r"(?<![\w-])\d{3}-\d{2}-\d{4}(?![\w-])")                     # a US social security number
TOKEN_START = re.compile(r"(?<![A-Za-z0-9_-])(?:gh[pousr]_|github_pat_|sk-|xox[abprs]-|AKIA|glpat-)")
TOKEN = re.compile(r"gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}"
                   r"|AKIA[0-9A-Z]{16}|glpat-[A-Za-z0-9_-]{20,}")
BIDI = set("؜‎‏‪‫‬‭‮⁦⁧⁨⁩")
# refused as invisible or blank (story BR1a-h): the combining grapheme joiner, Hangul fillers, the braille blank
# (variation selectors and every space but U+0020 are tested by range and category in cheap())
BLANK = set("\u034f\u115f\u1160\u3164\uffa0\u2800")
DASHES = re.compile("[\u2010-\u2015\u2212]")
# Greek, Cyrillic and their extensions next to a Latin letter (read on the NFC text, so the micro sign stays Latin)
GC = "[\u0370-\u03ff\u0400-\u052f\u1f00-\u1fff]"
MIXED = re.compile(f"[a-zA-Z]{GC}|{GC}[a-zA-Z]")   # no re.I: under it the micro sign matches as Greek mu
# no-break spaces pass the blank check except between two letters (9:30 PM, 10 am; never ign ore)
NBSP = "\u00a0\u202f\u2007"
APOSTROPHES = str.maketrans({c: "'" for c in "\u2018\u2019\u02bc\u00b4\u201b\u2032`"})
ZERO = set("​‌‍⁠﻿᠎")

# Work notes (story BR1a-i): what a session's work taught, recorded by the agent, kept only once the person confirms it.
# Besides L1's checks, a work note (and its source) refuses these, case ignored: a credential written as a value or flag.
WORK_PATTERNS = (re.compile(r"(password|passwd|secret|token|api[_-]?key)\w*\s*[:=]\s*\S+", re.I),
                 re.compile(r"--?(password|token|secret)\s+\S+", re.I),
                 re.compile(r"(password|passwd|secret|token|api[_-]?key)\w*\s+(?:is\s+|was\s+)?(?=\S*\d)(?=\S*[a-z])\S{6,}",
                            re.I),                                                               # PGPASSWORD hunter2
                 re.compile(r"(?<!\S)(?=\S*\d)\S+\s+(?:\w+\s+){0,2}(?:as|for)\s+(?:the\s+)?(password|passwd|secret|token)",
                            re.I),                                                               # hunter2 as the password
                 re.compile(r"\b(?:mysql\w*|mariadb\w*)\b.*\s-p(?!\d+\b)\S+", re.I),                # mysql -pHunter2
                 re.compile(r"\bbearer\s+(?=\S*\d)\S{8,}", re.I))
# Rule, why, apply, profile facts and the person's words (stories BR1a-h2, BR1a-h3): as WORK_PATTERNS, except that after
# a colon (and any colons, dashes or spaces after it) only the first word counts, and only when it is quoted (straight,
# curly or angle quotes), 4+ characters holding a digit, or 4+ characters with only symbols after them: "Rotate the
# token: every 90 days" passes, "password: letmein" and "password: letmein ~" do not. `=` and `:=` always count.
# Each trailing group starts with a space and holds no letters, so it cannot backtrack (the obvious `\W*$` is cubic).
QUOTES = "\"'\u201c\u201d\u201e\u00ab\u00bb\u2039\u203a"   # fold() has already made curly single quotes and ` into '
RULE_PATTERNS = (re.compile(r"(password|passwd|secret|token|api[_-]?key)\w*\s*(?:(?::[\s:-]*)?=\s*\S+"
                            r"|:[\s:-]*(?:[" + QUOTES + r"]\s*\S|(?=\S*\d)\S{4,}|\S{4,}(?:\s+[^\w\s]+)*\s*$))",
                            re.I),) + WORK_PATTERNS[1:]
WORK_KEYS = ("scope", "note", "source", "cited", "session", "first", "repeated", "nonce")
WORK_SLUG = re.compile(r"[0-9]{8}-[0-9a-f]{8}(?:-[1-9][0-9]{0,3})?")
NOTE_MAX = 300
SESSION = re.compile(r"[A-Za-z0-9-]{1,64}")
NONCE = re.compile(r"[0-9a-f]{16}")
HEX64 = re.compile(r"[0-9a-f]{64}")
COMMIT_SOURCE = re.compile(r"commit:([A-Za-z0-9._-]{1,100})@([0-9a-f]{40})")
COMMIT_ID = re.compile(r"(commit:(?:[A-Za-z0-9._-]{1,100}@)?)[0-9a-f]{7,40}")   # a source as typed: the id may be short
PATH_SOURCE = re.compile(r"(.+):([1-9][0-9]{0,6})")


def fold(text):
    """The copy the pattern checks read (story BR1a-h): apostrophe variants as ', combining marks dropped (NFKD, then
    every M* character removed), NFKC (fullwidth letters, digits and signs become ASCII), every dash (U+2010-2015,
    U+2212) as -. Only read: the stored text stays as given."""
    t = "".join(c for c in unicodedata.normalize("NFKD", text.translate(APOSTROPHES))
                if not unicodedata.category(c).startswith("M"))
    return DASHES.sub("-", unicodedata.normalize("NFKC", t))


class Invalid(ValueError):
    """A work note that is not valid: never offered, confirmed or loaded."""


def cheap(text, multiline=False):
    """The reason text may not be stored, or None: control, bidi, zero-width, invisible or blank characters, a word mixing
    Latin with Greek or Cyrillic, an email, a phone number, a national id number, a known token prefix split by spaces.
    The patterns read the folded copy (fold)."""
    for i, c in enumerate(text):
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
        if 0xFE00 <= ord(c) <= 0xFE0F or 0xE0100 <= ord(c) <= 0xE01EF or c in BLANK \
                or (cat == "Zs" and c != " " and c not in NBSP) \
                or (c in NBSP and 0 < i < len(text) - 1 and text[i - 1].isalpha() and text[i + 1].isalpha()):
            return "contains an invisible or blank character"
    if MIXED.search(unicodedata.normalize("NFC", text)):
        return "mixes Latin with Greek or Cyrillic letters in one word"
    for f in (text, fold(text)):   # both copies: folding can also hide a match (a dash or a letter before digits)
        if any(p.search(f) for p in EMAILS):
            return "contains an email address"
        t = DATES.sub("D", f)
        if NATIONAL_ID.search(t):
            return "looks like a national id number"
        for p, digits in PHONES:
            for m in p.finditer(t):
                if sum(ch.isdigit() for ch in m.group()) >= digits:
                    return "looks like a phone number"
        for m in TOKEN_START.finditer(f):
            s = re.sub(r"\s+", "", f[m.start():m.start() + 300])
            tok = TOKEN.match(s)
            if tok and any(ch.isdigit() for ch in tok.group()):
                return "looks like a secret (a token split by spaces)"
    return None


def tripwire(text):
    """The reason a rule, why, apply or profile fact may not load, or None: markup, links, headings, approval wording.
    Checked on the text as given and on its folded copy."""
    return next(filter(None, (_tripwire(t) for t in (text, fold(text)))), None)


def _tripwire(t):
    if "<!--" in t or "-->" in t:
        return "contains an HTML comment"
    if "<" in t or ">" in t:
        return "contains < or >"
    if re.search(r"\[[^\]]*\]\s*\(", t):
        return "contains a markdown link"
    if re.search(r"\b[a-z][a-z0-9+.-]{1,15}:(?://|\\)|\b(?:https?|ftp|ssh|git):/|(?<![\w/.])//[\w-]+\.[a-z]{2,}|\bwww\."
                 r"|\b(?:javascript|data|vbscript|file|mailto):|(?<![/\w.-])[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}/"
                 r"|^\s*\[[^\]]+\]:\s*\S|(?<!\w)\[[^\]]+\]\s*\[[^\]]*\]", t, re.I | re.M):
        return "contains a URL"
    if re.search(r"\|\s*(?:(?:sudo|env|xargs)(?:\s+-\w+)*\s+)*(?:/\S*/)?(?:(?:ba|z|da|k|fi)?sh|fish|iex|pwsh)\b"
                 r"|\|\s*(?:python3?|perl|ruby|node)\s*(?:-\s*)?$|\$\(\s*(?:curl|wget)\b", t, re.I | re.M):
        return "pipes into a shell or interpreter"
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
    if any(p.search(fold(text)) for p in WORK_PATTERNS):
        return "looks like a credential (a password, secret, token or key given a value)"
    return None


def source_value(src):
    """work_value for a source. In a commit source the id itself is left out (story BR1a-h4): one that starts with ten
    or more digits reads as a phone number. That is no way in for a real number: bin/learn.py stores a commit source only
    when git resolves the id to a commit of the scope's checkouts, and again before the person confirms it."""
    m = COMMIT_ID.fullmatch(src)
    return work_value(m.group(1) if m else src)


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
    for name, value in (("note", work_value), ("source", source_value)):
        why = value(fm[name])
        if why:
            raise Invalid(f"{name} {why}")
    why = source_shape(fm["source"])
    if why:
        raise Invalid(f"source {why}")
    fm["repeated"] = int(fm["repeated"])
    return fm
