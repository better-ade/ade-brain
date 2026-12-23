# Proactive mode (`bin/proactive`)

## The scan's tools (`bin/proactive tools`, story PA1)

- **The list:** `$(state_dir)/proactive/tools` (`~/.agent-hub/<hub>/proactive/tools`, outside the repo). One tool name
  per line, sorted, mode 600, in a folder of mode 700. A link at the folder, the file or its lock is refused, and so is
  a file that is not UTF-8 (exit 2). Lines that are not a valid name are ignored and dropped on the next write.
  Written only by `bin/proactive tools --allow|--forget`, after the person's yes, in one rename. PA2's scan reads with
  these tools and its own fixed hub read tools. The person does not choose the fixed ones.
  - **The lock:** `tools.lock` beside it, mode 600, held with `fcntl.flock` from the read of the list to the rename, so
    of two writes at once neither is lost. Anything else that writes the list takes the same lock.
- **The hub** is the one the script is in. `HUB` and `CDPATH` are dropped, in the tests too: either could bring another
  folder's `bin/chat`, and its yes. `AGENT_STATE` moves the list and `bin/chat`'s answers together.
- **A name:** `mcp__<server>__<action>`, at most 255 characters of `A-Z a-z 0-9 _ . -`. The server runs up to the
  first `__` after `mcp__`, and the action is the rest. Built-in tools (no `mcp__`) are never listed.
- **Commands:**
  - `bin/proactive tools` lists one line per connected tool: `<name>  <server>  proposed|not proposed`, then
    `, allowed` if it is on the list, or `, new` if it is proposed and not on a non-empty list. A listed tool that is
    no longer connected shows as `<name>  <server>  allowed, not connected`. The last line is
    `<n> tools from <m> servers: <p> proposed, <k> allowed, <w> new`.
  - `--allow` adds every proposed tool. `--allow --server S` adds S's proposed tools, and `--allow NAME...` adds the
    names given.
  - `--forget [NAME...]` removes those names, or every name.
  - `--yes` is refused.
- **Exit codes:**
  - 0: done, or nothing to add or forget (no ask).
  - 1: a no, no answer, no terminal, a ref that is unanswered, denied, used or for another set, the tools did not
    settle, a model turn started, claude ended, or a signal stopped the read.
  - 2: usage, `--yes`, a refused name or server, or a question over 3,500 characters.
  - 3: asked (agent session).
- **Proposed:** all of these hold (changed 2026-12-14, see the story's note):
  - the action has no `__`;
  - its first whole word, lowercased, is a read verb: get list search read find show describe count;
  - it has none of the write words anywhere, even inside a word: send create update delete trash forward reply label
    mark move share upload download write add remove set start stop cancel trigger execute apply merge register
    purchase request complete authenticate;
  - nor any of the words that may write: insert edit modify replace archive save post publish clear revoke invite
    approve submit rename copy import export book pay accept decline drop subscribe run erase refund deploy.
- **A hand-given name** (`--allow NAME`) must be a connected tool. Its action is split into words on `_ - .`,
  camelCase and digits, and it is refused when a word is a write word. So `getAndDelete` is refused, and
  `list_labels` may be allowed by name. So may a tool with a word that may write (`archive_thread`): the person named
  it, and the person's yes is asked as for any other.
- **The yes:** `confirm()` (bin/lib.sh). The command string is `proactive tools --allow` (or `--forget`), and its
  arguments are the exact names to add (or remove), sorted. A `--ref` run whose set changed since the ask is
  refused.
  - The question is a header line, one `<server>: <action>, <action>` line per server, then `Allow them?` (or
    `Forget them?`).
  - It is refused (exit 2) when it is over 3,500 characters (`bin/chat ask` would cut it). The refusal says
    what would fit: one server at a time or fewer names for a plain `--allow`, fewer names for the rest.
  - At a terminal it is a y/N question; only y or yes counts. With no terminal and no agent session, nothing is asked.
- **Reading the tools:** `claude -p --input-format stream-json --output-format stream-json --verbose
  --no-session-persistence --settings '{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"exit 2"}]}]}}'`
  runs at the hub root.
  - The run has no agent-session variable (`agent_session_vars` unset) and `AGENT_ADE_INSTALL=off`. It is started in
    its own process group.
  - Its `AGENT_STATE` is a throwaway folder (2026-12-14, story PA2). The hub's own hooks run in it: with the hub's
    state, `bin/changes` marked the owner's unread notes as read at the first prompt.
  - One prompt is sent every 1.5 s, each once the previous result is back. Each is blocked by the hook.
  - Names come only from `system`/`init` events' `tools`. The tools are taken from the first init that is at least
    5 s in, has no server `pending`, and whose `mcp_servers` names and states equal the previous init's.
  - If nothing settles within 30 s: exit 1, nothing listed.
  - An `assistant` or `stream_event` event, or a `result` with `num_turns` or `total_cost_usd` above 0, is a model
    turn: exit 1, nothing listed.
  - The end: SIGTERM to the group, up to 2 s for claude, then SIGKILL to what is left of the group. claude is not
    reaped before the SIGKILL, so its group's id cannot name another group. SIGHUP, SIGINT and SIGTERM to the reader
    end the same way (exit 1).
  - Any `python3` from 3.9 on (macOS's own has no `os.waitid`).
  - The timings can be changed by `AGENT_PROACTIVE_EVERY`, `_MIN` and `_CAP`, under `AGENT_PLATFORM_TEST=1` only.
- **Guarded** like the learn store, in both settings files' `ask` lists: `Bash(*bin/proactive tools*)`,
  `Bash(*proactive.py*)`, `Bash(*proactive/tools*)`, `Bash(*/proactive *tools*)`, `Bash(*ade proactive*tools*)`,
  `Bash(*.agent-hub/*proactive*)`, `Edit(~/.agent-hub/**/proactive/**)` and `Write(~/.agent-hub/**/proactive/**)`.
  These rules are patterns over a command's text. They cannot stop a command built from variables, or a script that
  writes the file.
- **Residual risk:** a tool whose name lies (a `get_` tool that writes) is proposed. The person's yes is the line,
  and the question says a name is the tool maker's word, not a proof.
  Whoever runs the script also chooses its `PATH` and `BASH_ENV`, and can run code of their own instead of it: no check
  inside the script can stop that.

## The scan (`bin/proactive scan`, `bin/proactive list`, story PA2)

- **One run at a time:** `$(state_dir)/proactive.lock` (mode 600, never a link), held with `fcntl.flock` for the whole
  scan. Held already: exit 1, nothing changed. Exit 1 also when the run fails; then nothing is saved or asked, and
  `list` shows why. Exit 2 for a bad setting, or a link at the folder, `tasks`, a task file, the list or the lock.
- **The run:** at the hub root, the prompt on stdin, in its own process group, ended as `tools` ends its own.
  `AGENT_TIMEOUT` as `bin/agent` reads it. Claude Code 2.1.259 or newer (an older one
  refuses the options: exit 1).
- **Anthropic only** (ADR 0002). `scan` and `tools` (also `--allow`, not `--forget` or `list`) refuse with exit 2 before
  claude starts when `ANTHROPIC_BASE_URL` points at another host (`orchestrator_endpoint_warning`, in a focus session
  too), or when a switch to another platform is not empty: `CLAUDE_CODE_USE_` `BEDROCK`, `MANTLE`, `VERTEX`, `FOUNDRY`,
  `ANTHROPIC_AWS` or `ANTHROPIC_GOOGLE_CLOUD`. Each of those moves the run with no `ANTHROPIC_BASE_URL`, and has an
  address variable of its own. Not refused alone: `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_API_KEY` and
  `ANTHROPIC_DEFAULT_*_MODEL`. The text still goes to Anthropic; they choose the account that pays and the model's name,
  and a wrong one fails the run. Managed settings and a proxy (`HTTPS_PROXY`) are not looked at.

      claude -p --restricted --tools Read,Grep,Glob,Bash --allowedTools <the list> --permission-mode dontAsk
        --permission-prompts none --model <HUB_PROACTIVE_MODEL, sonnet> --max-turns 30 --output-format json
        --no-session-persistence --no-chrome --disable-slash-commands --settings <deny rules and the gate>
        [--strict-mcp-config, when no connected tool is allowed]

  `<the list>` is `Read,Grep,Glob,Bash(bin/context:*)`, `Bash(gh <x>:*)` for `pr list`, `pr view`, `issue list`,
  `issue view`, `run list` and `run view`, then PA1's names. Environment: no agent-session variable,
  `AGENT_ADE_INSTALL=off`, `AGENT_NO_LINKED=1`, and `AGENT_STATE` a throwaway folder (`proactive/.run.*`, removed).
- **"Nothing else" takes more than `--allowedTools`,** which only adds to the rules of the settings files, and claude
  runs some read-only commands (`ls`, `cat`) with no rule.
  - `--restricted` drops the user's, the hub's and the local settings: their allow rules and their hooks. So no hub
    hook marks a note as read, and no hook writes an idle event.
  - `--tools` leaves no other built-in tool. `dontAsk` refuses what no rule allows.
  - **The gate** (`proactive.py gate`, a PreToolUse hook on every tool) refuses each call that is not on the story's
    list: a connected tool by exact name; `Read`, `Grep` and `Glob` inside the hub, links followed, no dot file or
    folder, not the whole hub for `Grep` and `Glob`; no `..`, `~` or dot name in a `Glob` pattern or `Grep`'s `glob`
    (a wildcard can still match a dot file there: the deny rules for `Read` are what keeps those out); `bin/context`
    with at most one folder; the six `gh` commands with the options in `GH_LONG` and `GH_SHORT` (no `--web`, `--jq`,
    `--template`), no shell character. Its command ends in `|| exit 2`, so a gate that crashes refuses.
    `onFailure: block` makes one that hangs refuse too, from Claude Code 2.1.295; before that, the flags stand alone for
    that call.
- **What the command line cannot close:**
  - Managed settings (an organization's) still apply. They can add allow rules, and can turn hooks off, the gate too.
    The flags then stand alone.
  - A connected tool on the person's list does what its server makes it do (PA1's residual risk).
  - Each allowed MCP server's process starts, with every tool it has. `--tools` does not cover MCP tools; the allow
    list, `dontAsk` and the gate refuse the ones not on the list.
  - Tested with a fake claude. The flags are from the CLI's help and documents, not from a live run.
- **A finding** is one JSON line: `folder` (one of the hub's), `task` (1 to 200 characters), `why`, `source` (1 to
  300), `risk` (`low|medium|high`), `outward` (true or false). Other fields are ignored. A line that breaks a rule and
  every line after the 10th good one is dropped and counted.
- **The text is untrusted** (mails, tickets, PRs). Each field becomes one line: controls, line separators, format and
  blank-looking characters are spaces, at most two marks stay on a letter, `"` in `source` is `'`. A field with words
  of the ask's own lines (`risk:`, `why:`, `source:`, `leaves the machine:`, `reply 1`, `1 <ref> to approve`,
  `[proactive`), seen through case, accents, joiners and wide letters, drops the finding. So do a label in marks
  (`*risk*:`, `"risk":`), `risk - low` at the end of a clause, `leaves the machine - no`, `[proactive9]` and
  `reply: 1 <ref>`. `?source=x` and `&risk=x`, with no space, are a link and stay.
  - Not caught, because ordinary tasks read the same or the list would never end: letters of another alphabet that look
    the same, `risk is low`, `risk -> low`, `risk - low priority`, `(proactive 9)`, `reply - 1 <ref>`,
    `reply with 1 <ref>`, `&risk=low` outside a link. They stay inside their own labelled line: `bin/chat` takes an
    answer only with the ask's own ref, and the last line of the four is the scan's.
- **The model's claims:** `folder` (only that the hub has it), `source`, `risk` and `outward` are what the model said,
  after it read text that others wrote. Nothing checks that the link is the task's, that the risk is right or that the
  work stays on this machine. PA3 must not treat them as facts: it decides what a started task may do, whatever they say.
- **The ask**, through `bin/chat ask`, which adds its own reply line under it:

      [proactive <n>] <folder>: <task>
      why: <why>
      source: "<source>"
      risk: <risk>, leaves the machine: yes|no

- **A task file:** `$(state_dir)/proactive/tasks/<n>.json` (600, folders 700, written by rename).
  Fields: `n`, `folder`, `task`, `why`, `source`, `risk`, `outward`, `state`, `ref`, `hash`, `key`, `reason`,
  `created`, `updated` (UTC).
  - `state`: `asked`, `approved`, `denied`, `started`, `closed` or `not sent`. `reason` goes with `not sent`:
    `channel` (its text is kept), `secret` or `check` (no text: the secret check found one, or did not
    run). PA3 writes `started` and `closed`.
  - **The lock for these files** is `proactive/tasks.lock` (`locked()`), held from the read to the last write. The scan
    takes it after its run, for the seconds the asks take. Whoever else writes a task file takes it too.
  - `hash`: the sha256 of exactly the four lines above, UTF-8, with no newline at the end (`render()` and `digest()`).
    It does not cover `bin/chat`'s reply line. Whoever acts on a yes renders the file again, compares the hash, and
    asks `bin/chat asked <ref>`: the file's `state` is a record, not the yes.
  - `key`: the sha256 of the folder, a NUL and the task in lower case. A finding whose key is that of an open task, or
    of one `denied` or `closed` in the last 7 days, is not asked again. The same task in other words is.
- **A secret:** the hub's check (`events.py secret`) runs on the whole ask before it is saved, and `bin/chat ask` runs
  it again. A hit: `not sent` (`secret`) for good, and no word of it is kept, printed or logged. A check that did not run
  (a crash, over 30 s, or `bin/chat`'s own) refuses the ask too, and keeps no text (`check`). The next scan that finds
  the task checks and asks that scan's text, under the old number.
- **No ask can go out** (no paired channel, no bot token, `bin/chat` missing or failing): the tasks are saved as
  `not sent`, one line says why. The next scan that finds the same task asks it, under its number.
- **A scan that is killed (SIGKILL)** cannot clean up.
  - Between the send of an ask and the save of its ref, the task is still `not sent`: the next scan that finds it asks
    again, under the same number. The owner may see two asks; the first ref is then an orphan that no task file has.
    PA3 must expect a yes to it: it starts work only from a ref that is in a task file, and says so for any other.
  - Its claude can live on until it ends by itself (30 turns at most); nobody reads its answer. The gate still holds it
    to the scan's reads. The next scan removes the throwaway folder with the gate's file, and from then on the gate
    refuses every call.
- **`list`** writes nothing. An `asked` task shows its answer from `bin/chat asked`; a denied or closed one is left out.
  The last line is `last scan: <time>, cost $<total_cost_usd as claude gave it>`, or `cost not reported`.
  `proactive/last.json` holds it, with the counts.
- **Logs:** the journal and the event log (from main to main, so never an unread note) get
  `proactive: scan found N tasks (M asked)`. The scan's own output has numbers and reasons, no task text. When the
  owner answers, `bin/chat answer` journals `chat: <approved|denied> <ref>: [proactive <n>]` and no word of the task. It
  prints the whole first line to the session that records the answer. `chat/asks/<ref>`, outside git, keeps the question.
- **Links:** the ask has link previews off (`bin/chat.py`), so a link a mail put in it is not opened before a tap.
