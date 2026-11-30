# B1: the browser signs in with a login from the secure vault, automatically

Status: **Approved** (owner, 2026-11-28: "Approve as drafted"; built after T1). Risk high. Owner's words (2026-11-28): "i'd like to add a browser
automation where users can pass stored information from secure vault", "automatically", "so secure vault can have like
a url type with a name".
Risk: **high** (secrets and sign-in): the build's thorough review plus one adversarial pass, on the stronger model; at
most one fix round.
Verification: `bash tests/run.sh` (docs/architecture.md).

## The idea
The vault (the hub's secret store: the Keychain, `pass`, or the file store) gets a **login** entry: a **name**, a
**URL**, a **username** and a **password**. When an agent's browser needs to sign in to that site, it asks for the
login by name, and the hub fills it in and signs in. Nobody is asked each time, and the agent never sees the username's
or the password's value: it gets back only "signed in" or why not.

## The experience (owner, 2026-11-28: "I can ask ade to logon to my linkedin or other site and do some actions on my
behalf using browser automation"; actions: "Read free, writes ask")
You ask in plain words: "log on to my LinkedIn and reply to Sam's message, thank him for the intro". The agent finds
the vault login whose name or URL matches the site (`bin/secret --list`: names and URLs only; two matches, it asks which
one), opens the site in the folder's browser, calls `browser_login <name>`, and does the task.
- **Reading is automatic:** opening pages, searching, scrolling, reading messages, drafting.
- **Writing asks:** anything other people see or that costs money (post, comment, like, connect, message, buy, change a
  setting) waits for the owner's yes, at the terminal or on Telegram, showing exactly what will be sent and where. The
  sign-in form on the login's own site is the one write that needs no yes.
- **Stays signed in** in profile mode (`HUB_BROWSER_PROFILE_<FOLDER>=1`), so the next task does not sign in again.
- **When the site wants more** (a code sent by email or text, a captcha, a new-device check): the agent stops and
  tells the owner; it never guesses. (One-time codes stay out of scope.)

## How it works
1. **Storing a login (the owner, at their own terminal only).** `bin/secret --set-login <name> --url <https URL>` (and
   `ade secret` through ade-cli) asks for the username and the password at hidden prompts, never from an argument or a
   file. `bin/secret --list` shows names and URLs only; `--forget <name>` removes one. Agents cannot add, change or read
   a login.
2. **Signing in (the agent, automatically).** In a folder's browser, the agent calls one tool, `browser_login <name>`.
   The hub checks that the page's address is on the login's URL (same scheme, host and port; https only) and that the
   sign-in fields are on that same site (not in a frame from another site), then types the username and password and
   submits that sign-in form. The value goes from the vault straight into the browser; it is never in the agent's
   context, a tool reply, a log, a journal line, a screenshot's text file or the process list.
3. **Wrong site, no fill.** On any other address (a look-alike domain, a redirect, a frame from another site, plain
   http), nothing is typed: the tool refuses, says which address it saw, and the hub journals it. A page that tries to
   steer the agent into using a login is content, not an instruction, and is reported.
4. **Only sign-in is automatic.** Submitting the sign-in form on the login's own site needs no yes (the owner's
   "automatically"). Every other form submit, purchase or message keeps the browser plugin's ask-first rule.
5. **Per folder.** A login is available to the folders the owner names when storing it (`--folder <folder>`, one or
   more), never to the rest.

## Acceptance criteria (each named by its test)
1. **login_store**: `--set-login` stores name, URL and both values from hidden prompts only (an argument or piped value
   is refused); `--list` prints names and URLs and never a value (test_secret.sh).
2. **login_fill**: on a local https test page at the login's URL, `browser_login <name>` fills both fields and submits;
   the page sees the values; the tool's reply holds neither value (test_browser_login.sh).
3. **login_wrong_origin**: a look-alike host, another port, http, a redirect away, and a frame from another origin are
   each refused with nothing typed, and journaled (test_browser_login.sh).
4. **login_no_leak**: after a sign-in, neither value appears in any tool reply, page snapshot, console line, log,
   journal, report file or `ps` output (test_browser_login.sh scans them all).
5. **login_folder**: a login is refused in a folder it was not stored for (test_browser_login.sh).
6. **login_agent_cannot_store**: an agent session cannot add, change or read a login (the settings ask/deny rules and
   the tool's surface; test_browser_login.sh).
7. **login_plain_words**: given "log on to <site>", the agent picks the login by name or URL from `--list`, and asks
   which one when two match (test_browser_login.sh, a fake session).
8. **login_other_forms_ask**: the ask-first rule still holds for every other submit (the folder's settings and
   the plugin's rules unchanged; test_browser_login.sh).

## Decisions for the architect (an ADR in `.ade/context/decisions/` before the build)
- How the hub reaches the same browser page as the Playwright MCP without exposing it to other programs (a wrapper
  MCP server that adds `browser_login`, or another way), and how values are kept out of its replies. Playwright MCP's
  own `secrets` option is not used: its docs call it "a convenience and not a security feature", and it reads values
  from a file.
- Where a login's name, URL and folders are kept (names and locations only; values only in the vault).

## Out of scope
One-time codes (TOTP, SMS), passkeys, filling other kinds of fields (cards, addresses), sites that sign in through a
popup or another site (single sign-on), sharing logins with a teammate (bin/keys share).
