# SB1: focus agents run in a sandbox by default

Status: **Draft (2026-11-29)**, for the owner's approval. Owner asked for it: "yes please" (the three security stories).
Risk: **high** (access: what an agent can read and run on the owner's machine).
Verification command: `bash tests/run.sh`.

## The problem
Focus sessions (`bin/work`) and the main session run on the owner's machine as the owner. They can read `~/.ssh`,
the Claude sign-in, other clients' hubs and anything else in the home folder. A prompt injection in a page, ticket,
log or dependency README then has the owner's whole reach. `bin/agent` already clears the environment
(`ALLOWED_ENV`), but not the filesystem.

## Goal
A focus agent sees its own folder (and its project repos), the hub files it needs, and nothing else in the home
folder, unless the owner opens more. The main session is unchanged in this story.

## Design (the architect confirms the mechanism live before the build, and records it in an ADR)
- Use Claude Code's own sandbox (its settings, macOS Seatbelt / Linux bubblewrap), written by `bin/work` into the
  focus session's settings. No new container runtime is needed.
- Allowed writes: the focus folder, its `repos/`, its worktrees, the hub's journal and STATE files. Allowed reads: the
  same plus the hub's rules and context. Denied: `~/.ssh`, `~/.aws`, `~/.config/gh`, Claude's credential files,
  other hubs, the key store files.
- `git push` and `gh` keep working through the guard's ask, using the credential helper outside the sandbox.
- `HUB_SANDBOX=off` in the committed hub.conf (owner only, policy key) turns it off; `bin/doctor` says when it is off.
- On a platform where the sandbox cannot start, the focus session refuses with one line naming the fix, rather than
  running unsandboxed silently.

## Acceptance criteria (tests/test_sandbox.sh)
1. `sandbox_settings_written`: `bin/work` writes the sandbox settings for a focus session, with the allowed paths.
2. `sandbox_denies_secrets`: the settings deny `~/.ssh`, `~/.config/gh`, Claude's credentials and the key store.
3. `sandbox_policy_off`: `HUB_SANDBOX=off` from the committed hub.conf turns it off; set from the environment or
   `.local/hub.conf`, it is ignored.
4. `sandbox_unavailable_refuses`: no sandbox support means exit 2 with one line; nothing starts.
5. `sandbox_doctor_line`: `bin/doctor` reports the sandbox state.
6. `sandbox_push_still_asks`: a push from a sandboxed session still reaches the guard's ask.

## Out of scope
The main (hub-root) session; network limits (SB2); containers or VMs (the ADE Computer covers that).
