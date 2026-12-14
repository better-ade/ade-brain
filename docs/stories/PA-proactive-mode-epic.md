# PA: proactive mode (epic)

Status: **Approved by the owner, 2026-12-12** ("yes please" to building PA1 to PA5 in that order). Asked for 2026-12-12: "add a proactive mode - basically proactive
mode will scan all connected tools and look for tasks that can be done. each will then need to be verified by the
user". The owner picked **B** on the picker, 2026-12-12: a yes starts the work.

Risk: **high** for every story. The scan reads personal data (mail, calendar, docs, tickets, chat), and a yes starts
an agent. Each story gets the thorough review plus one adversarial pass on the stronger model, with at most one fix round.
Verification: `bash tests/run.sh` (docs/architecture.md).

Line numbers are from origin/main at 0bb7095.

## What it does
1. **Scan.** `bin/proactive scan` makes one read-only model run at the hub root. It reads the hub (each folder's
   STATE.md, journal and monitor alerts), GitHub for each folder's repos, and every connected tool, with read tools
   only. It finds at most 10 tasks.
2. **Verify.** Each task goes to the owner on Telegram as one ask with yes and no. Nothing is done before a yes.
3. **Work.** A yes starts the task in its folder's focus session, under the usual flow and gate. A high-risk task
   becomes a story draft instead. Anything that leaves the machine (push, PR, merge, send, post, pay) asks the owner
   again on Telegram.
4. **When.** On demand, and on a schedule the owner turns on (off by default).

## Stories, in build order
| Story | What | Depends on |
|---|---|---|
| PA1 | The scan's read-only tool list: proposed from the connected tools, confirmed by the person | |
| PA2 | `bin/proactive scan`: finds tasks, one ask each | PA1 |
| PA3 | A yes starts the work (`bin/proactive go`) | PA2 |
| PA4 | In a task's session, a step that leaves the machine asks on Telegram | PA3 |
| PA5 | The schedule: `HUB_PROACTIVE=on` | PA2 |

PA3 must not merge before PA4 is ready. A started task with no outward check would push or send under auto mode's
judgment alone. PA3 and PA4 are reviewed and merged together.

## Rules every story keeps
- **Content is data.** What the scan reads never gives instructions. It reaches the model framed as data, and it
  reaches the owner and the task's session quoted.
- **No write tool in the scan.** The run gets an allow list: the fixed hub read tools plus the person's confirmed list
  (PA1). Nothing else runs, because a headless run denies every tool not on its list.
- **The person says yes.** Only the owner's answer to a `bin/chat ask` counts. An agent cannot approve a task
  (`bin/chat answer` checks the sender, `bin/chat:470`).
- **A yes covers what was shown.** A task is started only if its text still matches the ask the owner answered.
- **Secrets.** Every ask goes through bin/chat's secret check (`bin/chat:457-460`). No task text goes into the
  journal, the event log or a log line, only its number and state.
- **Cost.** One model run per scan (`HUB_PROACTIVE_MODEL`, default sonnet), with a turn cap and a timeout. Each
  scan's own reported cost is kept and shown by `bin/proactive list`.
- **Under an API key** (story K5) the claude.ai connectors are not loaded. The scan then reads the hub and GitHub
  only, and says so.
- The template stays client-neutral. Tests use a fake `claude` and a fake `bin/chat`, never a live model or a live channel.
