# The proactive scan's tools (`bin/proactive tools`, story PA1)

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
    approve submit rename copy import export book pay accept decline drop subscribe run.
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
