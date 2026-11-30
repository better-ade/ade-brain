# S3: scheduled tasks (`ade schedule`)

Status: **Approved** (owner, 2026-11-28: "let's also create a skill for scheduling tasks ade schedule or ade email
sending too"; scheduled sends "Asks on Telegram"). Risk: **high** (unattended agents, sends on the owner's behalf).
Verification: `bash tests/run.sh` (docs/architecture.md).

## The change
1. `bin/schedule add "<task>" --folder <folder> --every "<when>"` (`ade schedule` runs it): `<when>` is a time and
   days ("fri 16:00", "weekdays 09:00", "daily 07:30", "every 2h"), local time. It adds a launchd job (macOS) or a
   systemd user timer (Linux), like the hub's own jobs. `list` shows id, folder, when, task and last result; `remove
   <id>`; `run <id>` runs one now. The owner adds schedules at the terminal or in the main session; an agent may
   propose one, and adding it asks the owner first (settings ask rule).
2. **A run** starts a headless focus session in the folder with the task, its context and hooks, and the folder's
   model (bin/roles), with a time limit (default 30 min). Its result is a journal line and a Telegram message.
3. **Sends ask on Telegram.** Reading and drafting run unattended; anything others see or that costs money (an email,
   a post, a message, a push, a merge) waits for the owner's Yes on the owner's own Telegram bot, showing exactly what
   and to whom ([Yes] [No] [Show]); no answer in 2 hours drops it and says so. Without Telegram set up, a send is left
   as a draft and reported. This shares the Telegram yes/no buttons with B1 and U9 (built once, by whichever is first).
4. A schedule never stores a secret; it names folders and tasks only.

## Acceptance criteria (each named by its test, test_schedule.sh)
1. **sched_add**: `add` writes one job per schedule (a fake launchd/systemd dir) at the right times; bad `--every`
   is refused with an example.
2. **sched_list_remove**: `list` shows each schedule and its last result; `remove` unloads and deletes it.
3. **sched_run**: a run starts a focus session in the folder with the task (a fake claude), stops at the time limit,
   and writes the journal line and the Telegram message.
4. **sched_send_asks**: a send in a run waits for the Telegram Yes (a fake bot API); No or 2 hours drops it; without
   Telegram it stays a draft.
5. **sched_agent_asks**: adding a schedule from an agent session hits the ask rule.
6. **sched_no_secret**: no schedule file holds a secret's value (scan).

## Out of scope
Calendars, one-off reminders to people, schedules on the remote box (later).
