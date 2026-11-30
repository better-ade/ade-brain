# Note (not a story): who schedules `bin/sync --auto` (field report item 1d)

S3 (scheduled tasks) does not cover this: it is `bin/schedule add` for the owner's own tasks and never mentions sync.
The scheduler for `bin/sync --auto` is `bin/schedule install` (launchd on macOS; `ade-<hub>-sync.timer` on Linux;
every 30 minutes; `HUB_AUTO_SYNC=0` removes it). Documented in `.ade/context/auto-sync-and-monitors.md` and `platform.md`.
It is run by the owner through `bin/setup` / `ade setup`; ade-cli runs it after `ade hub new`. `bin/adopt` lists it under
"left to do by hand", and `bin/update` (U1, nightly) rides on that same job: a hub updated from before it never got a job
unless someone ran `bin/schedule install`.
Gap, optional small story if the owner wants it: `bin/doctor` WARN "no sync job: bin/schedule install" when HUB_AUTO_SYNC=1 and
`bin/schedule status` shows none. Not drafted; no decision needed beyond yes/no.
