# R2: a review that is still running is shown before a merge

Status: **Draft** (owner approved the idea, 2026-11-30). Risk: **medium** (a hook that can stop or ask on `gh pr merge`).
Verification: `bash tests/run.sh` (docs/architecture.md). Paths may move under `hub/` after H1/H2.

## Today
A pull request was merged while its review was still running in another session; the finding that came back minutes
later had to become a follow-up. ADE has no merge command, so nothing looks: merges are `gh pr merge` or `git merge`
typed by a session, and `bin/sessions` (which lists focus sessions by ROLE and STATUS) is not consulted.

## The change
A PreToolUse Bash hook, `bin/merge-guard`, modelled on `bin/ssh-guard`. For a command that merges (`gh pr merge`, `git merge`
or `git push` into the default branch) it reads `bin/sessions`. If a session with ROLE `reviewer` and STATUS `busy` exists,
it answers `permissionDecision: "ask"` with the reason: "a review is still running: <name>, started <time>; merge
anyway?", so the owner decides with the review in view. No such session: it stays silent (allow). If `bin/sessions` fails
it asks nothing and logs one line (never blocks the owner on a broken helper). It is wired in `.claude/settings.json`
and `templates/folder-settings.json`; the settings merge in `bin/update` carries it (templates/owned-paths).

## Acceptance criteria (`tests/test_merge_guard.sh`)
1. **running_review_asks**: `gh pr merge 5` with a busy reviewer session returns an `ask` decision naming the session.
2. **no_review_silent**: the same command with no reviewer, or a reviewer that is idle or done, returns nothing.
3. **other_commands_silent**: `gh pr view`, `git commit`, `git push origin feature` return nothing.
4. **default_branch_push_asks**: `git push origin main` with a busy reviewer asks.
5. **sessions_failure_does_not_block**: a failing `bin/sessions` returns nothing and exit 0.
6. **hook_installed**: both settings files list `bin/merge-guard` as a PreToolUse Bash hook, after `bin/ssh-guard`.

## Out of scope
Blocking a merge; a review run as a subagent inside one session (not visible to `bin/sessions`); GitHub-side checks.

Source: field report 2026-11-30, item 8.
