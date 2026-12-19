# CH4: an agent asks before it records a yes

Status: **Done (2026-12-14): the reviewer's gate green on 7e66e78.** Approved by the owner the same day. Found in PA1's adversarial review.
The deny rule under "The fix round" was approved by the owner the same day, after this story's own review.

Risk: **high** (it guards every approval given by chat). Review: thorough plus one adversarial pass. Verification:
`bash tests/run.sh` (docs/architecture.md). Outside check: the reviewer's full run. Specialist: none.

## Why
A yes given by chat lets a command go on: `bin/link`, `bin/proactive tools`, `bin/learn confirm` and the nightly
update all read it. The yes is a small file in the state folder, written by `bin/chat answer`.

At the hub root, an agent must ask before it runs `bin/chat answer`. Two ways round that are open:
1. **In a folder** (a focus session), no rule covers `bin/chat answer`. An agent there can record a yes itself. The
   sender check does not stop it: it checks that the id is on the allowlist, and the agent supplies the id.
2. **Anywhere**, no rule covers writing the answer file directly.

Neither has been seen in use. Both were found by reading the code and, for the second, by a reviewer's test.

## What it does today
`.claude/settings.json:15-18` (hub root; `templates/folder-settings.json` has none of these four):
```json
      "Bash(*bin/chat answer*)",
      "Bash(*ade chat answer*)",
      "Bash(*bin/chat to *)",
      "Bash(*ade chat to *)",
```
`bin/chat:491-492`, what every caller reads:
```bash
  asked) [ $# -eq 2 ] && [[ "$2" =~ ^[a-z]{5}$ ]] || usage; [ -f "$ASKS/$2" ] || { echo unknown; exit 2; }
    if [ -f "$ASKS/$2.answer" ]; then awk '{print $1; exit}' "$ASKS/$2.answer"; else echo pending; fi ;;
```

## The change
`templates/folder-settings.json`, `permissions.ask`:
```diff
       "Bash(*ade chat send*)",
+      "Bash(*/chat *answer*)",
+      "Bash(*ade chat*answer*)",
+      "Bash(*chat/asks*)",
+      "Edit(~/.agent-hub/**/chat/asks/**)",
+      "Write(~/.agent-hub/**/chat/asks/**)",
```
`.claude/settings.json`, `permissions.ask`:
```diff
       "Bash(*ade chat answer*)",
+      "Bash(*/chat *answer*)",
+      "Bash(*ade chat*answer*)",
+      "Bash(*chat/asks*)",
+      "Edit(~/.agent-hub/**/chat/asks/**)",
+      "Write(~/.agent-hub/**/chat/asks/**)",
```
Both files, `permissions.deny` (the fix round):
```diff
       "Edit(~/.config/ade/browser/**)",
+      "Edit(~/.agent-hub/**/chat/asks/**)",
```
`.ade/context/chat.md` says which rules guard an answer, and the limit below.

## Acceptance criteria
| AC | Criterion | Test |
|---|---|---|
| 1 | Both settings files hold the five ask rules and the deny rule | `test_chat.sh`: `answer_guarded` |
| 2 | Each of these matches a chat rule in both files: `bin/chat answer --sender 1`, `cd bin && ./chat answer --sender 1`, `../../bin/chat  answer --sender 1`, `ade chat answer --sender 1`, `echo approved \| tee ~/.agent-hub/h/chat/asks/abcde.answer` | `answer_guarded` |
| 3 | None of these matches a chat rule: `bin/chat asked abcde`, `bin/chat status`, `bin/chat forward` | `answer_guarded` |
| 4 | A folder made by the template, and an existing folder after an update, both get the rules | the suite that covers folder settings; the builder names it |
| 5 | `.ade/context/chat.md` names the rules and the limit | `answer_rules_documented` |
| 6 | `bash tests/run.sh` passes | the verification command |

## Builder's notes (2026-12-14)
- **AC4, an existing folder is not changed by the update itself.** No update rewrites a folder's settings. After it,
  `bin/doctor` names the missing rules per folder, and `bin/new --settings <folder>` adds them (the old file stays as
  `.bak`). Until someone runs it, that folder is unguarded. This is how the paste guard (K2) and the ssh guard (X1)
  reached old folders. Test: `answer_guarded`. The owner decides whether that is enough.
- **Side effect:** the rules match text, so `bin/chat say`, `ask` or `to` with "answer" in the message also asks.
- The samples were matched as globs in the test, not in a live Claude Code session.
  **Out of date since the review (2026-12-14, reviewer):** AC2's five samples have since been run in live Claude Code
  sessions (2.1.346); see "The fix round" and "Verification". The test still matches its samples as globs.

## The fix round (2026-12-14)
The review ran the rules in a real Claude Code session (2.1.346) against a local stand-in for the API. It found one
material gap: `echo approved > ~/.agent-hub/h/chat/asks/abcde.answer` ran with no prompt. Claude Code matches neither a
`Bash(...)` nor an `Edit(...)` ask rule against a redirect's target. AC2 listed that command, and the test passed it
because the test matched the whole command text. An `Edit(...)` deny rule does stop it.
- The deny rule is in both settings files. AC2's sample is now the `tee` form, which the ask rules do catch.
- `bin/doctor` names the deny rule when a folder's `deny` list lacks it. An ask rule has the same text, so a search of
  the whole file would miss that.
- **Live check, by the builder** (same method, default and auto mode). Without the rule (folder file, default mode), five
  forms of redirect and `cd .../chat && echo approved > asks/x` wrote the answer file. With it (both files, both modes),
  those six, `tee` and the Write tool were all refused and no file was written. `bin/chat answer` still asked, and in
  default mode a write to another file in the state folder still ran.
- The suite cannot run this check (it needs the `claude` program), so `answer_guarded` checks only that the rule is there.

## Verification
Reviewer (a subagent that did not build it), 2026-12-14, on 7e66e78 in a clean detached worktree:
```
bash tests/run.sh   # exit 0, 70 ok, 0 FAIL, 3087 s
```
- CI on PR #160 at the same commit: macOS pass (51m30s), Linux pass (29m19s).
- **Live check**: Claude Code 2.1.346 against a local stand-in for the API, in a scratch hub with the real settings files,
  hooks and `bin/chat`; the hub root and a new folder, default and auto mode. Six ways to redirect into an answer file,
  `tee`, `cp` and the Write and Edit tools were refused, and no answer file was left. In auto mode `bin/chat answer`
  asked: allowed, it recorded the answer; refused, it recorded nothing.
- **Tests**: on 1be7625, taking any one of the five ask rules out of either file failed `answer_guarded`. On 7e66e78, 10 of
  11 breaks (the rules, the doctor check, `chat.md`) were caught; the other removed one line of a bullet whose next lines
  still say the same.
- **Review**: one thorough and one adversarial pass, one fix round; nothing material left.
- **Not tested**: auto mode's real safety check (not available in the stand-in), an Allow tapped in Telegram, Gemini
  sessions, other Claude Code versions.

## Open points (2026-12-14, from the review; none material, none fixed here)
1. `cd bin && bash chat answer --sender 1` matches no rule: there is no `/` before `chat`. Auto mode's own safety check
   still sees it; where `Bash` is allowed outright, it runs. Closing it needs another rule, so the owner's yes.
2. `bin/new --settings <folder>` does not merge the owner's own edits: they are only in `settings.json.bak`, and a second
   run overwrites that. Older than this story, but doctor's new warning sends every old folder there.
3. `bin/doctor` does not check the hub root's settings for these rules. For the ask rules it searches the whole file, so a
   rule under `allow` counts as present, and so does a missing `Edit` ask rule when the deny rule is there.
4. `hub.conf` and the `learn` files have the same redirect gap: their ask rules do not stop `echo x > hub.conf`.
5. When a folder's `settings.json` is not valid JSON, doctor says the deny rule is missing, not that the file is broken.

## The limit that stays
The rules match a command's text. A command built from variables, or a script that writes the file, still gets past
them. An agent runs as the person's own user, so no check inside these scripts can stop it. U8's and BR1a-2's threat
models already accept this. Closing it means keeping the yes somewhere the agent's user cannot write, which is a
larger design and not this story.

## Out of scope
- A lifetime for an ask (CH2).
- One allowlist reader for every verb (CH3b).
- `bin/chat to` in a folder: it sends text to another agent and records no yes.
