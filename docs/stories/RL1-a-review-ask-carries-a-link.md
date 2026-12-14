# RL1: a review ask carries a link

Status: **Approved (2026-12-06)** by the owner: "if agent is asking me to review, it needs to provide me with a link
that I cna open", then "yes it needs to be added on the hub rules plese".

Risk: **low** (a hub rule's text, covered by a test). Review: none beyond the verification command.
Verification: `bash tests/run.sh` (docs/architecture.md), run by the reviewer.

## Why
An agent asked the owner to review a report and gave a path on its own machine. The owner follows from a phone
(Telegram), where a path opens nothing.

## The change
### 1. A hub rule in `templates/hub/CLAUDE.md`, after "Telegram replies"
`templates/hub/CLAUDE.md:36-37`
```
  a bare "1" or "yes" without the ref is no answer).
- **Telegram is the switchboard to the focus agents.** `/agents` → reply with `bin/chat agents` (in a code block).
```
```diff
   a bare "1" or "yes" without the ref is no answer).
+- **A review ask carries a link.** When you ask {{OWNER}} to review or approve something, give a link they can open
+  from their phone: the PR, issue or commit URL; for a report, plan or diff, its GitHub URL once pushed, or the file
+  itself in the chat (`bin/chat send --document <file>`). Never only a path on this machine.
 - **Telegram is the switchboard to the focus agents.** `/agents` → reply with `bin/chat agents` (in a code block).
```

### 2. The check in `tests/test_chat.sh`
A `review_link_rule` check beside `telegram_style_rule`, in `CHECKS` and in the run list.

## Acceptance criteria (`tests/test_chat.sh`)
1. **review_link_rule**: `templates/hub/CLAUDE.md` holds "A review ask carries a link", "the PR, issue or commit URL",
   "bin/chat send --document" and "Never only a path on this machine".

## Out of scope
- The "Telegram replies" rule's "full text in <path>" for other long output.
- The ADE method's own rules (ade-method).
- Existing hubs get the rule through `bin/update` as usual; nothing else changes there.

## Verification

Reviewer, 2026-12-06, commit bb9b99c (clean detached worktree), command `bash tests/run.sh`:

```
ok    test_work.sh
ok    e2e_adopt.sh
ok    e2e_keys_link.sh
ok    e2e_keys.sh
ok    e2e_share.sh
EXIT 0
```

64 ok lines, 0 FAIL lines, exit code 0. `review_link_rule` in tests/test_chat.sh asserts the four named strings and is in CHECKS and the run list. The diff touches only the story, templates/hub/CLAUDE.md and tests/test_chat.sh.
