# BR1a-h3: a lone word after "password:" counts as the password

Status: **Approved (2026-12-05)** by the owner ("yes" to the proposed change and its cost). A follow-up to BR1a-h2,
from its review finding R6 (`_bmad-output/plan-br1a-h2-rule-colon.md`, Review Triage Log).
After the build's review (2026-12-06), the owner: A1 "Apply the fix" (a lone word with only symbols after it is
refused too); A3 "Keep, name the cost" (`Tokenizer: rotate` and `Passwordless: enabled` are refused).

Risk: **high**. It changes the check that decides whether a rule, profile fact or the person's words hold a credential.
Review: thorough plus one adversarial pass. Verification: `bash tests/run.sh` (docs/architecture.md). Outside check: the
reviewer's full run of the verification command, and the owner's confirmation of the accepted cost below.

**Threat model:** BR1a-h's, unchanged. The checks stay patterns, not a parser; the person's confirmation remains the
last guard.

## Why
After BR1a-h2, a rule or profile fact stores a credential word, a colon and a digit-free, unquoted value:
`password: letmein` and `token: zXcVbNmAsDfGhJkLqWeRtYuIoP` are stored, and gitleaks misses both.

## The change
Builds on branch `br1a-h2-rule-colon` (BR1a-h2). Work notes and `WORK_PATTERNS` do not change.

### 1. `RULE_PATTERNS` in `bin/learncheck.py`
`bin/learncheck.py:68-69`
```python
RULE_PATTERNS = (re.compile(r"(password|passwd|secret|token|api[_-]?key)\w*\s*(?:(?::[\s:-]*)?=\s*\S+"
                            r"|:[\s:-]*(?:[" + QUOTES + r"]\s*\S|(?=\S*\d)\S{4,}))", re.I),) + WORK_PATTERNS[1:]
```
```diff
 RULE_PATTERNS = (re.compile(r"(password|passwd|secret|token|api[_-]?key)\w*\s*(?:(?::[\s:-]*)?=\s*\S+"
-                            r"|:[\s:-]*(?:[" + QUOTES + r"]\s*\S|(?=\S*\d)\S{4,}))", re.I),) + WORK_PATTERNS[1:]
+                            r"|:[\s:-]*(?:[" + QUOTES + r"]\s*\S|(?=\S*\d)\S{4,}|\S{4,}\s*$))", re.I),) + WORK_PATTERNS[1:]
```
The comment above it (lines 64-66) says the same in words.

### 2. The stated-limit pin in `tests/test_learncheck.sh`
`tests/test_learncheck.sh:320-321`
```bash
  # stated limits (contract): a short value with a digit, and a digit-free first word, pass the patterns
  for v in "secret: sk9" "password: hunter" "Password: 16 characters minimum"; do
```
```diff
-  # stated limits (contract): a short value with a digit, and a digit-free first word, pass the patterns
-  for v in "secret: sk9" "password: hunter" "Password: 16 characters minimum"; do
+  # stated limits (contract): a value under 4 characters, and a digit-free word with more words after it, pass
+  for v in "secret: sk9" "password: Summer 2024!" "Password: 16 characters minimum"; do
```
The loop body (line 322) is unchanged. `password: letmein` joins criterion 1's refused inputs.

### 3. The contract
`.ade/context/learn.md:231-234`, before:
> in a rule, why, apply, profile fact or the person's words, a value after a colon passes the patterns when
> its first word is short, digit-free and unquoted (`secret: sk9`, `password: letmein`, `password: Summer 2024!`;
> story BR1a-h2) and gitleaks misses these too: only the person's confirmation stops them;

After:
> in a rule, why, apply, profile fact or the person's words, a value after a colon passes the patterns when its first
> word is under 4 characters (`secret: sk9`), or is digit-free and unquoted with more words after it
> (`password: Summer 2024!`; stories BR1a-h2, BR1a-h3), and gitleaks misses these too: only the person's confirmation
> stops them;

`.ade/context/learn.md:117-122`, before:
> - Rule, why, apply, profile facts and the person's words (stories BR1a-h, BR1a-h2): the work patterns below (a
>   credential given a value, `the password is hunter2`, `use hunter2 for the password`), on the folded copy, except
>   the colon form: after the colon (and any colons, dashes or spaces after it) only the first word counts, and only when
>   it is quoted (straight, curly or angle quotes) or 4+ characters holding a digit. `=` and `:=` always count.
>   `Rotate the token: every 90 days` passes; `password: hunter2x`, `password: "hunter"`, `API_KEY := x` are refused.
>   Work notes keep the strict form.

After:
> - Rule, why, apply, profile facts and the person's words (stories BR1a-h, BR1a-h2, BR1a-h3): the work patterns below
>   (a credential given a value, `the password is hunter2`, `use hunter2 for the password`), on the folded copy, except
>   the colon form: after the colon (and any colons, dashes or spaces after it) only the first word counts, and only when
>   it is quoted (straight, curly or angle quotes), 4+ characters holding a digit, or 4+ characters that end the text.
>   `=` and `:=` always count. `Rotate the token: every 90 days` passes; `password: hunter2x`, `password: "hunter"`,
>   `API_KEY := x` and `password: letmein` are refused, and so are `Secret: rotate` and `Tokens: none`.
>   Work notes keep the strict form.

## Acceptance criteria (`tests/test_learncheck.sh`)
1. **h3_lone_word_refused**: `password: letmein`, `token: zXcVbNmAsDfGhJkLqWeRtYuIoP` and `Password:  letmein.` are
   refused with "credential" as a rule, `--words` and a profile fact.
2. **h3_accepted_cost**: `Secret: rotate`, `Tokens: none` and `Use the token: always` are refused as a rule (the cost
   the owner accepted, pinned so a later change has to say so).
3. **h3_still_stored**: `Rotate the token: every 90 days`, `Secrets: keep them in the vault`, `secret: sk9`,
   `password: Summer 2024!` and `Password: 16 characters minimum` are stored as a profile fact.
4. **h3_suites**: the BR1a-h2 tests (with the pin of change 2), `h_credentials`, `h_still_passes`, `tests/test_learn.sh`
   and `tests/test_learn_work.sh` pass.

## Stated limits (in the contract)
A first word under 4 characters (`secret: sk9`), and a digit-free, unquoted first word with more words after it
(`password: Summer 2024!`, `password: letmein please`), still pass the patterns.

## Out of scope
- Work notes, their sources and `WORK_PATTERNS`.
- The other BR1a-h2 deferred items (look-alike colons, `API key` with a space, JSON keys, `pwd:`, Basic auth).
- `_bmad-output/deferred-work.md` entries are not edited; the build plan records that this story settles the R6 entry.

## Verification
Run by the reviewer (ade-reviewer subagent; the build was a subagent's), 2026-12-06, on commit 3113eae in a clean
detached worktree. Command: `bash tests/run.sh`. Real tail: `ok test_work.sh`, `ok e2e_adopt.sh`, `ok e2e_keys_link.sh`,
`ok e2e_keys.sh`, `ok e2e_share.sh`, then `exit=0 elapsed=2481`; 64 ok, 0 FAIL.
- AC 1 `h3_lone_word_refused`: 10 inputs refused with "credential" as rule, words, why, apply and profile fact (count asserted).
- AC 2 `h3_accepted_cost`: `Secret: rotate`, `Tokens: none`, `Use the token: always`, `Tokenizer: rotate`, `Passwordless: enabled` refused as a rule.
- AC 3 `h3_still_stored`: 7 facts stored in `profile.md` (count asserted).
- AC 4 `h3_suites`: h2 tests (with the new pin), `h_credentials`, `h_still_passes`, `h_suites` pass.
- Scope: 4 files (`bin/learncheck.py`, `tests/test_learncheck.sh`, `.ade/context/learn.md`, this story).
- Adversarial check (python3 -I): `"password: aaaa" + " ~"*2000 + "x"` 0.000 s; `"password: " + "a"*5000 + " -"*2000 + "b"`
  0.001 s; 40 000-character and 20 000-space variants under 0.005 s. No catastrophic backtracking.
- Findings: none blocking. Done.
