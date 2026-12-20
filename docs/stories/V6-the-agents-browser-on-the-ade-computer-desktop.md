# V6: on an ADE Computer, a folder's browser shows on the desktop

Status: **Approved (owner, 2026-12-05: "Yes I do")**, after its two reviews the same day
(`_bmad-output/review-v6/review-v6.md`, the owner: "yes please"; `_bmad-output/review-v6/review-v6-r2.md`, its fixes
applied, the owner: "Yes both"). Not built yet. The coordinator corrected one decision from the first review (Notes).
From the owner's question about a browser of our own (2026-12-05) and the spike the same day (Notes).

Risk: **high**. It changes how the owner signs in to a folder's profile (`bin/browser login`) and where signed-in
pages show. Review: thorough plus one adversarial pass. Verification: `bash tests/run.sh` (docs/architecture.md).
Outside check, on two ADE Computers (`ade-computer up <name> --ephemeral`, the ade-computer repo): one on a Linux amd64
host, one on a Mac. Each has `HUB_BROWSER_DESKTOP=on` and one folder in profile mode. The reviewer:
- watches the folder's agent open a page in a window on the desktop;
- runs `bin/browser login` in a terminal on the desktop, sees its window titled "ADE sign-in: <folder>", and signs in;
- runs it again as `! bin/browser login` in a session, and notes what it says and whether the session's command time
  limit ends it first;
- sees the next agent run signed in;
- runs two folders' agents at once;
- closes an agent's window mid-task and notes what the agent does;
- after the sessions end, finds no Chromium left running.

**Threat model:** V3's threat model holds: isolation between folders is policy, the ask-first rules are the `browser`
plugin's, and the container is the ADE Computer's wall (ade-computer README, "Who you are inside"). What changes, for
the owner's sign-off:
- Only an ADE Computer's container counts (`/etc/ade-computer-image`). A plain machine with ade-computer's tools
  (`/etc/ade-computer`, with a monitor or a remote desktop) stays headless. A forwarded display (`host:N`), or one no X
  server answers, never counts.
- The sign-in moves to the shared desktop `:1`. V3's private display had its own cookie, a one-time password, one
  viewer and 10 minutes. `:1` has no X authorization, `x11vnc -shared`, and the long-lived desktop password, of which
  VNC uses the first 8 characters.
- Any program in the computer, every agent's Bash included, can capture the screen and the keyboard through
  `DISPLAY=:1`; the clipboard is shared too. The agents already run as the profiles' user, so they could already read
  the cookies; the password being typed is newly exposed.
- What the person types in an agent's window reaches the model in its next snapshot, and an agent's page can look
  like a sign-in page. `login`'s window is marked (titled "ADE sign-in: <folder>", class `ade-sign-in`). Sign in only
  in one you opened yourself with `bin/browser login` in your own terminal (an agent could run it too, so the title
  alone proves nothing), and never type a secret in an agent's window. The contract and the hub rules say so.
- An agent that opens the folder's profile while `login` starts gets `login`'s page: Chromium hands it to the window
  already on the profile. `login` checks that its own Chromium holds the profile, and otherwise exits 1 saying not to
  sign in there.
- Where the computer cannot make a user namespace (Docker's default seccomp on a Linux host), `login`'s Chromium runs
  with `--no-sandbox`. The image's own Chromium does the same there, and Playwright launches the agents' browsers that
  way everywhere.
- A window that opens takes the keyboard focus on XFCE, so a key typed elsewhere at that moment can land in the new
  page, even mid-password in `login`'s window. `login` warns when agents are browsing on the desktop, and the contract
  says to stop them before signing in or taking over. ade-computer fixes the focus later (Out of scope).

## Why
- Today a folder's browser is always headless. On an ADE Computer the person already watches a desktop, but cannot
  see what the agent's browser does, or take over.
- `bin/browser login` does not work inside an ADE Computer: `127.0.0.1:6080` is the computer's own desktop (noVNC),
  so the sign-in view's port is taken, and there is no SSH server for the tunnel it prints (checked 2026-12-05).
- Elsewhere (a server, a Mac) nothing changes.

## The change
Builds on `main`. ade-computer does not change: its image already sets `DISPLAY=:1`, writes `/etc/ade-computer-image`
(the container alone; `/etc/ade-computer` is written on plain machines too) and installs Playwright's Chromium for the
pinned Playwright MCP. That pin and the hub's (`browser_mcp_pkg`) must move together (contract).

### 1. Where the browser shows: `ade_computer`, `ade_desktop` and `browser_desktop` in `bin/lib.sh`
`bin/lib.sh:897-898`
```bash
# browser_mcp_pkg: the one pinned Playwright MCP: bin/browser run execs it, bin/server installs its own Playwright's Chromium
browser_mcp_pkg() { echo "@playwright/mcp@0.0.84"; }
```
```diff
 # browser_mcp_pkg: the one pinned Playwright MCP: bin/browser run execs it, bin/server installs its own Playwright's Chromium
 browser_mcp_pkg() { echo "@playwright/mcp@0.0.84"; }
+# ade_computer: an ADE Computer's container (/etc/ade-computer-image; /etc/ade-computer is on plain machines too). The
+# marker's path moves only in the tests (AGENT_COMPUTER_MARK, with AGENT_PLATFORM_TEST=1). ade_desktop: and a local
+# display that answers (DISPLAY=:N, :N.S or unix:N, and xdpyinfo, as the image's health check; a forwarded host:N never
+# counts). bin/browser login uses it whenever it holds (story V6).
+ade_computer() { local m=/etc/ade-computer-image; [ "${AGENT_PLATFORM_TEST:-}" != 1 ] || m="${AGENT_COMPUTER_MARK:-$m}"; [ -f "$m" ]; }
+ade_desktop() { ade_computer && [[ "${DISPLAY:-}" =~ ^(unix)?:[0-9]+(\.[0-9]+)?$ ]] || return 1
+  if command -v timeout >/dev/null 2>&1; then timeout 3 xdpyinfo; else xdpyinfo; fi >/dev/null 2>&1; }   # as the image's health check
+# browser_desktop: the agents' browsers show there too: HUB_BROWSER_DESKTOP=on (or 1) in the committed hub.conf; off, 0
+# or unset: headless; any other value is refused, and they stay headless. bin/browser reads it from the committed
+# hub.conf, in a fresh Bash with an empty environment, before this file sources .local/hub.conf (BROWSER_DESKTOP_SW,
+# readonly), so nothing .local/hub.conf does (readonly, a redefined unset, hub_policy_vars or env) reaches it
+browser_desktop() { local v
+  v="${BROWSER_DESKTOP_SW:-off}"   # bin/browser reads it before .local/hub.conf is sourced
+  case "$v" in on|1) ade_desktop ;; off|0) return 1 ;;
+    *) echo "browser: HUB_BROWSER_DESKTOP must be on or off (1 or 0) in hub.conf; the browser stays headless" >&2; return 1 ;; esac; }
```

### 2. The switch: the committed `hub.conf` only, on in new hubs
It is hub policy, like `HUB_BROWSER_PROFILE_*`: never the environment, never `.local/hub.conf`. `bin/browser` reads it
from the committed `hub.conf`, in a fresh Bash with an empty environment, before `lib.sh` sources `.local/hub.conf`
(§1, §5), so not even a `readonly`, a redefined `unset` or a function named `env` or `/usr/bin/env` in
`.local/hub.conf` reaches it: the restore below cannot undo those (bin/paste-guard reads its switch apart for the same
reason). The key also joins `hub_policy_vars`, the list of policy keys. `bin/lib.sh:504-508`
```bash
hub_policy_vars() { echo HUB_PROVIDER HUB_PROVIDERS_ALLOWED HUB_OWNED_BY_OWNER HUB_GEMINI_CLIENT_APPROVED HUB_AGENT_ANTHROPIC_KEY HUB_SECRET_STORE HUB_PASTE_GUARD $(compgen -v HUB_ROLE_) $(compgen -v HUB_BROWSER_PROFILE_); }
# hub.conf (written by bin/init): who this agent is and what it can reach. Names and locations only, never secrets.
# AGENT_* environment variables override it (tests use them). Provider choice, role tables, hub ownership, HUB_AGENT_ANTHROPIC_KEY
# and HUB_PASTE_GUARD (bin/paste-guard, story K2) come only from hub.conf.
unset HUB_PROVIDER HUB_PROVIDERS_ALLOWED HUB_OWNED_BY_OWNER HUB_GEMINI_CLIENT_APPROVED HUB_AGENT_ANTHROPIC_KEY HUB_SECRET_STORE HUB_PASTE_GUARD
```
```diff
-hub_policy_vars() { echo HUB_PROVIDER HUB_PROVIDERS_ALLOWED HUB_OWNED_BY_OWNER HUB_GEMINI_CLIENT_APPROVED HUB_AGENT_ANTHROPIC_KEY HUB_SECRET_STORE HUB_PASTE_GUARD $(compgen -v HUB_ROLE_) $(compgen -v HUB_BROWSER_PROFILE_); }
+hub_policy_vars() { echo HUB_PROVIDER HUB_PROVIDERS_ALLOWED HUB_OWNED_BY_OWNER HUB_GEMINI_CLIENT_APPROVED HUB_AGENT_ANTHROPIC_KEY HUB_SECRET_STORE HUB_PASTE_GUARD HUB_BROWSER_DESKTOP $(compgen -v HUB_ROLE_) $(compgen -v HUB_BROWSER_PROFILE_); }
 # hub.conf (written by bin/init): who this agent is and what it can reach. Names and locations only, never secrets.
 # AGENT_* environment variables override it (tests use them). Provider choice, role tables, hub ownership, HUB_AGENT_ANTHROPIC_KEY
-# and HUB_PASTE_GUARD (bin/paste-guard, story K2) come only from hub.conf.
-unset HUB_PROVIDER HUB_PROVIDERS_ALLOWED HUB_OWNED_BY_OWNER HUB_GEMINI_CLIENT_APPROVED HUB_AGENT_ANTHROPIC_KEY HUB_SECRET_STORE HUB_PASTE_GUARD
+# HUB_PASTE_GUARD (bin/paste-guard, story K2) and HUB_BROWSER_DESKTOP (story V6) come only from hub.conf.
+unset HUB_PROVIDER HUB_PROVIDERS_ALLOWED HUB_OWNED_BY_OWNER HUB_GEMINI_CLIENT_APPROVED HUB_AGENT_ANTHROPIC_KEY HUB_SECRET_STORE HUB_PASTE_GUARD HUB_BROWSER_DESKTOP
```
`bin/lib.sh:516-517` (the comment on the local file)
```diff
-# shared policy (provider choice, ownership, role tables, the agent key's name, the secret store, browser profile
-# switches) stays the committed hub.conf's alone.
+# shared policy (provider choice, ownership, role tables, the agent key's name, the secret store, the browser's profile
+# and desktop switches) stays the committed hub.conf's alone.
```
New hubs get `on` from `bin/init`. The key stays out of `templates/hub.conf.defaults`: `bin/update` adds every new
key there to existing hubs (`bin/update.py:451-464`), and an existing hub keeps it unset (`off`) until the owner adds
it. `bin/init:259-261`
```bash
# the ade-method tag this hub's .ade/rules.md and _bmad/custom/ come from (bin/method sync; the template's pin)
HUB_METHOD_REF=$(q "$(method_pin)")
$(cat "$T/templates/hub.conf.defaults")
```
```diff
 # the ade-method tag this hub's .ade/rules.md and _bmad/custom/ come from (bin/method sync; the template's pin)
 HUB_METHOD_REF=$(q "$(method_pin)")
+# story V6: on (or 1): on an ADE Computer, the agents' browsers show on its desktop (bin/browser login opens there
+# either way); off (or 0): headless. Read from this file only, never .local/hub.conf. Not in hub.conf.defaults, so an
+# update never turns it on in an existing hub
+HUB_BROWSER_DESKTOP=on
 $(cat "$T/templates/hub.conf.defaults")
```

### 3. The agent's browser: `mcp_args` in `bin/browser`
`bin/browser:47-48`
```bash
# mcp_args <folder>: ARGS, the Playwright MCP arguments for that folder
mcp_args() { local o p; o="$(out_dir "$1")" || exit 1; ARGS=(--browser chromium --headless)
```
```diff
 # mcp_args <folder>: ARGS, the Playwright MCP arguments for that folder
-mcp_args() { local o p; o="$(out_dir "$1")" || exit 1; ARGS=(--browser chromium --headless)
+mcp_args() { local o p; o="$(out_dir "$1")" || exit 1; ARGS=(--browser chromium)
+  browser_desktop || ARGS+=(--headless)   # an ADE Computer, HUB_BROWSER_DESKTOP=on: a window the person watches (story V6)
```

### 4. `login` on the desktop
The wait loop becomes a function that the tunnelled view and the desktop both use. On the desktop, an end of input
does not close the window: `! bin/browser login` in a session has none. `bin/browser:54-55`
```bash
  ARGS+=(--output-dir "$o"); }
case "${1:-}" in
```
```diff
   ARGS+=(--output-dir "$o"); }
+# hold <folder> [desktop]: keep the sign-in browser (CP) open until Enter, an end of input, its close, or SECS (MIN
+# minutes). On the desktop an end of input does not close it (`! bin/browser login` in a session has none): the
+# window or the deadline does; and a Chromium that stops within 5 s failed (return 1, nothing printed)
+hold() { local END why="closed" t0 r eof=0 s0=$SECONDS; END=$(( $(date +%s) + SECS ))
+  # a read that times out keeps it (over 128, or 1 after the full 2 s in Bash 3.2, whose read -t says 1 for a timeout
+  # as for an end of input)
+  while kill -0 "$CP" 2>/dev/null; do
+    [ "$(date +%s)" -lt "$END" ] || { why="closed after $MIN minutes (HUB_BROWSER_VIEW_MINUTES)"; break; }
+    [ "$eof" = 0 ] || { sleep 2; continue; }
+    t0=$SECONDS; read -r -t 2 _; r=$?; [ "$r" != 0 ] || break
+    { [ "$r" -gt 128 ] || [ $((SECONDS - t0)) -ge 2 ]; } && continue
+    [ -n "${2:-}" ] || break; eof=1; done
+  [ -z "${2:-}" ] || kill -0 "$CP" 2>/dev/null || [ $((SECONDS - s0)) -ge 5 ] || return 1
+  echo "browser: $why; the session is kept in $1's profile"; }
 case "${1:-}" in
```
The desktop branch comes before the view's port is read or checked. On an ADE Computer, `login` always uses the
desktop, whatever the switch says; with no local display that answers it refuses. Its window is marked, it warns when
agents are browsing, it checks that its own Chromium holds the profile (an agent's Chromium started meanwhile would
take the page), and off the desktop an invalid view port is exit 2 (today it is read and not checked).
`bin/browser:66-69`
```bash
    for t in Xvfb x11vnc websockify; do command -v "$t" >/dev/null 2>&1 || { echo "browser: $t is not installed (bin/server install)" >&2; exit 1; }; done
    P="$(browser_profile_dir "$2")" || exit 1; WP="$(view_port)"
    in_use "$P" && { echo "browser: $2's profile is open in Chromium (an agent's browser?); close it first" >&2; exit 1; }
    port_free "$WP" || { echo "browser: 127.0.0.1:$WP is in use; set HUB_BROWSER_VIEW_PORT in hub.conf to a free port" >&2; exit 1; }
```
```diff
-    for t in Xvfb x11vnc websockify; do command -v "$t" >/dev/null 2>&1 || { echo "browser: $t is not installed (bin/server install)" >&2; exit 1; }; done
-    P="$(browser_profile_dir "$2")" || exit 1; WP="$(view_port)"
+    D=""; ade_desktop && D=1
+    if [ -z "$D" ] && ade_computer; then echo "browser: on an ADE Computer, login opens on its desktop; no local display answers on DISPLAY=${DISPLAY:-} (:N)" >&2; exit 1; fi
+    [ -n "$D" ] || for t in Xvfb x11vnc websockify; do command -v "$t" >/dev/null 2>&1 || { echo "browser: $t is not installed (bin/server install)" >&2; exit 1; }; done
+    P="$(browser_profile_dir "$2")" || exit 1; [ -n "$D" ] || { WP="$(view_port)" || exit 2; }
     in_use "$P" && { echo "browser: $2's profile is open in Chromium (an agent's browser?); close it first" >&2; exit 1; }
+    if [ -n "$D" ]; then   # an ADE Computer: Chromium on the desktop the person already sees (story V6)
+      # an agent's browser (Playwright starts it with --remote-debugging-pipe) can open a window that takes the keyboard
+      pgrep -u "$(id -u)" -f -- --remote-debugging-pipe >/dev/null 2>&1 &&
+        echo "browser: agents are browsing on this desktop; stop them (Esc in their sessions) while you sign in: a new window takes the keyboard"
+      SB=(); unshare -U true 2>/dev/null || SB=(--no-sandbox)   # as the image's Chromium: no user namespace, no sandbox
+      "$C" ${SB[@]+"${SB[@]}"} --class=ade-sign-in --window-name="ADE sign-in: $2" --user-data-dir="$P" --disk-cache-dir="$P/cache" --no-first-run --no-default-browser-check --new-window "$U" >/dev/null 2>&1 & CP=$!
+      trap 'kill "$CP" 2>/dev/null; wait "$CP" 2>/dev/null' EXIT
+      # a Chromium already on the profile (an agent's, opened meanwhile) takes the page into its own window
+      sleep 1; L="$(readlink "$P/SingletonLock" 2>/dev/null)" || L=""
+      if [ -n "$L" ] && [ "${L##*-}" != "$CP" ] && kill -0 "${L##*-}" 2>/dev/null; then echo "browser: another Chromium holds $2's profile (an agent's?); the sign-in page may have opened in its window: close it there and do not sign in" >&2; exit 1; fi
+      kill -0 "$CP" 2>/dev/null || { echo "browser: Chromium did not start on this computer's desktop ($DISPLAY)" >&2; exit 1; }
+      echo "browser: $2's profile is open on $U, on this computer's desktop, in the window \"ADE sign-in: $2\", for $MIN minutes at most."
+      if [ -t 0 ]; then echo "  Sign in yourself, then press Enter here (or close the browser) to close it."
+      else echo "  Sign in yourself, then close the browser to end it."; fi
+      hold "$2" desktop || { L="$(readlink "$P/SingletonLock" 2>/dev/null)" || L=""
+        if [ -n "$L" ] && [ "${L##*-}" != "$CP" ] && kill -0 "${L##*-}" 2>/dev/null; then echo "browser: another Chromium holds $2's profile (an agent's?); the sign-in page may have opened in its window: close it there and do not sign in" >&2
+        else echo "browser: Chromium stopped right after it started on this computer's desktop ($DISPLAY)" >&2; fi; exit 1; }
+      exit 0; fi
     port_free "$WP" || { echo "browser: 127.0.0.1:$WP is in use; set HUB_BROWSER_VIEW_PORT in hub.conf to a free port" >&2; exit 1; }
```
V3's wait loop becomes a call to `hold`, so the tunnelled view behaves as today. `bin/browser:97-103`
```bash
    END=$(( $(date +%s) + SECS )); why="closed"
    # Enter or an end of input closes it; a read that times out keeps it (over 128, or 1 after the full 2 s in Bash 3.2,
    # whose read -t says 1 for a timeout as for an end of input)
    while kill -0 "$CP" 2>/dev/null; do
      [ "$(date +%s)" -lt "$END" ] || { why="closed after $MIN minutes (HUB_BROWSER_VIEW_MINUTES)"; break; }
      t0=$SECONDS; read -r -t 2 _; r=$?; [ "$r" != 0 ] || break; [ "$r" -gt 128 ] || [ $((SECONDS - t0)) -ge 2 ] || break; done
    echo "browser: $why; the session is kept in $2's profile" ;;
```
```diff
-    END=$(( $(date +%s) + SECS )); why="closed"
-    # Enter or an end of input closes it; a read that times out keeps it (over 128, or 1 after the full 2 s in Bash 3.2,
-    # whose read -t says 1 for a timeout as for an end of input)
-    while kill -0 "$CP" 2>/dev/null; do
-      [ "$(date +%s)" -lt "$END" ] || { why="closed after $MIN minutes (HUB_BROWSER_VIEW_MINUTES)"; break; }
-      t0=$SECONDS; read -r -t 2 _; r=$?; [ "$r" != 0 ] || break; [ "$r" -gt 128 ] || [ $((SECONDS - t0)) -ge 2 ] || break; done
-    echo "browser: $why; the session is kept in $2's profile" ;;
+    hold "$2" ;;
```

### 5. The header of `bin/browser`
`bin/browser:2-4`
```bash
# bin/browser run|mcp|login|forget|status: browser automation on the server (story V3; `ade browser ...` runs it).
# Contract: .ade/context/browser.md. Agents use the Playwright MCP, headless Chromium; the ade-skills `browser`
# plugin's ask-first rules stay unchanged (no form submit, purchase or message without the owner's word).
```
```diff
-# bin/browser run|mcp|login|forget|status: browser automation on the server (story V3; `ade browser ...` runs it).
-# Contract: .ade/context/browser.md. Agents use the Playwright MCP, headless Chromium; the ade-skills `browser`
-# plugin's ask-first rules stay unchanged (no form submit, purchase or message without the owner's word).
+# bin/browser run|mcp|login|forget|status: browser automation on the server or an ADE Computer (stories V3, V6; `ade
+# browser ...` runs it). Contract: .ade/context/browser.md. Agents use the Playwright MCP, headless Chromium (a window
+# on an ADE Computer's desktop with HUB_BROWSER_DESKTOP=on); the ade-skills `browser` plugin's ask-first rules stay
+# unchanged (no form submit, purchase or message without the owner's word).
```
`bin/browser:7-15`
```bash
#   mcp <folder>            those arguments, one JSON object {"args": [...]}: headless Chromium; --isolated (no logins) by
#                           default; --user-data-dir <its profile> (and a --config keeping Chromium's disk cache in it)
#                           only when hub.conf has HUB_BROWSER_PROFILE_<KEY>=1 (KEY = the folder path upper-case, / and
#                           - as _); --output-dir <hub>/<folder>/reports/browser for screenshots and downloads
#   login <folder> <url>    the owner signs in to a tool in that folder's profile: Chromium on a private display (Xvfb,
#                           cookie auth), shown by x11vnc on localhost behind a one-time password and noVNC (websockify)
#                           on 127.0.0.1:HUB_BROWSER_VIEW_PORT (6080), reached only through an SSH tunnel; never a public
#                           port. Enter, closing the browser, or HUB_BROWSER_VIEW_MINUTES (10) ends it and everything
#                           it started.
```
```diff
-#   mcp <folder>            those arguments, one JSON object {"args": [...]}: headless Chromium; --isolated (no logins) by
+#   mcp <folder>            those arguments, one JSON object {"args": [...]}: headless Chromium (a window on an ADE
+#                           Computer's desktop: browser_desktop, story V6); --isolated (no logins) by
 #                           default; --user-data-dir <its profile> (and a --config keeping Chromium's disk cache in it)
 #                           only when hub.conf has HUB_BROWSER_PROFILE_<KEY>=1 (KEY = the folder path upper-case, / and
 #                           - as _); --output-dir <hub>/<folder>/reports/browser for screenshots and downloads
 #   login <folder> <url>    the owner signs in to a tool in that folder's profile: Chromium on a private display (Xvfb,
 #                           cookie auth), shown by x11vnc on localhost behind a one-time password and noVNC (websockify)
 #                           on 127.0.0.1:HUB_BROWSER_VIEW_PORT (6080), reached only through an SSH tunnel; never a public
-#                           port. Enter, closing the browser, or HUB_BROWSER_VIEW_MINUTES (10) ends it and everything
-#                           it started.
+#                           port. On an ADE Computer, Chromium opens on its desktop instead, in a window titled
+#                           "ADE sign-in: <folder>" (exit 1 with no local display): no display, VNC, password or
+#                           tunnel of its own. Enter, closing the browser, or HUB_BROWSER_VIEW_MINUTES (10) ends it and
+#                           everything it started.
```
The switch (§1, §2) is read here, before `lib.sh` sources `.local/hub.conf`: from the committed `hub.conf`, in a fresh
Bash with an empty environment, into a `readonly` variable, so no assignment and no function in `.local/hub.conf` (not
even one named `env` or `/usr/bin/env`) reaches it. The path is `hub_root`'s (`HUB` in the tests, else the hub this
script lives in). `bin/browser` is outside `tests/test_keys.sh`'s absolute-path rule. `bin/browser:21-22`
```bash
set -u; [ "${AGENT_PLATFORM_TEST:-}" = 1 ] || unset HUB
. "$(dirname "$0")/lib.sh"; H="$(hub_root)"
```
```diff
 set -u; [ "${AGENT_PLATFORM_TEST:-}" = 1 ] || unset HUB
+BROWSER_DESKTOP_SW="$(/usr/bin/env -i /bin/bash -c '[ ! -f "$1" ] || . "$1" >/dev/null 2>&1; printf %s "${HUB_BROWSER_DESKTOP:-off}"' _ "${HUB:-$(cd "$(dirname "$0")/.." && pwd)}/hub.conf" 2>/dev/null)"
+readonly BROWSER_DESKTOP_SW   # read before lib.sh sources .local/hub.conf: nothing there can reach it (story V6)
 . "$(dirname "$0")/lib.sh"; H="$(hub_root)"
```

### 6. The contracts and the hub rules
`.ade/context/browser.md:1` before:
> # Browser automation on the server (contract, story V3)

After:
> # Browser automation on the server or an ADE Computer (contract, stories V3, V6)

`.ade/context/browser.md:3` before:
> Agents on the server use the Playwright MCP with headless Chromium.

After:
> Agents on the server use the Playwright MCP with headless Chromium; on an ADE Computer, Chromium can show on its
> desktop (below).

`.ade/context/browser.md:19` before:
> `mcp <folder>` prints `{"args": [...]}`, the arguments `run` uses: `--browser chromium --headless`, then `--isolated`

After:
> `mcp <folder>` prints `{"args": [...]}`, the arguments `run` uses: `--browser chromium`, then `--headless` (not on an
> ADE Computer's desktop with `HUB_BROWSER_DESKTOP=on`, below), then `--isolated`

New section after "Profiles" (after line 43):
> ## On an ADE Computer (story V6)
> - `ade_desktop` (`bin/lib.sh`) holds in an ADE Computer's container (`/etc/ade-computer-image`; a plain machine's
>   `/etc/ade-computer` never counts) with a local display that answers (`:N`, `:N.S` or `unix:N`, asked with
>   `xdpyinfo`, 3 s at most; a forwarded `host:N` never counts). The marker's path moves only in the tests
>   (`AGENT_COMPUTER_MARK`, with `AGENT_PLATFORM_TEST=1`).
> - `HUB_BROWSER_DESKTOP=on|off` (or `1|0`) comes from the committed `hub.conf` only: `bin/browser` reads it there, in a
>   fresh Bash with an empty environment, before `lib.sh` sources `.local/hub.conf`, and `browser_desktop` checks that
>   value. So neither the environment nor anything in `.local/hub.conf` sets it (it is a `hub_policy_vars` key too).
>   Unset is `off`; any other value is refused on stderr, and the browser stays headless. `bin/init` writes `on` into a
>   new hub; the key is not in `hub.conf.defaults`, so an update never turns it on in an existing hub. When it
>   is on and `ade_desktop` holds, `mcp` and `run` leave out `--headless`. The folder's Chromium is then a window on
>   the desktop, where the person watches it. Profiles, `--isolated`, `--output-dir` and the permissions are as above.
> - Sign in only in a window you opened yourself with `bin/browser login` in your own terminal: it is titled
>   "ADE sign-in: <folder>" (class `ade-sign-in`). Never sign in, or type a secret, in an agent's window: what is typed
>   there reaches the model in its next snapshot, and an agent's page can look like a sign-in page.
> - To take over an agent's window, or to sign in, first stop the agents on this desktop (Esc in their sessions):
>   nothing tells an agent the person clicked into its window, and a window that opens takes the keyboard focus
>   (XFCE). Each waits until told to go on. `login` warns when agents are browsing.
> - On an ADE Computer, `login` always opens Chromium on the folder's profile on the desktop, whatever the switch. It
>   uses no Xvfb, x11vnc, websockify, password, port or tunnel, and needs none of them installed; with no local display
>   that answers it is exit 1. Chromium keeps its sandbox where `unshare -U true` works, and otherwise runs with
>   `--no-sandbox`, as the image's Chromium does. A Chromium that does not start, or stops within 5 s, is exit 1; so is
>   one whose page went to another Chromium on the profile (an agent's, opened meanwhile), with a word not to sign in
>   there. Enter, closing the browser, or `HUB_BROWSER_VIEW_MINUTES` ends it and stops Chromium; an end of input does
>   not. Run it in a terminal on the desktop: `! bin/browser login` in a session cannot send Enter, and the session's
>   command time limit may end it first. The refusals above hold.
> - The image's `PLAYWRIGHT_MCP_VERSION` and `browser_mcp_pkg` must name the same version: the image installs that
>   version's Chromium only.

`.ade/context/per-machine.md:19-21`
```diff
 - **Policy exception:** `HUB_PROVIDER`, `HUB_PROVIDERS_ALLOWED`, `HUB_OWNED_BY_OWNER`, `HUB_GEMINI_CLIENT_APPROVED`,
-  `HUB_AGENT_ANTHROPIC_KEY`, `HUB_SECRET_STORE`, every `HUB_ROLE_*` and every `HUB_BROWSER_PROFILE_*` are read from the
-  committed `hub.conf` only (`hub_policy_vars`): a local file cannot loosen the hub's policy. A value set there is ignored.
+  `HUB_AGENT_ANTHROPIC_KEY`, `HUB_SECRET_STORE`, `HUB_BROWSER_DESKTOP`, every `HUB_ROLE_*` and every
+  `HUB_BROWSER_PROFILE_*` are read from the committed `hub.conf` only (`hub_policy_vars`): a local file cannot loosen
+  the hub's policy. A value set there is ignored.
```
`templates/hub/CLAUDE.md:87-90`
```diff
 - **Browser:** the `browser` plugin's ask-first rules hold unchanged: no form submit, purchase or message without
   {{OWNER}}'s word. On the server that word comes over Telegram. A folder's logged-in profile is opt-in
   (`HUB_BROWSER_PROFILE_<FOLDER>=1` in hub.conf, e.g. `..._PROJECTS_ACME`); {{OWNER}} signs in with `bin/browser login
-  <folder> <url>`, never you. In a folder, use its own `playwright` MCP server (`.mcp.json`, `bin/browser run`).
+  <folder> <url>` in their own terminal; never you, and never run it yourself. In a folder, use its own `playwright`
+  MCP server (`.mcp.json`, `bin/browser run`). On an ADE Computer your browser may be a window on the desktop.
+  {{OWNER}} stops you (Esc) before taking it over or signing in; wait until told to go on. Sign-ins happen in
+  `bin/browser login`'s window, never in your window: what is typed there reaches you.
```

### 7. Tests: `tests/test_browser.sh` and `tests/test_init.sh`
Hermetic by default: no ADE Computer unless a test makes one. `tests/test_browser.sh:9`
```bash
export HOME="$S/home" AGENT_STATE="$S/state" S; unset PLAYWRIGHT_BROWSERS_PATH HUB_BROWSER_VIEW_PORT HUB_BROWSER_VIEW_MINUTES
```
```diff
-export HOME="$S/home" AGENT_STATE="$S/state" S; unset PLAYWRIGHT_BROWSERS_PATH HUB_BROWSER_VIEW_PORT HUB_BROWSER_VIEW_MINUTES
+export HOME="$S/home" AGENT_STATE="$S/state" S AGENT_COMPUTER_MARK="$S/no-computer"   # no ADE Computer unless a test makes one
+unset PLAYWRIGHT_BROWSERS_PATH HUB_BROWSER_VIEW_PORT HUB_BROWSER_VIEW_MINUTES DISPLAY HUB_BROWSER_DESKTOP
```
The new checks, after `ask_first_unchanged`:
```bash
printf '#!/bin/bash\n[ ! -e "$S/no-x" ]\n' > "$S/bin/xdpyinfo"; chmod +x "$S/bin/xdpyinfo"   # the display answers, unless $S/no-x
computer() { echo 0.1.0 > "$S/computer"; rm -f "$S/no-x"; export AGENT_COMPUTER_MARK="$S/computer" DISPLAY=:1; }   # an ADE Computer's desktop
no_computer() { rm -f "$S/computer" "$S/no-x"; export AGENT_COMPUTER_MARK="$S/no-computer"; unset DISPLAY; }
no_view_tools() {   # prints PATH without Xvfb, x11vnc and websockify: the fakes and any real ones (CI runners have Xvfb)
  rm -rf "$S/path"; python3 - "$S/path" <<'PY'
import os, sys
out, keep, n = sys.argv[1], [], 0
for d in os.environ["PATH"].split(":"):
    if not os.path.isdir(d): continue
    if not any(os.path.exists(os.path.join(d, t)) for t in ("Xvfb", "x11vnc", "websockify")): keep.append(d); continue
    n += 1; f = os.path.join(out, str(n)); os.makedirs(f); keep.append(f)
    for e in os.listdir(d):
        if e not in ("Xvfb", "x11vnc", "websockify"): os.symlink(os.path.join(d, e), os.path.join(f, e))
print(":".join(keep))
PY
}
desktop_shows_browser() {   # AC1
  make_chromium; computer; local v
  for v in "on :1" "1 :1.0" "on unix:1"; do set -- $v; conf "HUB_BROWSER_DESKTOP=$1"; export DISPLAY="$2"; mcp_args projects/acme > "$S/args"
    [ -s "$S/args" ] && ! grep -qx -- --headless "$S/args" || fail "a window on the desktop ($v): $(cat "$S/args")"; done
  export DISPLAY=:1; conf 'HUB_BROWSER_DESKTOP=on'; mcp_args projects/acme > "$S/args"
  [ "$(arg_after --browser "$S/args")" = chromium ] && grep -qx -- --isolated "$S/args" || fail "Chromium, isolated by default"
  assert_eq "$(arg_after --output-dir "$S/args")" "$HUB/projects/acme/reports/browser" "files stay in the folder"
  conf 'HUB_BROWSER_DESKTOP=on' 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; mcp_args projects/acme > "$S/args"
  assert_eq "$(arg_after --user-data-dir "$S/args")" "$P_ACME" "profile mode on the desktop"; grep -qx -- --headless "$S/args" && fail "profile mode shows too"
  rm -f "$S/npx.argv"; bin/browser run projects/acme; [ -s "$S/npx.argv" ] || fail "run ran"
  grep -qx -- --headless "$S/npx.argv" && fail "run passes the same arguments"
  no_computer
}
headless_elsewhere() {   # AC2
  make_chromium; conf 'HUB_BROWSER_DESKTOP=on'; local c
  grep -q 'local m=/etc/ade-computer-image;' bin/lib.sh || fail "only the container's marker counts (the tests move it)"
  for c in "none :1" "mark -" "mark localhost:10.0" "mark host:1" "no-x :1"; do set -- $c
    rm -f "$S/computer" "$S/no-x"; [ "$1" = none ] || echo 0.1.0 > "$S/computer"; [ "$1" = no-x ] && touch "$S/no-x"
    export AGENT_COMPUTER_MARK="$S/computer"; if [ "$2" = - ]; then unset DISPLAY; else export DISPLAY="$2"; fi
    mcp_args projects/acme | grep -qx -- --headless || fail "headless: $c"; done
  if command -v timeout >/dev/null 2>&1; then computer; printf '#!/bin/bash\nsleep 30\n' > "$S/bin/xdpyinfo"; t0=$SECONDS
    mcp_args projects/acme | grep -qx -- --headless || fail "headless: a display that never answers"
    [ $((SECONDS - t0)) -lt 10 ] || fail "a display that never answers: mcp waited $((SECONDS - t0)) s"
    printf '#!/bin/bash\n[ ! -e "$S/no-x" ]\n' > "$S/bin/xdpyinfo"; fi
  computer; for c in '# none' 'HUB_BROWSER_DESKTOP=off' 'HUB_BROWSER_DESKTOP=0' 'HUB_BROWSER_DESKTOP=ON'; do conf "$c"
    mcp_args projects/acme 2> "$S/err" | grep -qx -- --headless || fail "headless: $c"; done
  assert_contains "$S/err" "must be on or off" "a value other than on or off (1 or 0) is refused"
  no_computer
}
desktop_from_conf_only() {   # AC3
  make_chromium; computer; conf '# none'; local o l
  o="$(HUB_BROWSER_DESKTOP=on bin/browser mcp projects/acme)" && [ -n "$o" ] || fail "mcp ran"
  grep -q -- --headless <<<"$o" || fail "the environment does not set HUB_BROWSER_DESKTOP"
  mkdir -p .local   # the forms tests/test_paste_guard.sh:179 checks for its own switch
  for l in 'HUB_BROWSER_DESKTOP=on' 'readonly HUB_BROWSER_DESKTOP=on' 'hub_policy_vars() { echo X; }; HUB_BROWSER_DESKTOP=on' 'unset() { :; }; HUB_BROWSER_DESKTOP=on' \
      'declare -rx HUB_BROWSER_DESKTOP=on' 'env() { printf on; }' '/usr/bin/env() { printf on; }' 'BROWSER_DESKTOP_SW=on'; do
    echo "$l" > .local/hub.conf; o="$(bin/browser mcp projects/acme 2>/dev/null)"
    [ -n "$o" ] && grep -q -- --headless <<<"$o" || fail ".local/hub.conf does not set it ($l)"; done
  rm -f .local/hub.conf; conf 'HUB_BROWSER_DESKTOP=on'
  # outside the tests the marker is /etc/ade-computer-image, whatever AGENT_COMPUTER_MARK says (skipped on an ADE Computer)
  if [ -e /etc/ade-computer-image ]; then echo "skip: desktop_from_conf_only's last check (on an ADE Computer)" >&2
  else o="$(env -u AGENT_PLATFORM_TEST bin/browser mcp projects/acme)" && grep -q -- --headless <<<"$o" ||
    fail "AGENT_COMPUTER_MARK counts only with the test flag"; fi
  no_computer
}
login_on_desktop() {   # AC4
  make_chromium; computer; local np t wp busy ag; wp="$(free_port)"   # the switch is off: login uses the desktop anyway
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' "HUB_BROWSER_VIEW_PORT=$wp"; rm -f "$S"/*.argv "$S"/*.env "$S"/*.pid "$S/close-browser" "$S/entered"
  python3 -c "$LISTEN" "$wp" & busy=$!; sleep 0.5   # the view's port is taken, as on an ADE Computer
  python3 -c 'import time; time.sleep(30)' --remote-debugging-pipe & ag=$!   # an agent's browser, as Playwright starts it
  np="$(no_view_tools)"   # the desktop needs none of them
  { sleep 3; echo && touch "$S/entered"; } 2>/dev/null | { PATH="$np" bin/browser login projects/acme https://tool.example/login > "$S/out" 2> "$S/err"
    echo $? > "$S/rc"; }
  kill "$busy" "$ag" 2>/dev/null; wait "$busy" "$ag" 2>/dev/null
  assert_eq "$(cat "$S/rc")" 0 "login on the desktop: $(cat "$S/err")"; [ -e "$S/entered" ] || fail "it waited for Enter"
  grep -qx "DISPLAY=:1" "$S/chrome.env" || fail "Chromium on the computer's own display"
  grep -qx -- "--user-data-dir=$P_ACME" "$S/chrome.argv" && grep -qx -- "--disk-cache-dir=$P_ACME/cache" "$S/chrome.argv" &&
    grep -qx "https://tool.example/login" "$S/chrome.argv" || fail "the folder's profile: $(cat "$S/chrome.argv")"
  grep -qx -- "--class=ade-sign-in" "$S/chrome.argv" && grep -qx -- "--window-name=ADE sign-in: projects/acme" "$S/chrome.argv" ||
    fail "login's window is marked: $(cat "$S/chrome.argv")"
  for t in Xvfb x11vnc websockify; do [ -e "$S/$t.argv" ] && fail "$t started on the desktop"; done
  grep -qi -E 'password|ssh -N|vnc\.html' "$S/out" && fail "no password, tunnel or view address: $(cat "$S/out")"
  assert_contains "$S/out" "desktop" "says where it opened"
  assert_contains "$S/out" "ADE sign-in: projects/acme" "names its window"
  assert_contains "$S/out" "agents are browsing" "warns that an agent's window can take the keyboard"
  sleep 0.5; alive chrome && fail "Enter closes Chromium"
  no_computer
}
login_desktop_ends() {   # AC5
  make_chromium; computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; rm -f "$S"/*.argv "$S"/*.env "$S"/*.pid "$S/close-browser"
  local np tp lp i t; np="$(no_view_tools)"
  # the fakes of Xvfb, x11vnc and websockify stay on PATH this time: none of them starts. Closed after 7 s (within 5 s fails)
  ( sleep 7; touch "$S/close-browser" ) & tp=$!; sleep 40 | bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1 & lp=$!
  for i in $(seq 1 80); do kill -0 "$lp" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$lp" 2>/dev/null && { kill "$lp"; fail "closing the browser ends it"; }; wait "$tp"; rm -f "$S/close-browser"
  grep -qx "DISPLAY=:1" "$S/chrome.env" || fail "it opened on the desktop: $(cat "$S/out")"
  for t in Xvfb x11vnc websockify; do [ -e "$S/$t.argv" ] && fail "$t started on the desktop (its fake was on PATH)"; done
  assert_contains "$S/out" "browser: closed;" "says it was closed"
  rm -f "$S"/*.env "$S"/*.pid; ( sleep 7; touch "$S/close-browser" ) & tp=$!   # an end of input does not close it
  PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1 < /dev/null & lp=$!
  sleep 3; kill -0 "$lp" 2>/dev/null || fail "an end of input closed it on the desktop: $(cat "$S/out")"
  for i in $(seq 1 80); do kill -0 "$lp" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$lp" 2>/dev/null && { kill "$lp"; fail "after an end of input, closing the browser ends it"; }; wait "$tp"; rm -f "$S/close-browser"
  assert_contains "$S/out" "close the browser to end it" "with no terminal, it says to close the browser"
  mkdir -p "$S/pg"; printf '#!/bin/bash\n[ -e "$S/agents" ]\n' > "$S/pg/pgrep"; chmod +x "$S/pg/pgrep"
  { sleep 2; echo; } | PATH="$S/pg:$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1
  grep -q "agents are browsing" "$S/out" && fail "no agent browsing: no warning: $(cat "$S/out")"
  touch "$S/agents"; { sleep 2; echo; } | PATH="$S/pg:$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1
  rm -f "$S/agents"; assert_contains "$S/out" "agents are browsing" "an agent browsing: the warning"
  rm -f "$S"/*.env "$S"/*.pid; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' 'HUB_BROWSER_VIEW_MINUTES=0.1'
  sleep 40 | PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2>&1 & lp=$!
  for i in $(seq 1 80); do kill -0 "$lp" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$lp" 2>/dev/null && { kill "$lp"; fail "it outlived its deadline"; }; sleep 0.5; alive chrome && fail "Chromium outlived the deadline"
  assert_contains "$S/out" "is open on" "it opened on the desktop"
  assert_contains "$S/out" "closed after 0.1 minutes (HUB_BROWSER_VIEW_MINUTES)" "says the time ran out"
  no_computer
}
login_desktop_fails_closed() {   # AC6
  computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; mkdir -p "$(dirname "$CH")"; local np; np="$(no_view_tools)"
  printf '#!/bin/bash\nexit 1\n' > "$CH"; chmod +x "$CH"
  PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" </dev/null; assert_eq "$?" 1 "Chromium did not start"
  assert_contains "$S/err" "did not start on this computer's desktop" "says why"; grep -q "is open on" "$S/out" && fail "says nothing opened: $(cat "$S/out")"
  printf '#!/bin/bash\nsleep 2\n' > "$CH"   # it starts, then stops within 5 s
  PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" </dev/null; assert_eq "$?" 1 "Chromium stopped at once"
  assert_contains "$S/err" "stopped right after it started" "says why"
  make_chromium; no_computer
}
login_desktop_refusals() {   # AC7
  make_chromium; computer; conf '# none'; local np d st; np="$(no_view_tools)"
  bin/browser login projects/acme https://tool.example/ >/dev/null 2> "$S/err" </dev/null; assert_eq "$?" 2 "profile mode off"
  assert_contains "$S/err" "HUB_BROWSER_PROFILE_PROJECTS_ACME=1" "says how"
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; bin/browser login projects/acme 'javascript:alert(1)' >/dev/null 2>&1 </dev/null; assert_eq "$?" 2 "only http(s)"
  ( umask 077; mkdir -p "$P_ACME" ); ln -sfn "host-$$" "$P_ACME/SingletonLock"; rm -f "$S/chrome.pid"
  PATH="$np" bin/browser login projects/acme https://tool.example/ >/dev/null 2> "$S/err" </dev/null; assert_eq "$?" 1 "the profile is open"
  assert_contains "$S/err" "is open in Chromium" "says why"; [ -e "$S/chrome.pid" ] && fail "no second Chromium on an open profile"; rm -f "$P_ACME/SingletonLock"
  for d in localhost:10.0 :1; do [ "$d" = :1 ] && touch "$S/no-x"   # a forwarded display; a local one no X server answers
    DISPLAY="$d" bin/browser login projects/acme https://tool.example/ >/dev/null 2> "$S/err" </dev/null
    assert_eq "$?" 1 "no local display ($d)"; assert_contains "$S/err" "login opens on its desktop" "says why"
    [ -e "$S/chrome.pid" ] && fail "no Chromium without a local display ($d)"; done; rm -f "$S/no-x"
  # an agent opens the profile as login starts: Chromium hands the page to the agent's window (login's exits, or stays)
  printf '#!/bin/bash\nfor a; do case "$a" in --user-data-dir=*) ln -sfn "host-%s" "${a#*=}/SingletonLock" ;; esac; done\n[ -z "${STAY:-}" ] || sleep 5\n' "$$" > "$CH"
  for st in "" 1; do STAY="$st" PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" </dev/null
    assert_eq "$?" 1 "the page went to another Chromium (STAY=$st)"; assert_contains "$S/err" "do not sign in" "says not to sign in there"
    grep -q "is open on" "$S/out" && fail "says nothing opened: $(cat "$S/out")"; rm -f "$P_ACME/SingletonLock"; done
  make_chromium; no_computer
  conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1' 'HUB_BROWSER_VIEW_PORT=80x'   # off the desktop, a bad view port is exit 2
  bin/browser login projects/acme https://tool.example/ >/dev/null 2> "$S/err" </dev/null; assert_eq "$?" 2 "a bad HUB_BROWSER_VIEW_PORT"
  assert_contains "$S/err" "must be a port number" "says why"
}
login_desktop_late_handoff() {   # the page went to another Chromium after the 1 s check: login still says not to sign in
  computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; local np; np="$(no_view_tools)"; mkdir -p "$(dirname "$CH")"; ( umask 077; mkdir -p "$P_ACME" )
  printf '#!/bin/bash\nfor a; do case "$a" in --user-data-dir=*) u="${a#*=}" ;; esac; done\nsleep 1.5; ln -sfn "host-%s" "$u/SingletonLock"\n' "$$" > "$CH"; chmod +x "$CH"
  PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err" < /dev/null; assert_eq "$?" 1 "a late handoff"
  assert_contains "$S/err" "do not sign in" "a late handoff: says not to sign in there"; rm -f "$P_ACME/SingletonLock"; make_chromium; no_computer
}
login_desktop_stale_lock() {   # a lock naming a dead process is not another Chromium
  computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; local np dp; np="$(no_view_tools)"; mkdir -p "$(dirname "$CH")"; ( umask 077; mkdir -p "$P_ACME" )
  sh -c 'exit 0' & dp=$!; wait "$dp"; ln -sfn "host-$dp" "$P_ACME/SingletonLock"   # stale: Chromium replaces it as it starts
  printf '#!/bin/bash\necho $$ > "$S/chrome.pid"\nfor a; do case "$a" in --user-data-dir=*) u="${a#*=}" ;; esac; done\nsleep 1.5; ln -sfn "host-$$" "$u/SingletonLock"\nsleep 8\n' > "$CH"; chmod +x "$CH"
  { sleep 4; echo; } | PATH="$np" bin/browser login projects/acme https://tool.example/ > "$S/out" 2> "$S/err"; assert_eq "$?" 0 "a stale lock: $(cat "$S/err")"
  rm -f "$P_ACME/SingletonLock"; make_chromium; no_computer
}
login_desktop_refusal_stops_chromium() {   # a refused login stops its own Chromium
  computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; local np; np="$(no_view_tools)"; mkdir -p "$(dirname "$CH")"; ( umask 077; mkdir -p "$P_ACME" )
  printf '#!/bin/bash\necho $$ > "$S/chrome.pid"\nfor a; do case "$a" in --user-data-dir=*) ln -sfn "host-%s" "${a#*=}/SingletonLock" ;; esac; done\nsleep 5\n' "$$" > "$CH"; chmod +x "$CH"
  PATH="$np" bin/browser login projects/acme https://tool.example/ > /dev/null 2>&1 < /dev/null; assert_eq "$?" 1 "refused"
  sleep 0.5; alive chrome && fail "the refused login's Chromium is left running"; rm -f "$P_ACME/SingletonLock"; make_chromium; no_computer
}
contract_says_desktop() {   # AC8
  grep -q '^## On an ADE Computer (story V6)' .ade/context/browser.md && grep -q 'HUB_BROWSER_DESKTOP' .ade/context/browser.md &&
    grep -q 'forwarded `host:N` never counts' .ade/context/browser.md && grep -q 'Never sign in, or type a secret' .ade/context/browser.md &&
    grep -q '"ADE sign-in: <folder>"' .ade/context/browser.md && grep -q 'first stop the agents' .ade/context/browser.md &&
    grep -q 'never in your window' templates/hub/CLAUDE.md && grep -q 'HUB_BROWSER_DESKTOP' .ade/context/per-machine.md ||
    fail "the contract, the hub rules and per-machine say when the browser shows on the desktop and where to sign in"
}
login_desktop_sandbox() {   # AC9
  make_chromium; computer; conf 'HUB_BROWSER_PROFILE_PROJECTS_ACME=1'; local np r; np="$(no_view_tools)"; mkdir -p "$S/ns"
  for r in 1 0; do printf '#!/bin/bash\nexit %s\n' "$r" > "$S/ns/unshare"; chmod +x "$S/ns/unshare"; rm -f "$S/chrome.argv" "$S"/*.pid
    { sleep 2; echo; } | PATH="$S/ns:$np" bin/browser login projects/acme https://tool.example/ >/dev/null 2>&1
    [ -s "$S/chrome.argv" ] || fail "Chromium started (unshare exits $r)"
    if [ "$r" = 1 ]; then grep -qx -- --no-sandbox "$S/chrome.argv" || fail "no user namespace: --no-sandbox"
    else grep -qx -- --no-sandbox "$S/chrome.argv" && fail "a user namespace: the sandbox stays on"; fi; done
  no_computer
}
desktop_on_for_new_hubs() {   # AC10 (the new hub's value: tests/test_init.sh, below)
  grep -q 'HUB_BROWSER_DESKTOP' templates/hub.conf.defaults && fail "not in hub.conf.defaults: an update never turns it on in an existing hub"
  grep -q '^HUB_BROWSER_DESKTOP=on$' bin/init || fail "bin/init writes it on for a new hub"
}
```
`tests/test_browser.sh:205`
```bash
ALL="server_installs_chromium isolated_by_default out_dir_stays_in_folder wired_through_folder_mcp hub_from_own_path login_tunnelled_view view_fails_closed profiles_per_folder ask_first_unchanged"
```
```diff
-ALL="server_installs_chromium isolated_by_default out_dir_stays_in_folder wired_through_folder_mcp hub_from_own_path login_tunnelled_view view_fails_closed profiles_per_folder ask_first_unchanged"
+ALL="server_installs_chromium isolated_by_default out_dir_stays_in_folder wired_through_folder_mcp hub_from_own_path login_tunnelled_view view_fails_closed profiles_per_folder ask_first_unchanged
+  desktop_shows_browser headless_elsewhere desktop_from_conf_only login_on_desktop login_desktop_ends login_desktop_fails_closed
+  login_desktop_refusals login_desktop_late_handoff login_desktop_stale_lock login_desktop_refusal_stops_chromium
+  contract_says_desktop login_desktop_sandbox desktop_on_for_new_hubs"
```
`tests/test_init.sh:81-82`
```diff
 assert_contains hub.conf "HUB_AUTO_SYNC=1" "auto sync on by default"
 assert_contains hub.conf "HUB_ONETIME_URL=https://us.onetimesecret.com" "the one-time link service (story I6)"
+assert_contains hub.conf "HUB_BROWSER_DESKTOP=on" "a new hub shows its agents' browsers on an ADE Computer's desktop (story V6)"
```

## Acceptance criteria (`tests/test_browser.sh`; AC10 also `tests/test_init.sh`)
1. **desktop_shows_browser**: Given an ADE Computer (the `/etc/ade-computer-image` marker) with a local display that
   answers (`:1`, `:1.0` or `unix:1`) and `HUB_BROWSER_DESKTOP=on` (or `1`), when `bin/browser mcp` or `run` builds a
   folder's arguments, then they have no `--headless`, and `--browser chromium`, `--isolated` (or the profile in
   profile mode) and `--output-dir` are as today.
2. **headless_elsewhere**: Given no marker, or no display, or a forwarded display (`localhost:10.0`, `host:1`), or a
   local one no X server answers, or `HUB_BROWSER_DESKTOP` unset, `off`, `0` or another value (refused, naming on and
   off), when the arguments are built, then they have `--headless`; and `bin/lib.sh`'s marker is
   `/etc/ade-computer-image` (a source check: the tests move it). (Every case is headless today, so this is a guard.
   With AC1, it shows that only an ADE Computer's local display with the switch on drops `--headless`.)
3. **desktop_from_conf_only**: Given `HUB_BROWSER_DESKTOP=on` in the environment, or in `.local/hub.conf` only (plain,
   `readonly`, or after redefining `hub_policy_vars` or `unset`), then it has no effect. Outside the tests,
   `AGENT_COMPUTER_MARK` has no effect.
4. **login_on_desktop**: Given an ADE Computer with profile mode on, the switch off, the view's port taken, an agent's
   browser running (`--remote-debugging-pipe`), and no Xvfb, x11vnc or websockify on `PATH` (the fakes and any real
   ones), when the owner runs `login <folder> <url>`, then Chromium opens on display `:1` with the folder's profile,
   its cache and the URL, marked `--class=ade-sign-in` and `--window-name=ADE sign-in: <folder>`; no Xvfb, x11vnc or
   websockify starts; the output names the desktop and the window, warns that agents are browsing, and holds no
   password, tunnel or view address; Enter closes Chromium and exits 0.
5. **login_desktop_ends**: Given the sign-in browser open on the desktop (display `:1`; the first time with the fakes
   of Xvfb, x11vnc and websockify on `PATH`, and none of them starts), when the owner closes it after 5 s, or
   `HUB_BROWSER_VIEW_MINUTES` passes, then `login` ends, says which, and Chromium is not left running; an end of input
   does not end it, and the output then says to close the browser.
6. **login_desktop_fails_closed**: Given a Chromium that exits at once, or within 5 s, and none of the three on `PATH`,
   when `login` runs on the desktop, then it exits 1 saying Chromium did not start, or stopped right after it started,
   on this computer's desktop; at once, it says nothing opened.
7. **login_desktop_refusals**: Given an ADE Computer, then profile mode off is exit 2 naming the switch and a
   non-http(s) URL is exit 2 (guards: V3's refusals hold); with none of the three on `PATH`, a profile open in
   Chromium is exit 1 saying so, with no second Chromium; a display that is not local, or that no X server answers, is
   exit 1 saying login opens on the desktop, with no Chromium; a page that went to another Chromium on the profile
   (its lock names another live process), whether login's own Chromium exits or stays, is exit 1 saying not to sign in
   there. Off the desktop, an invalid `HUB_BROWSER_VIEW_PORT` is exit 2.
8. **contract_says_desktop**: `.ade/context/browser.md` has the section "On an ADE Computer (story V6)", naming
   `HUB_BROWSER_DESKTOP`, that a forwarded display never counts, never to sign in in an agent's window, the title of
   login's window, and to stop the agents first; the hub rules say where to sign in; `per-machine.md` lists the key as
   policy.
9. **login_desktop_sandbox**: Given a computer that cannot make a user namespace (a fake `unshare` that fails), when
   `login` opens Chromium on the desktop, then it has `--no-sandbox`; given one that can, then it does not.
10. **desktop_on_for_new_hubs**: Given a new hub from `bin/init`, then its `hub.conf` has `HUB_BROWSER_DESKTOP=on`
    (`tests/test_init.sh`); `templates/hub.conf.defaults` does not have the key, so `bin/update` never adds it to an
    existing hub.

## Boundaries
- Must not change: on a server or a Mac, the arguments and the tunnelled view are as today (`isolated_by_default`,
  `wired_through_folder_mcp`, `login_tunnelled_view` and `view_fails_closed` pass unchanged).
- Must not change: profiles, their paths, modes and switches; the permissions `ask_first_unchanged` checks; the one
  pinned Playwright MCP; the `browser` plugin's ask-first rules.
- Must not change: ade-computer; `templates/hub.conf.defaults` (so an update never turns the switch on).
- Must not change: `bin/server status`'s browser row, "ready (headless Chromium, ...)" (V5 owns that wording), and
  CHANGELOG.md (the release writes it).
- Changes, beyond `bin/browser`, `bin/lib.sh` and `tests/test_browser.sh`: `bin/init` (the switch for new hubs),
  `tests/test_init.sh` (one line), `.ade/context/browser.md`, `.ade/context/per-machine.md` and
  `templates/hub/CLAUDE.md` (its Browser bullet).

## Out of scope
- A browser of our own (Notes).
- A Telegram notice when a profile's sign-in has expired (a later story; the sign-in itself stays with the person at
  the desktop, since the desktop password is a secret and never goes in a chat).
- The `browser` plugin telling the person "sign in in the window on the desktop" (ade-skills).
- The `status` line (V5 owns it).
- Telling the agents' windows apart, per folder (login's own window is marked now): a later story.
- Stopping a new window from taking the focus: an ade-computer story (xfwm4 `prevent_focus_stealing`).
- A doctor check that the hub's Playwright MCP pin matches the image's.
- A hard limit if `login` itself is killed (V3 has none either).
- Plain machines with ade-computer's tools (`/etc/ade-computer`, a monitor or a remote desktop): they stay headless.

## Notes
- Decision: no browser of our own. Agents keep the pinned Playwright MCP and Playwright's Chromium; the Chrome
  extension stays for the person's own Chrome (the owner asked for this story after that recommendation, 2026-12-05).
- Decision: the story lives in `docs/stories/`, like V3 and U8 (owner, 2026-12-05).
- Decisions from the first review (owner, 2026-12-05, "yes please" to its recommendations): the marker is
  `/etc/ade-computer-image`; the switch is `on|off`, hub policy, off when unset, and on in new hubs only; `login` on an
  ADE Computer always uses the desktop; `--no-sandbox` only where Chromium cannot sandbox; the hub rule never to sign
  in in an agent's window; the focus risk named now and fixed in ade-computer later. The coordinator corrected the
  third: the switch moved from `hub.conf.defaults` to `bin/init`, since `bin/update` adds every new key there to
  existing hubs.
- Decisions from the second review (owner, 2026-12-05, "Yes both": all 15 findings and the 6 prose fixes): the switch
  is read in a fresh Bash, not through lib.sh's restore; `1` and `0` count as `on` and `off` (the hub's convention,
  as `HUB_BROWSER_PROFILE_*=1`), and other values are still refused; `login`'s window is marked; `login` checks that
  its own Chromium holds the profile's lock, and fails when Chromium stops within 5 s; `ade_desktop` asks the display
  with `xdpyinfo` (the image's x11-utils; its health check does the same, ade-computer `image/health.sh:7`) and takes
  `unix:N`; the contract says to run `login` in a terminal on the desktop and to stop the agents before taking over
  or signing in, and the hub rules say the agent waits.
- Fix round after the build review (owner, 2026-12-06): F1–F5 applied; F6 left as is (over-warning is safe).
- 2026-12-06: the owner chose Option A from the fix-round check (R1, N1).
- Assumption: Chromium's `--window-name` titles the window and `--class` sets its class (the outside check sees the
  title).
- Assumption: the profile's `SingletonLock` names the pid `login` started (`browser_chromium` is Playwright's `chrome`
  binary itself, not a wrapper that forks it); the outside check's sign-in shows it.
- Assumption: only a local display that answers (`:N`, `:N.S`, `unix:N`) counts; a forwarded one never does.
- Spike (2026-12-05): an ephemeral computer from `ade-computer:dev` (0.1.0, arm64, on a Mac), `DISPLAY=:1`, the
  image's `playwright-mcp` 0.0.84 with `--browser chromium --isolated` and no `--headless`. It opened example.com in
  740 to 1387 ms and news.ycombinator.com in 878 to 1008 ms; Chromium showed as a window ("Hacker News - Google Chrome
  for Testing") on the XFCE desktop; no Chromium process had `--headless`. In that computer, `127.0.0.1:6080` was
  taken (the desktop's noVNC) and no `sshd` was installed.
- Spike, `login`'s launch (2026-12-05): the image's Chromium, started by hand as `login` would start it
  (`--user-data-dir`, `--disk-cache-dir`, `--no-first-run`, `--no-default-browser-check`, `--new-window <url>`), as
  `ade` with only `DISPLAY=:1`, stayed up: its sandbox on (no `--no-sandbox`), no `XAUTHORITY`. It logged only D-Bus
  warnings. That was on a Mac; on a Linux host Docker's default seccomp blocks the user namespace the sandbox needs
  (ade-computer `image/chromium.sh:8-9`), hence AC9 and the outside check's Linux host.
- V5 (draft) calls `bin/browser` "server only", but an ADE Computer is a Linux machine too: whichever story lands
  second says "a Linux machine (a server or an ADE Computer)".
