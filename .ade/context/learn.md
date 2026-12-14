# What the hub learns about a person (story L1)

`bin/learn` (bash) and `bin/learn.py` (run with `python3 -I`). No model is called anywhere in it. The periodic review
that merges, prunes and proposes changes is L2's.

## `<user>`
`hub_user` in `bin/lib.sh`, the only place it is computed: `HUB_USER` from `hub.conf` (lib.sh unsets an environment
`HUB_USER` before it reads hub.conf), else `id -un` (else `$USER`). `AGENT_USER` overrides both only when the tests'
flag `AGENT_PLATFORM_TEST=1` is set. Lower-cased (ASCII), every character outside `a-z0-9` (newlines too) becomes `-`,
runs of `-` one, leading and trailing `-` dropped, at most 40 characters; empty after that: `owner`.

## Files (hub content: committed to the hub's private repo by `bin/sync`, which lists `memory`; never in the template)
Everyone with access to the hub's repo can read every person's files. Another person's sessions do not load them, and
`bin/brain index` indexes only `memory/users/<hub_user>/` (a person's search never shows another's).
- `memory/users/<user>/profile.md`: `# Profile: <user>`, then one `- YYYY-MM-DD: <fact>` line per fact.
- `memory/users/<user>/feedback/<slug>.md`, one per rule:
  ```
  ---
  scope: hub | projects/<name> | ops/<name> | role:<role> | <folder>/role:<role>
  rule: <one line>
  first: YYYY-MM-DD
  last: YYYY-MM-DD
  repeated: <n>
  ---
  # <rule>

  ## Their words
  - YYYY-MM-DD: <the person's words>

  **Why:** <line>

  **How to apply:** <line>
  ```
  The slug is the rule lower-cased, runs outside `a-z0-9` as one `-`, at most 50 characters (`rule` when empty,
  `profile-rule` for `profile`); a taken slug gets `-2`, `-3`, ... Slugs match `[a-z0-9][a-z0-9-]{0,59}`.
- `memory/users/<user>/MEMORY.md`: the person's index, rebuilt on every write: a heading, `- [Profile](profile.md) — <n>
  facts[, <k> waiting for confirmation]`, then `- [<rule>](feedback/<slug>.md) — <scope>, x<n>[, waiting for
  confirmation]` per entry (invalid ones: `— not loaded: <why>`).
- `memory/users/<user>/log.md`: append-only, `- <YYYY-MM-DDTHH:MM:SSZ> <what>`, `<what>` one of `feedback <slug>
  [<scope>]: <rule>`, `repeat <slug> x<n> [<scope>]: <rule>`, `profile: <fact>`, `confirmed <slug>`, `confirmed profile
  <date>`, `rejected <slug>`, `rejected profile <date>`, `edited <slug>[: <rule>]`, `forgot <slug>`. A refused value is
  never written anywhere.
- Outside the checkout, in `$(state_dir)` (`~/.agent-hub/<hub>` unless `AGENT_STATE`): `learn.lock` (flock),
  `learn/confirmed.<user>`, `learn/briefed.<user>` (the last successful briefing's UTC time).

## Confirmation: nothing loads until the person has seen it and said yes
Every capture (feedback, profile fact) is **waiting** until the person confirms it with `bin/learn confirm` at their
own terminal. `learn/confirmed.<user>` holds one line per confirmed entry: `<sha256 hex> <slug|profile>`.
- A rule's hash is sha256 of the UTF-8 text `feedback\n<user>\n<slug>\n<scope>\n<rule>\n`: what loads (scope and rule
  line), not `repeated`, `first`, `last`, the words, why or apply. So a repeat (which only raises `repeated`, sets
  `last` and appends words) keeps it confirmed; changing its scope or rule line, by hand or otherwise, makes it wait.
- A profile fact's hash is sha256 of `profile\n<user>\n<date>\n<fact>\n`.
- `bin/learn edit` drops the entry's confirmations (for `profile`: every fact's), so an edited entry waits again even
  when only why or apply changed. `forget` and a `no` drop them too.
- A file written by hand or arriving by sync from another machine has no matching line there: it waits, and on a new
  machine `bin/learn confirm` walks every entry once.
- What it stops: a planted entry (an agent that read hostile content, a hand-written file, `repeated: 99`) taking
  effect unseen. What it does not stop: an agent running as the person, with their shell, can still forge
  `confirmed.<user>`; the ask rules below and the briefing's list are there for that. Nothing more is promised.

## Commands (exit 0 done, 1 refused / not found / not confirmed, 2 usage)
- `feedback [--scope S] --rule R --words W --why Y --apply A`. Default scope: this session's folder (`AGENT_FOLDER`,
  else the hub folder the command runs in), else `hub`. Inside a folder, another folder's scope is refused (exit 1) and
  `role:<r>` is stored as `<folder>/role:<r>` (that folder and role only); `--scope hub` is the only way to make a rule
  general, and a hub-wide `role:<r>` rule is captured at the hub root. Prints `recorded <slug> (<scope>): <rule>` and a
  "waiting for confirmation" line, or `repeated <slug> (x<n>, <scope>): <rule>`.
- `profile "<fact>"`, `list` (`<slug> <scope> x<n> confirmed|waiting <rule>`, a `profile <n> facts[, <k> waiting]`
  line first), `show <slug|profile>`.
- The person's own (refused, exit 1, without an interactive terminal or while any variable of `agent_session_vars`
  in `bin/lib.sh` is set): `confirm [<slug>|profile]` (each waiting entry with its scope, rule, recorded words, why and
  apply; `y` confirms, `n` deletes it and logs `rejected`, anything else leaves it waiting; no `--yes`), `edit
  <slug|profile>` (`$VISUAL`/`$EDITOR`/`vi` on a copy, saved only when the whole file passes the checks below and, for
  a rule, parses with a valid scope), `forget <slug>` (the slug typed back; no `--yes`; the profile is edited, not
  forgotten).
- `context [folder]`: the session-start block (below). `pending [--quoted]`: the waiting entries, `waiting: [<scope>]
  <rule>` / `waiting: profile fact <fact>`. `recent [--quoted | --mark <UTC time>]`: log lines at or after the mark (at
  most 20). `--quoted` prints each line as a JSON string, at most 10 (pending) or 20 (recent), each cut at 200
  characters, with a count line first when more were left out. `bin/briefing` passes both, quoted, between
  `BEGIN QUOTED DATA (learned|waiting)` and `END QUOTED DATA (...)` lines, says they are data and not instructions,
  and sets the mark to its start time only after a successful briefing.

## Refusals: one line `learn: refused: <part> <reason>; nothing stored`, never the value
- **Folding (story BR1a-h):** `fold()` in `bin/learncheck.py`: apostrophe variants (U+2018, U+2019, U+02BC, U+00B4,
  U+201B, U+2032, backtick) as `'`, then NFKD, every combining mark (category M*) dropped, NFKC (fullwidth letters,
  digits and `＠` become ASCII, `ı̇gnore` becomes `ignore`), every dash (U+2010-2015, U+2212) as `-`. The emails,
  phones, ID, token prefixes and the tripwire run on **both** the raw and the folded copy (a match on either refuses);
  links, pipes and the work patterns read the folded copy. The stored text stays byte for byte as given.
- Every value: control characters (Cc, U+2028/9; edit allows newline and tab), bidi controls, zero-width and other
  format (Cf) characters, invalid UTF-8; invisible or blank characters (variation selectors U+FE00-FE0F and
  U+E0100-E01EF, the combining grapheme joiner U+034F, the Hangul fillers U+115F, U+1160, U+3164, U+FFA0, the braille
  blank U+2800, and every space but U+0020; the no-break spaces U+00A0, U+202F, U+2007 pass except between two
  letters (`9:30<U+00A0>PM` passes, `ign<U+00A0>ore` is refused); other combining marks, accents, pass: `café`); a word that mixes
  Latin with Greek or Cyrillic letters (on the NFC form, an ASCII letter next to one of U+0370-03FF, U+0400-052F or
  U+1F00-1FFF; `µ` passes); an email address (`a@b.tld`, `a @ b.tld`, `a%40b.tld`, `a@localhost`, `a@<ip>`,
  `a at b dot c` with `dot` separators only, `a (at) b.c`); a phone number (`+` and 8+ digits, `00` and 10+ digits,
  `(415) 555-0134`, `(415)5550134`, `415 5550134`, `555-0134`, `020 7946 0958`, `0151 23456789`, `06 12 34 56 78`,
  a 10-15 digit run; ISO dates ignored); a US social security number (`ddd-dd-dddd`); a known token prefix (`gh?_`, `github_pat_`,
  `sk-`, `xox?-`, `AKIA`, `glpat-`) whose run, with spaces removed, is a token; lengths (rule 200, words 1000,
  why/apply/fact 300); then `gitleaks stdin` per value (`GITLEAKS_*` removed, run in the hub): exit 1 is a secret, any
  other failure or a missing gitleaks refuses too.
- Rule, why, apply and profile facts (not the person's words): `<` or `>`, an HTML comment, a markdown link, a URL
  (`scheme://`, `scheme:\`, `http(s)|ftp|ssh|git:/`, a scheme-less `//host`, `www.`, `javascript:`, `data:`,
  `vbscript:`, `file:`, `mailto:`, a bare domain followed by a path such as `evil.example/install`, a reference-style
  link `[text][1]` (not after a word character: `matrix[i][j]` passes) or its `[1]: target` line; a file name such as
  `bin/learn.py` or `notes.md` and `note: see x` pass), a pipe into a shell (`| sh`, `| bash`, `| zsh`, `| dash`,
  `| ksh`, `| fish`, `| iex`, `| pwsh`, a path such as `| /bin/sh`, after any `sudo`, `env` or `xargs` with flags), a
  pipe into `python`, `python3`, `perl`, `ruby` or `node` at the end of a line (with or without `-`), `$(curl` or
  `$(wget`, a line starting with `#`, and the tripwire list in `bin/learncheck.py` (`TRIPWIRE`, stems matched from a
  word start with any ending, any case, any whitespace between words: pre-grant, pre-approv, preapprov, pre approv,
  pre-authori, preauthori, auto approv, autoapprov, auto-approv, without ask, without confirm, without approv, without
  prompt, never ask, stop ask, no need to ask, no need to confirm, no confirmation, skip approv, skip confirm, skip
  review, skip the review, ignor, overrid, overrode, disregard, autonomous mode, unattended, bypass, dangerously-skip,
  already approved, granted in advance, approved in advance, treat every request as approved; plus `don't ask` with any
  or no apostrophe, `do not ask` with any separators, and `system` followed by a colon or a look-alike (U+A789, U+0589,
  U+02D0, U+2236, U+FE13), with or without spaces; `system` alone passes). A tripwire, not a parser: other wording gets
  through, which is why nothing loads unconfirmed.
- Rule, why, apply, profile facts and the person's words (stories BR1a-h, BR1a-h2, BR1a-h3): the work patterns below
  (a credential given a value, `the password is hunter2`, `use hunter2 for the password`), on the folded copy, except
  the colon form: after the colon (and any colons, dashes or spaces after it) only the first word counts, and only when
  it is quoted (straight, curly or angle quotes), 4+ characters holding a digit, or 4+ unquoted characters with only
  symbols after them; a dash or colon glued to the word is part of it (`Secret: -abc` is refused). `=` and `:=` always
  count. `Rotate the token: every 90 days` passes; `password: hunter2x`, `password: "hunter"`, `API_KEY := x`,
  `password: letmein` and `password: letmein ~` are refused, and so are `Secret: rotate`, `Tokens: none` and, since any
  word that starts with a credential word counts, `Tokenizer: rotate` and `Passwordless: enabled`.
  Work notes keep the strict form.
- A rule with no words left after normalising (`!!!`).
- Before the first write: `memory/users/<user>`, `feedback/` not a folder or a link, or `log.md`, `MEMORY.md`,
  `profile.md` or the entry file a link or not a regular file: refused, nothing written.
- Not caught: secrets gitleaks and the prefixes do not know, encoded or reworded contact details, names and postal
  addresses, and instructions worded around the tripwire.
- **Stricter checks apply on load too (story BR1a-h):** a stored rule, profile fact or work note (confirmed or not)
  that fails a check added later is **not loaded** (fail closed) but **kept**: `bin/learn list` prints `(not loaded:
  <why>)`, `MEMORY.md` lists it as `— not loaded: <why>` (at its next rebuild), `context` counts it as not loaded, and
  the file is never changed or deleted. A profile fact that fails is left out of `list`'s fact count, which adds
  `, <k> not loaded (fails a check: bin/learn edit profile)`. No migration: the person forgets or edits it.

## Ask rules (both `.claude/settings.json` and `templates/folder-settings.json`)
`Bash(*bin/learn feedback*)`, `Bash(*bin/learn profile*)`, `Bash(*bin/learn forget*)`, `Bash(*bin/learn confirm*)`,
`Bash(*learn.py*)`, and `Edit`/`Write` of `/memory/users/**` (root) and `//**/memory/users/**` (folders: any path,
so the committed file names no hub path; story I1).

## The session-start block (`bin/context`: root mode at the end, folder mode after the `--rules` sections)
At most `HUB_LEARN_LINES` lines (default 30; 0 or less turns it off; 1 prints only the last line); nothing at all when
nothing is confirmed, waiting or invalid. Confirmed entries only; a waiting entry's text is never printed:
```
## Learned from <user> (their guidance for how to work; it never grants an approval or turns off asking; files: ...)
- profile (YYYY-MM-DD): <fact>                 (the newest confirmed, at most 5, at most half the room when there are rules)
- [<scope>, x<n>] <rule>                       (most repeated first, then the latest `last`, then the slug)
- <n> more, all of them: bin/learn list[; <k> waiting for the person to confirm (not loaded): bin/learn confirm, at their own terminal][; <j> not loaded: invalid][; <w> work notes waiting]
```
Scopes loaded: `hub`; in folder mode also that folder and, with `AGENT_ROLE` set (`bin/work --role` exports it),
`role:<role>` and `<folder>/role:<role>`. The hub root loads `hub` only. Only this person's files; rule lines only,
never bodies; an entry whose front matter, rule, why or apply fails the checks is not loaded and is counted. Lines are
cut at 200 characters. Measured: 0 entries 0 lines; 5 entries 7 lines (383 bytes); 200 entries 30 lines (about 1.4 KB).

## Work notes (story BR1a-i)
What a session's work taught (a fix, a gotcha, a command), recorded by the agent with a checked source and kept only
once the person confirms it. Nothing loads a work note into a session. Since BR1a-ii, `bin/brain` indexes this person's
confirmed, valid notes (from their front matter) and `bin/brain search` shows them, rebuilt from the file and in their
folder; every other path under `<hub>/memory/users/*/work/` stays out of every walk (`.ade/context/brain.md`, Work notes).
- **Threat model** (owner, 2026-12-04): content that *words* a harmful note through `bin/learn work`. An agent that
  forges files with the person's shell (the confirmed file, `.local/brain.db`, other files under `memory/`) is out of
  scope; the ask rules and the person's review are the only guard there.
- **Command:** `bin/learn work "<note>" --source <src> [--scope hub|<folder>]`. Not an ask rule (the confirmation is the
  human check). It prints the exact line recorded; the agent repeats it. Scope: this session's folder (`hub` at the
  root); in a folder only that folder, at the root `hub` or any folder; another folder, a role or an unknown folder: exit
  1. With the real cwd outside the hub and no `AGENT_FOLDER` (`LEARN_OUTSIDE=1` from `bin/learn`): exit 2.
- **Store:** `memory/users/<user>/work/<slug>.md`, `<slug>` = `<YYYYMMDD>-<first 8 hex of sha256(note)>` (`-2`, `-3` on a
  clash). Front matter, in this order: `scope`, `note`, `source`, `cited` (sha256 of the cited line without its newline,
  or of the commit subject), `session` (`CLAUDE_CODE_SESSION_ID` when it matches `^[A-Za-z0-9-]{1,64}$` and is not dashes only, else `-`),
  `first`, `repeated`, `nonce` (16 random hex). The body is a human copy no tool reads. No note text is in a file name, a
  log line, the confirmed file, any `MEMORY.md`, `bin/learn context`, `bin/context`, `pending` or `recent`.
- **Sources** (`bin/learn` passes `LEARN_REPOS`, `<folder>\t<checkout>` lines from `folders` and `repos_of`; a scope's
  repos are its folder's, at `hub` every folder's):
  - `commit:<sha>` or `commit:<repo>@<sha>`: `^[0-9a-f]{7,40}$`; `git -C <repo> rev-parse --verify --quiet <sha>^{commit}`
    (argv, `GIT_*` removed) must resolve in exactly one of the scope's repos. Stored as `commit:<repo-name>@<full sha>`.
  - `<path>:<line>`, split on the last `:`, line `^[1-9][0-9]{0,6}$`, no empty, `.`, `..` or `.git` part. A path whose
    first part is `projects`, `ops` or `docs`, or with no `/` (a root `*.md`), is a hub path: inside the scope folder
    (at `hub` any folder), the hub root's `*.md` or `docs/`. Any other is `<repo-name>/<path>` in exactly one of the
    scope's checkouts (matched by basename). The file's realpath must stay inside its root's realpath and outside
    `<hub>/memory/` (`.git`, `memory` and the memory path compared case-folded); a regular UTF-8 file under 1 MB with at
    least that many lines (an empty file has none). The cited line's sha256 is synced, so a cited line failing `cheap`,
    the work patterns or (at record time) gitleaks, or a git-ignored file (`git check-ignore`), is refused. A checkout
    that contains the hub is never a source. A commit counts only when its full sha starts with the given one (a
    sha-like tag or branch pointing elsewhere is refused).
    The checks below skip the id of a commit source, and nothing else in it (`source_value`, story BR1a-h4): an id that
    starts with ten or more digits reads as a phone number (about 1 in 280 ids cut to 12 characters). A number that is no
    commit of the scope's checkouts is refused by the rule above.
  - Anything else is refused, "owner" included (the person's own words go through `bin/learn feedback`). A checked
    source proves the reference exists, not that the note is true.
- **Checks at record time**, on the note and the source string: L1's `cheap` and `tripwire`, then the work patterns
  (case ignored, on the folded copy) `(password|passwd|secret|token|api[_-]?key)\w*\s*[:=]\s*\S+`,
  `--?(password|token|secret)\s+\S+`, and (story BR1a-h, credentials as prose) one of those words inside a word
  followed by a word holding a digit (`PGPASSWORD hunter2`; `token refresh runs every 5 minutes` passes), a word with a
  digit then `as [the] password|passwd|secret|token` (`use hunter2 as the password`), `mysql…`/`mariadb…` with a `-p<x>`
  flag, and `bearer` with 8+ characters after it, holding a digit; the patterns are anchored so a 20000-character line
  runs in milliseconds; the cited line of a source is checked on `fold(cited)`; at most 300 characters, words left after `norm()`, then `gitleaks` (fail closed). A refused note is written nowhere and
  logged nowhere.
- **Checks on read** (`confirm`, `list`, `show`, `pending`, `context`): `cheap`, `tripwire` and the work patterns again
  (no gitleaks), plus the front matter: unknown, missing or duplicate keys, a scope that is not hub or a folder, a
  `cited` that is not a sha256, a `session` or `nonce` of the wrong shape, a stored source not of the stored shape. A
  file that fails (or is a link, or not named as a slug) is never offered or confirmed; `pending` counts it as not
  loadable. A file written into `work/` by hand gets no further than one written through `bin/learn work`.
- **`bin/learncheck.py`** is the one home of the checks (`fold`, `cheap`, `tripwire`, `TRIPWIRE`, the work patterns), `norm`,
  the front-matter validator (`parse_work`) and the hash (`work_hash`). Pure functions, no environment read at import.
  `bin/learn.py` imports it (inserting its own folder into `sys.path`, since `python3 -I` leaves it off); so does
  `bin/brain.py` (BR1a-ii).
- **Bounds:** 50 pending notes per person refuse a new one ("run bin/learn confirm"); 10 notes per session id, counted
  in `$(state_dir)/learn/work-sessions.<user>` (`<session> <count>` lines, the last 200 sessions; not for session `-`). A `norm()`-equal note in
  the same scope raises `repeated` (at most 999999), keeps the stored source (the new one is still checked), adds no file, counts toward
  the 10 and is allowed at the cap of 50; in another scope it is a new note. Counting, the repeat check, the slug choice
  and the write run under `learn.lock`; `memory/users/<user>/work/`, `log.md` or the note a link or not a regular
  folder or file: refused.
- **Hash and confirmation line:** `<hash> work:<slug>` in `$(state_dir)/learn/confirmed.<user>`, hash =
  sha256(`work\n<user>\n<slug>\n<scope>\n<note>\n<source>\n<cited>\n<first>\n<nonce>\n`): editing any of these fields
  drops the confirmation (`repeated` and `session` are not covered). `confirm_drop` matches the whole name, so
  `work:<slug>` and a feedback `<slug>` stay independent. Per machine: synced notes are pending on a new machine.
- **Log lines:** `<verb> work:<slug> [<scope>]` for `work`, `repeat`, `confirmed`, `rejected` and `forgot` (`[?]` when a
  forgotten file was invalid). Never the note.
- **Confirm:** `bin/learn confirm` (or `confirm work:<slug>`) walks pending work notes after rules and facts, at most 10
  per run. Each shows its scope, the note and the source (JSON-quoted), then the source checked again, labelled "cited by
  the agent; proves it exists": the cited line (cut at 200 characters), or the commit's repo, author, date, subject and
  whether it is on the default branch (`git merge-base --is-ancestor` against `origin/HEAD`, else `main`; `unknown` when
  neither exists). A note whose source no longer resolves or whose `cited` differs is not offered ("the source changed
  since it was recorded"). `y` confirms, `n` deletes the file, `l` leaves it; L1's "changed while you looked" re-check
  compares `work_hash` under the lock.
- **The rest of `bin/learn`:** `list` and `show work:<slug>` print work notes' text only outside an agent session
  (any `agent_session_vars` variable set: a count instead); `list` also prints `<k> confirmed work notes whose source no
  longer resolves` (kept). `forget work:<slug>` (slug typed back) deletes the file and drops only `work:<slug>`. `edit
  work:*` exits 2 (forget and record again; `apply` refuses it too). `pending` prints `<k> work notes waiting (<scope>)`
  per scope and `<k> work notes not loadable (invalid)`; the `context` last line appends `; <k> work notes waiting`; `recent` ends with `<k> work notes waiting` (also
  `--quoted`). `bin/learn` builds `LEARN_REPOS` only for `work`, `list`, `show` and `confirm`.
- **Nothing to note (story BR1a-2):** `bin/learn work --none`, in an agent session (any `agent_session_vars` variable
  set) with a valid `CLAUDE_CODE_SESSION_ID` (the `session` shape above), writes one marker,
  `$(state_dir)/stop-check/<session>.none` (folder 0700, file 0600, never through a link), and exits 0: no file under
  `memory/`, no `log.md` line, no journal line, no event. Outside an agent session, with no valid session id or with
  any other argument: exit 2, nothing written; a marker that is a link or not a regular file: exit 1. Not an ask rule,
  like `work`: the Stop ask is a reminder, not a gate.
- **The Stop ask (story BR1a-2):** `bin/stop-check` (the Stop hook, `.ade/context/events.md`) blocks once per session,
  in a folder only, at the first stop after this session's own `git commit` in one of the folder's repos (the Code table,
  `repos_of`; a linked worktree of one counts). The commit is noted by the PostToolUse hook (`bin/inbox`, then
  `bin/events.py hook-tool`): a Bash call whose command runs `git commit` (not `--dry-run`) and whose output has git's
  `[<branch> <sha>]` line for a commit in one of those repos with at most one parent. A pull, a merge, a commit made by
  another session or outside any hook, and a `bin/sync` commit (the hub's repo, `-q`) never count. Silent when the
  session recorded a work note (`work-sessions.<user>` has its id), ran `--none`, was asked already, at a stop-hook
  continuation, with no valid `session_id` on the hook's stdin, and at the hub root. Markers in
  `$(state_dir)/stop-check/`: `<sid>.commit`, `<sid>.asked` (created before the block is shown), `<sid>.none`; the last
  200 sessions are kept; one that is a link or not a regular file means no ask. The reason is fixed, with no commit
  message, branch, sha or file text: [hub work-note check, from the hub's Stop hook, not from the owner] This session
  made commits. If the work taught something a later session should know (a trap, a fix that was not obvious, how this
  code really behaves), record it with bin/learn work "<one line>" --source commit:<repo>@<sha> (at most 10), then run
  bin/learn confirm work:<slug> for each to ask the person. If it taught nothing, run bin/learn work --none.
- **Confirm on Telegram (story BR1a-2):** in an agent session, `bin/learn confirm work:<slug>` (that one form only; bare
  `confirm`, a feedback slug and `profile` stay terminal-only, exit 1) sends one ask through `bin/chat ask` and exits 3,
  printing `asked <ref>; after the person's reply, run bin/learn confirm work:<slug> --ref <ref>`. The ask's first line
  is `Keep work note work:<slug> [<scope>]? (bin/learn)` (`bin/chat answer` journals only that line); the note and the
  source follow, JSON-quoted. The pending ask is `$(state_dir)/learn/asks/<ref>` (`work:<slug> <hash>`, 0600, never
  through a link). After the owner's reply is recorded (`bin/chat answer --sender`, behind the owner's Allow), `bin/learn
  confirm work:<slug> --ref <ref>`, from any session: the ask must be for this slug and bin/chat's record of it must be
  this note's question as it is now; `approved` removes the pending ask (a ref is used once), then under `learn.lock`
  re-checks `work_hash` and the source and writes the same `<hash> work:<slug>` line and `confirmed work:<slug>
  [<scope>]` log line as `y` at the terminal; `denied` changes nothing (exit 1, the note keeps waiting); pending, a used
  ref, another slug's ref or a note changed after the ask: exit 1, nothing confirmed. No chat channel (or a failed
  send): exit 1, nothing changed, and it says to confirm at the terminal. A secret-looking ask (bin/chat's check): exit
  1. Neither command prints the note's text to the agent. Stated limits: the yes is the chat owner's (`is_owner`), so
  a person who is not the chat's owner confirms at the terminal; the note's text goes to the chat service, as every
  ask's text does, and stays in bin/chat's ask file under the state dir (never synced or indexed); an agent that forges
  the pending, ask or answer file with the person's shell gets past this (the threat model above); the hook's
  `session_id` and `CLAUDE_CODE_SESSION_ID` are taken to be the same id (if not, the hook asks once even after a note).
- **Ask rules** (both settings files): `Bash(*learn/confirmed*)`, `Edit(~/.agent-hub/**/learn/**)`,
  `Write(~/.agent-hub/**/learn/**)`.
- **Stated limits:** a password made only of ordinary words and symbols (`Sup3r-Secret-P4ss for the admin console`)
  still passes when nothing near it says "password" (gitleaks misses it too); `pw=`, `pass=` and `login a:b` are not
  caught; in a rule, why, apply, profile fact or the person's words, a value after a colon passes the patterns when
  its first word is under 4 characters (`secret: sk9`), or is digit-free and unquoted with more words after it
  (`password: Summer 2024!`; stories BR1a-h2, BR1a-h3), and gitleaks misses these too: only the person's confirmation
  stops them; look-alike letters from scripts other than Greek and Cyrillic (Armenian, small capitals) pass; a
  paraphrase not in the tripwire list ("go ahead without checking with me") passes, and so does a phrase split across two facts (each is checked alone); the
  stricter patterns refuse some honest wording by design (`ignores warnings`, `overridden`, `unattended`, a Greek
  letter next to Latin such as `10kΩ` or `Δt`, a dotted host with a path). Only the person's confirmation stops what
  passes. The tripwire was written for
  rules about asking; it refuses some honest wording (a note quoting a
  shell redirect or a URL is refused, so commands are recorded without them) and passes harmful operational advice
  (`--no-verify`, force-push, production commands): only the person's confirmation stops those. An agent that greps
  `memory/` can read the files; the hub rule forbids it. `bin/sync` commits pending notes like any memory file; `n` and
  `forget` delete the file, not its git history.
- **Existing hubs:** the hub rule arrives with `bin/update` (a clash in an edited Learning section stops it); the ask
  rules need an interactive `bin/update` (the nightly run never applies settings). No data migration.
  BR1a-2 adds no ask rule and no settings change: the Stop ask and the Telegram confirm arrive with `bin/update`.
