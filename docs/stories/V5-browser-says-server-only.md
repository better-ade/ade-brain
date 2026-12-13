# V5: `bin/browser` says "server only", and `status` does not call a Mac "missing"

Status: **Dropped 2026-12-13** (owner: "Ok"). PR #150 makes `bin/browser` work on a Mac, so "server only" would be wrong.
Before that: Draft (owner approved the idea, 2026-11-30). Risk: **low** (wording and one exit code in a status line).
Verification: `bash tests/run.sh` (docs/architecture.md). Paths may move under `hub/` after H1/H2.

## Today
`bin/browser` drives a headless Chromium that `bin/server install` puts on a server (login through Xvfb, x11vnc, noVNC).
On macOS there is none, so `bin/browser status` prints `missing  chromium (bin/server install)` and exits 1. A person
reads that as a broken install, and installs nothing useful; the usage line and `.ade/context/browser.md` never say the
tool is for servers only.

## The change
- The USAGE line and the contract (`.ade/context/browser.md`) say "server only".
- `status` on macOS prints `n/a  browser (server only: runs on a hub server, see bin/server)` and exits 0. On a server
  it is as today: `ready  chromium <path>`, or `missing  chromium (bin/server install)` and exit 1.
- `bin/doctor` shows no browser line on macOS (or `n/a`, never `MISSING`).

## Acceptance criteria (`tests/test_browser.sh`)
1. **usage_says_server_only**: `bin/browser` with no arguments prints "server only".
2. **contract_says_server_only**: `.ade/context/browser.md` contains "server only".
3. **status_mac_na**: with `uname` faked as Darwin, `status` prints `n/a`, not "missing", and exits 0.
4. **status_server_missing**: with `uname` faked as Linux and no chromium, `status` prints "missing" and exits 1 (unchanged).
5. **status_server_ready**: with a fake chromium on a Linux server, `status` prints `ready`, exit 0 (unchanged).

## Out of scope
Making the browser work on macOS; changing the login flow (B1).

Source: field report 2026-11-30, item 2.
