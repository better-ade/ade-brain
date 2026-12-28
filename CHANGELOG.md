# Changelog

## 1.7.0

Share a prompt with someone, or load one they sent you.

- **Share a prompt (PS1):** `bin/prompt share [file]` prints a text as one block to copy and send. It refuses a text
  that holds a key.
- **Load a prompt (PS1):** `bin/prompt load [--save <name>] [file]` prints a block you received under a warning, with
  control and hidden characters removed.

## 1.6.0

ADE Browser for focus agents.

- **The extension in a folder (BX7):** a folder that opts in uses your own browser through the ADE Browser extension.
- **Browser opened when closed (BX18):** the hub starts Chrome or Brave when it is not running, never headless.
- **Automation mode (BX19, BX20):** off by default. A folder needs `HUB_BROWSER_AUTO_<FOLDER>=1` in `hub.conf` and the
  switch on in the extension's popup; other folders are asked for every act. Existing folders get a doctor warning until
  `bin/new --settings <folder>`. Not yet tried in a real browser.
- **Ask rules (BX10):** bot, browser and computer tools stay ask-first in auto mode.

## 1.5.0

The first parts of ADE Browser, more model providers, and a proactive scan.

- **ADE Browser, hub side (BX2 to BX6, BX9, BX11):** `bin/browser extension install` puts the native host in place for
  Chrome and Brave; `bin/browser_mcp.py` reads and acts in the one tab you share. Agent sessions do not use it yet: their
  browser is still Playwright until BX7.
- **Every browser act asks (V9a):** `run_code_unsafe` is denied.
- **Browser on a Mac:** `bin/browser` finds or installs Chromium and opens the login window there.
- **More providers (SP4, SP5):** GLM, MiniMax, OpenRouter and Ollama rows, shipped off.
- **Proactive scan (PA1, PA2):** `bin/proactive scan` looks for tasks with only the tools you allowed, and asks about
  each. It leaves erase, refund and deploy tools out of its proposal.
- **Chat (CH4):** an agent asks before it records your answer.
- **Time limits (TF1):** a passed deadline reads as a timeout, and a mistyped limit still stops the command.
- **Keys (KP2):** `bin/keys share` shows both ends of a long age key.

- **A new chat session keeps its bot token file:** the ended session's cleanup could delete the `.env` the next start had just written. Both now hold a lock.
- **Sync health monitor:** `templates/scripts/sync-health.sh` alerts on 2+ failed auto-sync runs or no good run for 2 h, one alert per outage, cleared when sync recovers; `bin/sync --auto` now logs `blocked by gitleaks: <file>:<line> rule <id>` (redacted) when a commit is refused.

## 1.4.0

A hub can read other hubs, an update that needs a yes can get it from Telegram, and the schedule and Telegram run on an
ADE Computer (HS3a, HS3b, U8, CT1). Also 1Password as a key store, work notes you confirm on Telegram and can search,
key sharing with the newest age, and sessions, briefings and checks that follow each folder's checkouts.

- **Link another hub, read-only (HS3a, HS3a-2):** `bin/link` links a hub you can read, and `bin/sync --auto` keeps it
  fresh within a time budget. A hub still has one writer (ADR 0011). `bin/doctor` names a link that could not be
  refreshed, and why.
- **Read a linked hub safely (HS3b):** `bin/context hubs/<name>` is the only way its text reaches an agent: quoted,
  capped, and from the commit that was fetched. Session start shows one line per link; the briefing and the brain read
  none.
- **Say yes to an update from Telegram (U8):** a release that changes hooks, permission rules or folder settings asks
  in the chat when it is locked to you. Your `1 <ref>` and Allow apply that release and that plan only, after the same
  checks. A clash still needs a terminal.
- **The schedule and Telegram on an ADE Computer (CT1, CT2):** `bin/schedule install` there records the jobs, and
  `bin/schedule run` keeps the chat, the sync, the monitor and the weekday briefing going. ADE Computer 0.1.6 and later
  starts it. Only a person installs or runs the schedule, never an agent session, on any machine.
- **Work notes you can search (BR1a-ii, BR1a-2, BR1a-h4):** the Stop hook asks once per session for a work note after
  the session's own commit. You confirm one at your terminal or on Telegram, and the brain then finds it in its folder.
  A commit id made of digits is no longer refused as a phone number.
- **Keys from 1Password (OP1):** `HUB_SECRET_STORE=1password` with `HUB_OP_VAULT` in `hub.conf` reads keys from that
  vault through `op` and keeps no copy. You add and delete items in 1Password itself.
- **Work on a new repo in one command (W2):** `bin/work <folder> <repo>` registers a repo of the hub's own org that the
  folder does not list yet, clones it and opens the session.
- **Keys from age 1.4 (KP1):** `bin/keys share` and `receive` take the post-quantum keys that `age-keygen` now makes by
  default. Sealing to one needs age 1.3 or later.
- **Folders that use another folder's repos:** `bin/work` starts in the folder with the owners' checkouts added.
  `bin/briefing <folder>` gives a short briefing for one folder, `bin/doctor` reports missing checkouts, and
  `HUB_CODE_DIR` in `hub.conf` says where new ones are cloned.

## 1.3.0

The agents record what the work taught, a brainstorm ends in a picker, and a hub server's node comes from nodejs.org
(BR1a, PK1, V7). Also keys of your own, review links, and secret checks that fail closed.

- **What the work taught (BR1a-i):** `bin/learn work` records a work note with a checked source. It waits, unseen,
  until the person confirms it; confirmed notes become searchable in BR1a-ii.
- **The learn checks hold (BR1a-h, BR1a-h2, BR1a-h3):** the checks on rules, profile facts and work notes also run on
  a folded form, so look-alike spellings (marks, fullwidth letters, mixed scripts, other colons) no longer get past. A
  rule may say "the token:" without giving one, and a lone word after "password:" counts as the password.
- **A brainstorm ends in a picker (PK1):** `bin/choose` turns a brainstorm's options into one page to pick from, each
  with its source and diff; `--chat` sends them as one numbered message. A hub rule says when to use it.
- **A review ask carries a link (RL1):** a hub rule: asking the owner for a review means a link they can open, never
  a local path.
- **Keys of your own (K4):** `bin/keys set <name>` stores a key for any service (Fish Audio, ElevenLabs, ...) under its
  own name; `bin/keys` lists it, name only, and `bin/keys forget <name>` removes it.
- **Secret checks fail closed (SC1):** a crashed secret check no longer reads as "no secret"; `bin/chat ask` and
  `bin/choose --chat` refuse the message instead.
- **The hub's node on Linux comes from nodejs.org (V7, V7b, V7c):** `bin/server` installs node 24.22.3, its sha256
  pinned, into `~/.local/node` instead of apt's node 18, so the agents' browser starts on a fresh Ubuntu hub. node, npx
  and npm are linked into `~/.local/bin` for login shells, also on a server set up before.

## 1.2.0

The brain gets a score, and a hub from before the first release finds the commit it came from (BR2, U7).

- **A score for the brain (BR2):** `bin/brain eval` runs the owner's questions in `memory/brain-eval.md` through the
  same search and reports hit@1, hit@5 and MRR, overall and per folder, with every miss and its top 3 results. Rows
  marked `agent` wait until the owner changes them to `owner`. Each run is logged in `.local/brain-eval.log`
  (`--trend` shows the last 10), and session end journals a drop in hit@5 of more than 0.05.

- **A hub copied before the first release finds the commit it came from (U7):** with no `.ade/template.json`,
  `bin/update` matches the hub against every template commit up to the newest release, not only the releases, says
  which commit it came from, and remembers it in `.local/template.json`; a clash's stop message names the two ways
  through (take the release's side, or move the edit out of the template-owned file).

## 1.1.1

Older hubs can take a release, and the update's checks pass in a real hub (U2, U3).

- **A hub from before `bin/update` can take a release (U2):** `HUB=<hub> <release checkout>/bin/update` uses the
  release's own `bin/update.py` when the hub has none, so `ade update` can bring an older hub onto the updater.
- **The update's checks pass in a real hub (U3):** the release's tests run in a clean checkout of the release commit
  the plan came from, never in the hub's worktree, so a hub's older docs and contracts or its own folders no longer
  turn the gate red; the files merged with the owner's edits are laid over that checkout first, so the tests run on
  what the hub gets, and the tests see none of the owner's `AGENT_*` settings; `bin/doctor` still runs on the updated
  hub. The summary before the yes says where each half runs.

## 1.1.0

Hubs keep themselves up to date: `bin/update` takes the template's releases, and `bin/sync --auto` applies them nightly
(U1). Also Kimi and Qwen rows, ade in your own terminal, `bin/ssh`, focus check-ins, and fixes.

- **A hub takes the template's releases with `bin/update` (U1, ADR 0008):** a hub was a copy that never heard from the
  template again. `bin/init` now records the release in `.ade/template.json`; `bin/update` fetches ade-brain's
  `vX.Y.Z` tags, shows what changes, asks once, and applies it in a temporary worktree on `ade-update/<release>`: the
  owner's edits merged three ways (`templates/owned-paths`), settings merged as JSON (only the release's own change, shown before the yes), new `hub.conf` keys appended
  (`templates/hub.conf.defaults`), the gate run, one commit as the owner, then a fast-forward; a clash or a red gate
  leaves the hub as it was. `bin/sync --auto` runs `bin/update --nightly` once a day (`HUB_UPDATE=auto|ask|off`,
  default auto); hook, permission, folder-settings, persona front-matter, `.githooks/`, owned-paths and major changes always wait for a yes; a release with an unsafe path is refused. The session
  start and the briefing say once a day when a newer release is out. A hub from before this is matched to its release. Under bash 4+ (Linux), `bin/init` gave the persona agent its whole text as `name:`; it is the slug again.
- **Kimi and Qwen behind Claude Code; GLM and Muse dropped (SP2):** `kimi` (Moonshot AI) and `qwen` (Alibaba Cloud Model Studio) are provider rows used like `deepseek`, owner-only and with no go for any feature until the owner's live spike (`.ade/context/engines.md`); `bin/keys set kimi|qwen` stores their keys. The `glm` row and the `muse` key tool are gone. **Upgrading a hub:** remove `glm` from `HUB_PROVIDERS_ALLOWED` and from every `HUB_ROLE_*` in `hub.conf` (`bin/doctor` flags an allowlisted provider that no longer has a row), and, if you stored them, delete the old keys with `bin/secret --forget zai-api-key` and `bin/secret --forget meta-model-api-key`. A provider session also sets the fable slot to the row's opus model, and redaction now hides any value named as a key (header, Bearer, `*_API_KEY`, `*_AUTH_TOKEN`, JSON-quoted too).
- **In your own terminal, the hub makes sure ade is there and the agent knows its commands (T1):** the session start (`bin/context`, hub root and folder sessions) installs a missing `ade` in the background with ade's published installer (one at a time, logged under the hub's per-machine state, a failure reported on the next start; `HUB_ADE_INSTALL=off` in hub.conf turns it off), or prints its version and tells the agent to run `ade help` first. The hub rules' Tools section has an ade line; `bin/setup` installs it, `bin/doctor` reports it. The hub rules and README also name the four ways a task runs (a subagent, deep work, `ade dispatch`, a second opinion), and the main agent names the one it picks (`.ade/context/ade-install.md`).
- **Agents reach servers through `bin/ssh <name>` without holding a key or a password (X1):** each server is `ops/access/<name>.conf` (`HOST`, `USER`, `PORT`, `JUMP`, `AUTH=key|password`, `PROD=0|1`; names and locations only, checked and never sourced; `.ade/context/access.md`). A key comes from the developer's ssh-agent (`BatchMode=yes`, no `-i`); a password from `bin/secret --set ssh.<name>`, handed to ssh alone by `bin/askpass`. Host keys are strict: the developer trusts a new one with `bin/ssh --trust <name>` in their own terminal. When something is missing, `bin/ssh` exits 3 and prints the one command for the developer to run; the agent relays it and never asks for a password, key or passphrase in chat. A new PreToolUse hook, `bin/ssh-guard`, asks before raw ssh/scp/sftp/rsync/sshpass, before `bin/ssh` to a `PROD=1` host, and before any `bin/ssh` while `ops/access` has uncommitted changes; `bin/doctor` flags a folder without it.
- **Focus agents check in, and a quiet one is reported (S1):** during a long busy turn a focus session told the main session nothing, and one stuck at a permission prompt showed only "busy" with an old time. Every `HUB_CHECKIN_MINUTES` of work (hub.conf, default 30, 0 = off; `bin/doctor` shows it) the folder hook now asks the session once to update its STATE.md and send main a progress note (recorded with `checkin: true`); that note or a STATE.md change restarts the clock. The 30-minute monitor job runs `bin/checkin --missed`, which sends main one `quiet` event (folder, minutes quiet, last STATE line) for a busy session with no check-in 10 minutes after the nudge, or with no hook activity for that long; `bin/chat forward` sends it to the chat too. Nothing new is scheduled and nothing commits: `bin/sync --auto` picks up the files.
- **The bot token waits for the plugin, and `bin/chat status` says why the bot is not connected:** the token's `.env` was deleted after 60 s, so a plugin that started only after the owner answered Claude Code's startup questions got no token and the setup step repeated. It now stays until the plugin has read it (`bot.pid`) or the session has ended, and never past 15 minutes (`AGENT_CHAT_ENV_TTL`, default and cap 900). Status names the reason: the plugin has not started, did not get the token, or the bot stopped (story K3).
- **CI runs the real secret scan (C2):** both CI jobs install gitleaks before the tests (brew on macOS; the pinned, checksummed v8.30.1 release on Ubuntu, whose package is too old), so the pre-commit secret block and `bin/learn`'s real scan run there, and those tests fail under CI when gitleaks is missing. `bin/init --ollama-url` now refuses a value that is not an http(s) URL. Tests cover `bin/brain search -n`, `bin/init --ollama-url` and `bin/models set subagents|briefing`.
- **`bin/new --repo` writes `(no remote)` for a checkout with no remote:** it wrote the directory name, which `bin/work` would try to clone from GitHub once the checkout was gone. The row now matches what `ade project add` writes, and two such checkouts can share a folder.
- **A project with no remote opens in its checkout:** a folder made by `ade project add` for a repo with no remote (its Code row reads `(no remote)`) started its focus agent in the hub folder, and `bin/dispatch` found no repo in it. `bin/work` now starts in that checkout (and refuses when the checkout is gone), and `bin/dispatch` counts it.
- **Focus agents start without the external-imports question:** a session in a hub folder used to stop at Claude Code's "Allow external CLAUDE.md file imports?" (the hub root's `CLAUDE.md` is loaded from the folder, and its imports are outside it). The hub's rules now reach a folder as copies in `<folder>/.claude/hub/`, refreshed by `bin/work` on every start; the folder's settings exclude the hub root's `CLAUDE.md`. Existing folders are migrated on their next `bin/work`.
- **A stuck start is reported:** a focus session started by the orchestrator, or with chat on, that has not got going after 90 s (`HUB_WORK_START_WAIT`) sends one note to the main session, which the chat forwarder passes to the owner. `bin/sessions` shows `ready` for a session that started and has had no prompt.

## 1.0.0

The core: a hub whose agents work by role, hand work to each other, survive a crash, and can be reached from Telegram, on macOS and on an Ubuntu server.

- **Method from ade-method (C1):** the hub takes its rules, roles and skills from ade-method, pinned (v2.1.0) and synced.
- **Work by role (C2) and dispatch (C3):** `bin/work --role` opens a session on that role's provider and model; `bin/dispatch` starts builders on ready tickets and holds high-risk ones for the owner.
- **Project context in the brain (C4):** `bin/brain index` also reads each project's `.ade/context` and `.ade/knowledge`, so a question about a past decision is answered from the brain.
- **Telegram (C5, C7):** `bin/chat` puts the orchestrator on Telegram, with formatting, approvals and messages to running focus agents.
- **Agents notify each other (C6):** focus agents sync and tell each other about changes through hooks.
- **Crash-proof continuity (R1):** `bin/recover` brings sessions back after a crash or a restart; session ends are safe under a lock (S1b).
- **Monitor triage (M1):** a new alert from `bin/monitor` runs one read-only triage by the monitor role, journaled and notified.
- **Gemini engine (E1):** the Gemini CLI can run builders and focus agents. The Codex engine story (E2) was removed.
- **Hub interface (H1):** the commands that ade-cli's `ade setup` and `ade ui` call, recorded as a contract in `.ade/context/`.
- **Linux and servers (V1, V2, V3):** the hub runs on Linux through a platform layer; `bin/server install` and `bin/server status` set up and check an Ubuntu server, with a safety check and no public port; `bin/browser` gives agents a headless browser there, isolated by default, with a per-folder profile the owner signs in to.
- **Lean sessions:** skills are listed by ade-method's lists; worktrees live outside the repo.
- **Tests and CI:** CI runs on macOS and Ubuntu; each test file has a time limit (`TEST_TIMEOUT`, 600 s) and cleans its temp folder; a newer push cancels the older run.
- MIT license.

## 0.9.0

- The hub template in the better-ade org: focus sessions in ADE, providers behind Claude Code (DeepSeek), role-based models (bin/roles, bin/agent --role, bin/models), provider keys (bin/keys), session end without a hook (S1), coordination reports, sessions status.
- Stories for the core: method from ade-method (C1), work by role (C2), dispatch (C3), project context in the brain (C4), Telegram (C5); monitor triage (M1).
