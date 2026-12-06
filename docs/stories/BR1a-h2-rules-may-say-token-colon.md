# BR1a-h2: a rule may say "the token:" without giving one

Status: **Approved (2026-12-05)** by the owner ("approve br1a-h2"). Owner's choice (2026-12-05): "1 story", a follow-up to
BR1a-h for the colon false positive its fix A1 left open.

Risk: **high**. It loosens the check that decides whether a rule, profile fact or the person's words hold a credential.
Review: thorough plus one adversarial pass, which re-runs every BR1a-h credential input and tries new colon variants.
Verification: `bash tests/run.sh` (docs/architecture.md).

**Threat model:** BR1a-h's, unchanged. The checks stay patterns, not a parser; gitleaks still runs on every rule and
profile fact (`refuse_values`); the person's confirmation remains the last guard.

## Why
BR1a-h fix A1 (`_bmad-output/plan-br1a-h-check-hardening.md`) runs `WORK_PATTERNS` on rules, profile facts and the
person's words. Its first pattern refuses a credential word followed by a colon, whatever follows, so honest rules are
refused:

- `Rotate the token: every 90 days`
- `Secrets: keep them in the vault`

Work notes keep the strict set: they are written by an agent, and BR1a-ii will index them.

## The change

### 1. A rule pattern set in `bin/learncheck.py`
`bin/learncheck.py:54-63`
```python
# Work notes (story BR1a-i): what a session's work taught, recorded by the agent, kept only once the person confirms it.
# Besides L1's checks, a work note (and its source) refuses these, case ignored: a credential written as a value or flag.
WORK_PATTERNS = (re.compile(r"(password|passwd|secret|token|api[_-]?key)\w*\s*[:=]\s*\S+", re.I),
                 re.compile(r"--?(password|token|secret)\s+\S+", re.I),
                 ...
                 re.compile(r"\bbearer\s+(?=\S*\d)\S{8,}", re.I))
```
```diff
                  re.compile(r"\bbearer\s+(?=\S*\d)\S{8,}", re.I))
+# Rules, profile facts and the person's words (story BR1a-h2): as WORK_PATTERNS, except that after a colon only a quoted
+# value, or a value of 4+ characters holding a digit, counts ("Rotate the token: every 90 days" passes). `=` always counts.
+RULE_PATTERNS = (re.compile(r"(password|passwd|secret|token|api[_-]?key)\w*\s*(?:=\s*\S+|:\s*(?=[\"'`]|\S*\d)\S{4,})",
+                            re.I),) + WORK_PATTERNS[1:]
```

### 2. `check()` in `bin/learn.py` uses it
`bin/learn.py:562-568`
```python
def check(name, v):
    why = cheap(v) or (tripwire(v) if name != "words" else None) \
        or (f"is longer than {LIMITS[name]} characters" if len(v) > LIMITS[name] else None) \
        or ("looks like a credential (a password, secret, token or key given a value)"
            if any(p.search(fold(v)) for p in WORK_PATTERNS) else None)
    if why:
        die(f"refused: --{name} {why}; nothing stored", 1)
```
```diff
-            if any(p.search(fold(v)) for p in WORK_PATTERNS) else None)
+            if any(p.search(fold(v)) for p in RULE_PATTERNS) else None)
```
Plus `RULE_PATTERNS` in the import at `bin/learn.py:18`. `work_value` and the cited-line check (`bin/learn.py:397`)
keep `WORK_PATTERNS`.

### 3. The contract
`.ade/context/learn.md:117-118`, before:
> - Rule, why, apply, profile facts and the person's words (story BR1a-h): the work patterns below (a credential given a
>   value, `the password is hunter2`, `use hunter2 for the password`), on the folded copy.

After:
> - Rule, why, apply, profile facts and the person's words (stories BR1a-h, BR1a-h2): the work patterns below, on the
>   folded copy, except that after a colon only a quoted value or a value of 4+ characters holding a digit counts
>   (`Rotate the token: every 90 days` passes; `password: hunter2x` is refused). Work notes keep the strict form.

## Acceptance criteria (`tests/test_learncheck.sh`)
1. **h2_colon_prose_passes**: `Rotate the token: every 90 days` and `Secrets: keep them in the vault` are stored as a
   rule (`bin/learn feedback`), as a profile fact (`bin/learn profile`) and as `--words`.
2. **h2_colon_values_refused**: `password: hunter2x`, `PASSWORD: s3cr3tpw`, `api_key: 'xyz'`, `token=abc`,
   `secret = abc`, `Token：ghx9local` (fullwidth colon, folded) are refused with "credential" as a rule, a profile fact
   and `--words`.
3. **h2_work_notes_strict**: `work_value` still refuses both lines of criterion 1 ("looks like a credential").
4. **h2_suites**: `h_credentials`, `h_still_passes`, `tests/test_learn.sh` and `tests/test_learn_work.sh` pass
   unchanged.

## Stated limits (in the contract)
After a colon, a short value with a digit (`secret: sk9`, `Token: 90`) and a value with no digit and no quote
(`password: hunter`) pass this pattern in a rule or profile fact. gitleaks still runs on them.

## Out of scope
- Any change to work notes, their sources or `WORK_PATTERNS`.
- The deferred BR1a-h findings (A4, A15, A17, E10).
