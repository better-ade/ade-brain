# CT2: only a person installs the scheduled jobs

Status: approved by the owner 2026-12-14. Risk: **medium** (a refusal in two scripts; no new access).
Follows CT1 (`bin/schedule run` is refused in an agent session; `install`, which starts the same jobs, was not).
Verification command: `bash tests/run.sh`.

## Problem
`bin/schedule install` makes unattended work on the machine: briefings that start Claude sessions, a sync every 30
minutes, the Telegram chat. `bin/schedule run` already refuses an agent session. Nothing stopped a session from running
`install`, so an agent could give itself jobs that outlive it.

## Acceptance criteria
1. `bin/schedule install` in an agent session (any variable `agent_session_vars` names) exits 2 with one line that says a
   person runs it, and writes and loads nothing, on macOS and on Linux. A dry install is refused too.
   `schedule_install_agent`
2. `status` still answers in an agent session, and `uninstall` is unchanged. `schedule_install_agent`, `schedule_install`
3. `bin/server install` in an agent session still sets the machine up, leaves the jobs out, says which command the person
   runs, and ends as before; run again by a person, it installs them. `jobs_wait_for_a_person`

## Limits
- This stops an agent that follows the normal path. An agent that clears its own session variables is not stopped here;
  that is what the permission rules and the hub's guards are for.
- ade-cli's Telegram setup and `ade doctor` repair call `bin/schedule install`: run by a person they work as before. Run
  by an agent they now fail with the line above. Telegram setup stops the chat before it installs again, so there the
  chat stays off until a person runs `bin/schedule install`.
