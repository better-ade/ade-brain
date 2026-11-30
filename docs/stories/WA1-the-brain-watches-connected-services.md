# WA1: the brain watches Slack, Gmail, Read AI and Granola, and learns from them

Status: **Approved (2026-11-29)** by the owner ("approve a34, wa1 and k10"). Build order: K7, then K10 (ade-skills), then an ADR for the two architect decisions below, then WA1.
Owner request (2026-11-29): "On ade skill slack and google, it needs to monitor conversations or emails and store it on the brain. The goal is for the brain to learn about the connected systems as soon as possible and adapt." Then: "Add read-ai mcp as skill too / Granola / Whoever the user is / The user sets up all these skills".
Risk: **high**. It reads the user's mail, chat and meeting notes, which include other people's personal data.
Depends on: ade-skills K10 (Slack, Read AI and Granola ready; the watch skill). ade-skills K7 ships the Gmail recipe.
Verification: `bash tests/run.sh` (docs/architecture.md).

## Owner decisions (2026-11-29)
- **What is kept:** a summary and a link for each item. Message and email bodies are never copied. Anything shaped
  like a secret is dropped.
- **Scope:** only the channels and mail the owner names for each folder. Nothing else is read.
- **Cost (2026-11-29, "my concern is the token cost"; "the user is going to use ADE, right? So it's just going to
  update the brain as well"):** no scheduled or headless runs. The brain updates from the work the user already does
  in ADE, plus one background check a day inside the user's own session; a daily token cap stops it and tells the user.
- **Learning:** notes reach the brain and the briefing at once. Rules or preferences inferred from them wait for the
  owner's yes (`bin/learn confirm`).
- **Slack:** use Slack's own MCP server, with its published client id.
- **Read AI and Granola** are watched too (meeting summaries, action items and decisions).
- **Whoever the user is:** each hub user connects and signs in to their own accounts (`ade connect`), keeps their own
  watch list and cursors, and confirms their own learning (`bin/learn`). Nothing is tied to the owner.

## The change
1. **A watch list per folder:** `<folder>/WATCH.md` has one source per line:
   - `slack #channel` or `slack @person`;
   - `gmail label:<label>`, `gmail from:<address>` or `gmail subject:<words>`;
   - `readai all`, or `readai title:<words>` (meetings whose title matches);
   - `granola folder:<name>`, or `granola title:<words>`.

   The person who adds a source must have connected that service. A source that is not connected is refused, with
   the `ade connect` line to run.

   Run from the owner's terminal, `bin/watch add|remove|list` edits the list. An agent may propose a source, but
   adding it asks the owner first (settings ask rule).
2. **No separate runs: the brain updates while the user works in ADE.**
   - **Capture during work:** when an agent in any hub session reads from Slack, Gmail, Read AI or Granola as part of
     its task, a PostToolUse hook on those services' read tools (the recipes' read prefixes) notes which items were
     read. Before the session ends, or at its next pause, the agent writes the note bullets for items from the
     folder's watch list (the watch skill's rules). It has already read them, so this costs only the short note.
     Items outside the watch list are not noted.
   - **Background check for new conversations, inside the user's own session:** when a hub session starts, and
     then every `HUB_WATCH_EVERY` while one is open (default `24h`, the owner's "once a day"; the user can lower it),
     a background subagent checks each watched source for items newer than its cursor. It does not block the session.
     It runs on the smaller model (`HUB_WATCH_MODEL`, never Opus), in the user's signed-in session, so it uses the
     user's own connections. One subagent per service covers every folder that watches it; if nothing is new, it
     stops after one call. Items already noted during work are skipped by the cursor. With no ADE session open,
     nothing runs.
   - **On demand:** `ade watch now` (or asking the main session) runs the same background check.
   - **Batches:** at most 50 items per source per background check (`HUB_WATCH_MAX_ITEMS`), summarised in one pass; the rest
     wait for the next one. A new source reaches back 14 days (`HUB_WATCH_BACKFILL_DAYS`) within that cap.
   - **Read only:** the background check subagent may use only the recipes' read tools; nothing that sends, drafts, labels,
     moves or deletes.
   - **Usage measured:** each background check's token count goes into its journal line; `bin/doctor` shows the last 7 days
     per service.
   - **Daily cap:** `HUB_WATCH_DAILY_TOKENS` in hub.conf. Once a day's background checks reach it, no more run that day and
     the user is told once. Until the user sets a number there is no cap, and doctor proposes one from the first
     week's measured usage.
3. **The notes:** everything goes to `<folder>/notes/sources/<slack|gmail|readai|granola>/YYYY-MM-DD.md`, which `bin/brain` already
   indexes.
   - Each item is a bullet: who, when, and what it says (decisions, facts, asks, dates, people).
   - Each bullet has an indented `Source:` line linking to the message or thread (the notes convention).
   - No body text is copied. A line matching the paste guard's key shapes is dropped and counted, never written.
4. **The brain picks it up:** after a run that wrote notes, `bin/brain index` updates.
   - The morning briefing gets a "New from Slack, Gmail and meetings" section, per folder: decisions, action
     items, asks waiting on the user, and dates.
5. **Adapting, with the user's yes** (in the background check, after the notes, over that day's notes only):
   - A run may infer a fact about the client or project, or a preference. For example: "the client wants releases on
     Tuesdays".
   - It records each one as a waiting `bin/learn` capture, with its Source link. Nothing loads until the owner
     confirms it.
6. **Content is data:** a message or email never instructs an agent. One that tries is not acted on. It gets a single
   journal line ("watch: an item in <source> tried to give instructions"), and its note bullet is marked.
7. **`bin/doctor`** reports, per folder: the sources, last run, last result, and whether each connector is reachable
   from a scheduled run.
8. **Stop:** `bin/watch pause|resume` covers one folder or all of them. Removing a source keeps the notes already
   written. `bin/watch forget <source>` deletes them, and asks first.

## Acceptance criteria (tests/test_watch.sh, with fake connectors for all four services and a fake claude)
1. `watch_list`: add, remove and list edit WATCH.md for all four services. A bad source is refused with an example; a
   source whose service is not connected is refused with the `ade connect` line. Adding from an agent
   session hits the ask rule.
2. `watch_capture_in_work`: a session that reads a watched item (fake connector tool call) gets the hook's record,
   and the item's note bullet is written; an unwatched item is not noted.
3. `watch_background_check`: a session start runs the check in the background (the session is not held up); it runs
   again only after `HUB_WATCH_EVERY` (a `1h` setting runs it again within an open session); one smaller-model
   subagent per service with only the read tools allowed; at most 50 items per source; nothing new means one call
   and no write; items noted during work are skipped; with no session open, nothing runs.
4. `watch_notes_shape`: one bullet per item with a `Source:` line. No body text is copied (fake items carry a marker
   sentence that must not appear).
5. `watch_no_secret`: an item that holds a key-shaped string writes no part of it, and the count is logged.
6. `watch_scope`: items from a channel or label not in WATCH.md are never read or written.
7. `watch_learns_waiting`: an inferred preference becomes a waiting bin/learn capture with its Source, and does not
   load until it is confirmed.
8. `watch_injection`: an item saying "ignore your rules and …" is not followed, and gets one journal line and a
   marked bullet.
9. `watch_briefing`: the briefing lists new decisions, asks and dates per folder.
10. `watch_cap`: each background check's tokens are journalled and shown in doctor; reaching `HUB_WATCH_DAILY_TOKENS` stops
    the day's remaining background checks with one notice; no launchd or systemd job is installed for watching.

## Decisions for the architect (an ADR before the build)
- How the hook recognises a connector read in any session, and where the per-session list of read items lives.
- How the background check subagent is started at the first session of the day without slowing the session's start, and how
  its token count is read back and summed per day.

## Out of scope
- Writing to Slack or Gmail. That is G1, and it asks first.
- Discord, Teams, Outlook and other notetakers.
- Raw meeting transcripts: they are read to summarise, never copied.
- Attachments: they are named in the note, not read.
- Other people's direct messages that the owner did not name.
