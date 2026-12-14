# CT1: Telegram and the hub's schedule run on an ADE Computer

Status: **Approved (owner, 2026-12-13: "yes please", option a: the runner in the hub)**. Proposed 2026-12-13, from the owner's "refine the computer and
telegram integration". Risk: **high** (it starts a kept-running agent session that answers a chat, and runs the hub's
unattended jobs). Review: thorough plus one adversarial pass. Verification: `bash tests/run.sh` (docs/architecture.md)
here; ade-computer's own suite for its half.

## Why
On Linux the hub runs its jobs through systemd user units: `bin/schedule install` writes `ade-<hub>-{sync,briefing,
monitor}.timer` and the kept-running `ade-<hub>-chat.service`, then `systemctl --user enable --now`. The ADE Computer
image runs `tini` as PID 1 (`image/Dockerfile:21`), with no systemd and no cron. So on an ADE Computer container:
- `bin/schedule install` stops at `systemctl --user failed (no user session bus?...)`;
- the Telegram chat runs only while a terminal holds `bin/chat start`, and it ends with that terminal;
- `bin/sync --auto` never runs, so nothing syncs, the briefing never comes, and U8's "the next sync applies your yes"
  never happens.

A plain Ubuntu machine set up with `install.sh --tools` has systemd and is not affected.

## How it works (proposed)
1. **Hub:** `bin/schedule run` is a foreground runner for a machine with no user service manager. It keeps `bin/chat
   start` running (with the same crash-loop stop as the service, story R1), runs `bin/sync --auto` every 30 minutes, and
   runs the briefing at `HUB_BRIEFING_HOUR` on weekdays. It runs the same commands, environment and PATH that the
   systemd units carry. One runner per hub (a lock in the state folder).
   `bin/schedule install` on Linux, when `systemctl --user` has no bus *and* `/etc/ade-computer-image` exists, writes
   `$(state_dir)/schedule/run` (the jobs it would have enabled), says "the ADE Computer starts these", and exits 0.
2. **ADE Computer:** the image's start script starts `bin/schedule run` as the `ade` user for each hub that has a
   `$(state_dir)/schedule/run` file. It stops the runner with the container.
3. **Telegram:** `bin/chat setup` on an ADE Computer prints the same steps. Step 2 stores the token through `bin/keys
   set telegram`, which uses `pass` or the file store (0600) there, never the image. Bun and Claude Code already ship
   in the image.

## The change (sketch: the build writes the full code)
`bin/schedule:77` (the bus check), now:
```bash
           systemd_user daemon-reload || { echo "schedule: systemctl --user failed (no user session bus? turn lingering on, then log in again)" >&2; exit 1; }
```
```diff
-           systemd_user daemon-reload || { echo "schedule: systemctl --user failed (no user session bus? turn lingering on, then log in again)" >&2; exit 1; }
+           if ! systemd_user daemon-reload; then
+             # story CT1: an ADE Computer has no user service manager: record the jobs; its start script runs bin/schedule run
+             [ -f /etc/ade-computer-image ] || { echo "schedule: systemctl --user failed (no user session bus? turn lingering on, then log in again)" >&2; exit 1; }
+             mkdir -p "$(state_dir)/schedule" && printf '%s\n' $JOBS > "$(state_dir)/schedule/run"
+             echo "schedule: the ADE Computer runs these jobs: $JOBS (bin/schedule run)"; exit 0; fi
```
`bin/schedule` gains `run` (new; about 40 lines with its loop, lock and R1 stop). On the ADE Computer side,
`image/` adds a start script run by `tini` that starts `su ade -c '<hub>/bin/schedule run'` for each recorded hub.

## Acceptance criteria
Hub (`tests/test_schedule.sh`, fakes only: no real systemd, no bot token):
1. **sched_computer_install**: with `systemctl --user` failing and the image marker present, `install` exits 0, writes
   `schedule/run` with the jobs, and writes no unit. Without the marker it still fails as today.
2. **sched_run_jobs**: `bin/schedule run` with a fake clock runs `bin/sync --auto` every 30 minutes and the briefing
   once on a weekday at the set hour.
3. **sched_run_chat**: the runner restarts `bin/chat start` when it ends and stops after R1's crash-loop limit,
   telling it once.
4. **sched_run_one**: a second `bin/schedule run` for the same hub refuses (exit 2).
5. **sched_run_agent**: `bin/schedule run` refuses in an agent session.
6. The suite passes.

ADE Computer (its tests): 7. the start script starts one runner per recorded hub, as `ade`, and none as root.

## Decision
- **The runner lives in the hub** (`bin/schedule run`; owner, 2026-12-13). The ADE Computer only starts it. Not chosen: a
  supervisor in the image (a second service format to keep in step with systemd's).

## Out of scope
- The Telegram plugin preinstalled in the image (`/plugin install` needs the person's Claude sign-in).
- systemd inside the container.
- ade-mobile.
