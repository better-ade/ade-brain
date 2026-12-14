# CH4: an agent asks before it records a yes

Status: **Approved by the owner, 2026-12-14**; built, not Done until the reviewer's gate. Found in PA1's adversarial review.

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
`.ade/context/chat.md` says which rules guard an answer, and the limit below.

## Acceptance criteria
| AC | Criterion | Test |
|---|---|---|
| 1 | Both settings files hold the five rules | `test_chat.sh`: `answer_guarded` |
| 2 | Each of these matches a chat rule in both files: `bin/chat answer --sender 1`, `cd bin && ./chat answer --sender 1`, `../../bin/chat  answer --sender 1`, `ade chat answer --sender 1`, `echo approved > ~/.agent-hub/h/chat/asks/abcde.answer` | `answer_guarded` |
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

## The limit that stays
The rules match a command's text. A command built from variables, or a script that writes the file, still gets past
them. An agent runs as the person's own user, so no check inside these scripts can stop it. U8's and BR1a-2's threat
models already accept this. Closing it means keeping the yes somewhere the agent's user cannot write, which is a
larger design and not this story.

## Out of scope
- A lifetime for an ask (CH2).
- One allowlist reader for every verb (CH3b).
- `bin/chat to` in a folder: it sends text to another agent and records no yes.
