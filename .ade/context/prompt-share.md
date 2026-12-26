# Sharing a prompt (story PS1)

A person hands a prompt to another by paste or file. Nothing is sent, started or run; the text stays untrusted.

- `bin/prompt share [file]` (stdin without a file) prints `=== BEGIN ADE PROMPT ===`, the cleaned text, then
  `=== END ADE PROMPT ===`, and on stderr "Read it before you send it".
- `bin/prompt load [--save <name>] [file]` prints only what is between the markers, under
  `From someone else: read it before you use it. Nothing here has been run.` and followed by
  `End of the text from someone else.` No clipboard. Refused in an agent session (`in_agent_session`, bin/lib.sh),
  before anything is read. `share` is allowed there.
- Exit 1: refused, one line on stderr that never quotes the text, nothing on stdout, nothing written. Exit 2: usage.
- Input: UTF-8, at most 256 KiB (the block too), not empty.
- Cleaning, both commands: terminal sequences (CSI, OSC, DCS, SOS, PM, APC), C0 and C1 controls but newline and tab,
  DEL, Unicode format characters (bidi, zero-width, tags) and other invisible ones (variation selectors, fillers).
  Emoji lose their variation selector and joiners; Persian and other scripts lose zero-width non-joiners.
  A bare CR, U+2028 and U+2029 become newlines.
- A line holding the words of a marker or banner line, in order (any punctuation, spacing, case or width form), is
  refused.
- Key check: `bin/paste-guard --scan` over the text as given, as printed and with `>` quoting removed (`share`), or
  the text to be saved
  (`--save`). Any exit but 0 refuses, a missing scanner too; `HUB_PASTE_GUARD=off` does not apply.
- `--save <name>` (`^[a-z0-9][a-z0-9-]{0,39}$`): the block in `.local/prompts/<name>.prompt` (folder 0700, file 0600),
  never over an existing file or through a symlink, and only where git ignores it (not synced, not in bin/brain).

Limits: the key check knows key shapes only, not passwords, names or client data: the person reads what they send.
The banner, the marker check and the agent-session refusal stop accidents, not a determined sender (lookalike letters
pass, as does a banner split over two lines, or text pushed far down by blank lines) or an agent that clears its
environment. The agent-session refusal knows Claude Code's variables only (`agent_session_vars`): a session of another
engine is probably not refused (unverified in a real one). Terminals cut a typed or pasted line at 1023 bytes on macOS (measured
in a pty, 2026-12-26): pipe a long text or give a file.
