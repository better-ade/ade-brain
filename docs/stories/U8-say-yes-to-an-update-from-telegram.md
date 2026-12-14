# U8: say yes to a hub update from Telegram

Status: **Approved (owner, 2026-12-06: "Approve U8")**. Proposed 2026-12-05. From the owner's "fix it" (2026-12-05), after an
update stopped at `Apply ade-brain 1.2.0? [y/N]` in a terminal. Standing rule (owner, 2026-11-23): a user controls
everything through Telegram, so every terminal-only prompt is removed or relayed.

Risk: **high**. It adds a second way to approve changes to hooks and permission rules. Review: thorough plus one
adversarial pass. Verification: `bash tests/run.sh` (docs/architecture.md). Outside check: the reviewer's full run,
then the owner's phone drill (the ask arrives, `1 <ref>`, the Allow, the "applied" note).

## Why
Some releases need a yes: hook or permission-rule changes, `templates/folder-settings.json`, a persona's front matter,
`.githooks/`, `templates/owned-paths`, or a major release. For these the nightly run only tells Telegram "run
bin/update in a terminal" (ADR 0008 item 7). The owner cannot answer from the phone.

## How it works
1. `bin/update --nightly` (run by `bin/sync --auto`) meets a release that needs a yes. Unless it is a clash, and only
   when the chat is locked to the owner (`bin/chat status` says `locked to you`), it sends one `bin/chat ask` per
   plan, holding the reasons, the settings lines and the file counts. It records the ask's ref, the release commit and
   a hash of the plan in `$(state_dir)/update/ask`. Exit 3, nothing changed (as today).
2. The owner replies `1 <ref>`. The orchestrator records the reply with `bin/chat answer --sender <id>`, which counts
   only after the owner's Allow on the permission prompt. This step is today's ask path, unchanged.
3. The next `bin/sync --auto` (usually within 30 minutes; if that run stops before it decides, for example the fetch
   fails, the next day's run) sees the answer and runs `bin/update --nightly` once more. A yes for
   the same release commit and plan applies exactly as a terminal yes does: the plan is re-run and compared, then the
   release's full suite and `bin/doctor` run, then commit, push and the "applied" note. A red check changes nothing
   and is told once.
4. A no changes nothing. It is told once, and that plan is not asked again; `bin/update` in a terminal still applies
   it. A newer release or a changed plan voids the answer: it applies nothing, and a new ask goes out.
5. These cases still need a terminal: a clash, a chat that is not locked to the owner (or not paired), a failed
   `bin/chat ask`, or a question over 3400 characters.

**Threat model**
- **Who says yes:** the paired, locked owner, through the existing ask path. The ask goes out only when the chat is
  locked to the owner. The Allow on `bin/chat answer` stops an agent from answering for them. There is no
  environment override for the chat: both scripts call `$H/bin/chat` itself.
- **What the yes covers:** the release commit and the plan (`plan.tsv`, the settings lines and the yes reasons, hashed
  with `git hash-object`). Nothing else is applied with it.
- **Where it applies:** in the scheduled job, never in an agent session. `bin/update` still refuses there (ADR 0008
  item 7).
- **No secret in the chat:** the question holds paths and rule names. `bin/chat ask` refuses text that looks like a
  secret, and then the terminal path is the only one.
- **Known limit, not closed here:** an agent that runs as the owner's user can write an ask's answer file directly
  instead of going through the Allow. The same holds for every `bin/chat ask` today.

## The change

### 1. `bin/update`: ask on Telegram, apply an answered yes
`bin/update:173-176`
```bash
why() { local IFS=,; echo "${WHY[*]}" | sed 's/,/, /g'; }
if [ "$MODE" = nightly ]; then
  summary | sed 's/^/  /' | while IFS= read -r l; do say "$l"; done
  [ "${#WHY[@]}" = 0 ] || { tell wait "ade-brain $NEW waits for your yes ($(why)): run bin/update in a terminal"; say "waits for a yes: $(why)"; exit 3; }
```
```diff
 why() { local IFS=,; echo "${WHY[*]}" | sed 's/,/, /g'; }
+# story U8: the owner's yes from Telegram. One bin/chat ask per plan; $SD/ask keeps "<ref> <release commit> <hash of
+# the plan, the settings lines and the yes reasons>". bin/chat answer records the reply behind the owner's Allow.
+# 0: the owner said yes to this exact plan. 1: asked, waiting, said no, a clash or no locked chat (each told once).
+ask_owner() { local CHAT="$H/bin/chat" key ref k q
+  key="$NC $(cat "$P" "$TMP/p/settings.txt" "$TMP/p/yes" 2>/dev/null | git hash-object --stdin)"
+  { read -r ref k < "$SD/ask"; } 2>/dev/null
+  if [[ "${ref:-}" =~ ^[a-z]{5}$ ]] && [ "${k:-}" = "$key" ]; then
+    case "$("$CHAT" asked "$ref" 2>/dev/null)" in
+      approved) YES=" (your yes on Telegram, $ref)"; say "applying: your yes on Telegram ($ref)"; return 0 ;;
+      denied) tell no "ade-brain $NEW: you said no on Telegram ($ref); nothing changed. bin/update in a terminal applies it"; return 1 ;;
+      pending) say "waits for your yes on Telegram ($ref)"; return 1 ;;
+    esac   # unknown: the ask is gone, so ask again
+  fi
+  q="$(echo "ade-brain $NEW needs your yes: $(why)."
+    [ ! -s "$TMP/p/settings.txt" ] || awk -F'\t' '{print $1 ": " $2 " " $3 " " $4}' "$TMP/p/settings.txt"
+    echo "Files: $(rows A | grep -c .) added, $(rows M | grep -c .) changed, $(rows D | grep -c .) removed (bin/update in a terminal lists them)."
+    echo "A yes applies it at the next sync, within 30 minutes, after the release's full tests; red changes nothing.")"
+  # only a chat locked to the owner is asked (the first channel, the one bin/chat ask sends to; an unpaired hub never
+  # reaches the bot token)
+  if ! grep -q '^C' "$P" && [ "${#q}" -le 3400 ] && "$CHAT" status 2>/dev/null | sed -n 2p | grep -q ', locked to you$' &&
+     ref="$(printf '%s\n' "$q" | "$CHAT" ask 2>/dev/null)" &&
+     [[ "$ref" =~ ^[a-z]{5}$ ]] && mkdir -p "$SD" && echo "$ref $key" > "$SD/ask"; then
+    "$H/bin/journal" hub "ade-brain $NEW waits for your yes ($(why)): asked on Telegram ($ref)" >/dev/null 2>&1
+    say "asked on Telegram ($ref): $(why)"; return 1
+  fi
+  tell wait "ade-brain $NEW waits for your yes ($(why)): run bin/update in a terminal"; say "waits for a yes: $(why)"; return 1; }
 if [ "$MODE" = nightly ]; then
   summary | sed 's/^/  /' | while IFS= read -r l; do say "$l"; done
-  [ "${#WHY[@]}" = 0 ] || { tell wait "ade-brain $NEW waits for your yes ($(why)): run bin/update in a terminal"; say "waits for a yes: $(why)"; exit 3; }
+  [ "${#WHY[@]}" = 0 ] || ask_owner || exit 3
```

`bin/update:251` (the red check)
```bash
  [ "$MODE" = nightly ] && { tell wait "ade-brain $NEW waits for your yes (a red check: ${FAILED%%:*}): run bin/update in a terminal"; exit 3; }
```
```diff
+  [ "$MODE" = nightly ] && [ -n "${YES:-}" ] && { tell red "ade-brain $NEW: your yes on Telegram met a red check (${FAILED%%:*}); nothing changed"; exit 3; }
   [ "$MODE" = nightly ] && { tell wait "ade-brain $NEW waits for your yes (a red check: ${FAILED%%:*}): run bin/update in a terminal"; exit 3; }
```

`bin/update:288` (the applied note)
```bash
  NEW_DONE="template update: ade-brain $CUR -> $NEW applied${HL:+ ($HL)}; checks green ($(git log -1 --pretty=%h))$PUSHED"
```
```diff
-  NEW_DONE="template update: ade-brain $CUR -> $NEW applied${HL:+ ($HL)}; checks green ($(git log -1 --pretty=%h))$PUSHED"
+  NEW_DONE="template update: ade-brain $CUR -> $NEW applied${YES:-}${HL:+ ($HL)}; checks green ($(git log -1 --pretty=%h))$PUSHED"
+  rm -f "$SD/ask"
```

`bin/update:8-11` (the header)
```bash
#   --nightly  unattended (bin/sync --auto runs it once a day): HUB_UPDATE=auto applies a release that needs no yes,
#              ask only tells, off does nothing; it never applies a clash, a red gate, a settings, folder-settings,
#              persona front-matter, .githooks/ or templates/owned-paths change, or a major release: those are told
#              once and wait for bin/update.
```
```diff
-#              once and wait for bin/update.
+#              once and wait for bin/update, or (not a clash) for the owner's yes to its bin/chat ask, which the
+#              next bin/sync --auto applies with the same gate (story U8).
```

### 2. `bin/sync`: run once more when the owner has answered
`bin/sync:40-42`
```bash
if [ "$MODE" = "--auto" ] && [ -x "$H/bin/update" ] && ! in_agent_session; then
  ND="$(state_dir)/update"; day="$(date +%Y-%m-%d)"; mkdir -p "$ND" 2>/dev/null
  if [ "$(cat "$ND/nightly" 2>/dev/null)" != "$day" ] && echo "$day" > "$ND/nightly"; then
```
```diff
 if [ "$MODE" = "--auto" ] && [ -x "$H/bin/update" ] && ! in_agent_session; then
   ND="$(state_dir)/update"; day="$(date +%Y-%m-%d)"; mkdir -p "$ND" 2>/dev/null
-  if [ "$(cat "$ND/nightly" 2>/dev/null)" != "$day" ] && echo "$day" > "$ND/nightly"; then
+  # story U8: an update ask the owner has answered runs once more, now (a yes applies, a no is told)
+  run=""; ask_ref="$(cut -d' ' -f1 "$ND/ask" 2>/dev/null)"
+  if [[ "$ask_ref" =~ ^[a-z]{5}$ ]] && [ "$(cat "$ND/ran-ask" 2>/dev/null)" != "$ask_ref" ]; then
+    case "$("$H/bin/chat" asked "$ask_ref" 2>/dev/null)" in approved|denied) run=1; echo "$ask_ref" > "$ND/ran-ask" ;; esac
+  fi
+  [ "$(cat "$ND/nightly" 2>/dev/null)" != "$day" ] && echo "$day" > "$ND/nightly" && run=1
+  if [ -n "$run" ]; then
```

### 3. The contract, `.ade/context/template-updates.md`
`:29-31`, before:
> - State (`$(state_dir)/update/`): `latest` (`<UTC date> <version>`, the notice's daily cache), `told.hook`,
>   `told.briefing` (the date told), `told.ask`, `told.wait` (the release told), `nightly` (the local date
>   `bin/sync --auto` last ran `--nightly`).

After:
> - State (`$(state_dir)/update/`): `latest` (`<UTC date> <version>`, the notice's daily cache), `told.hook`,
>   `told.briefing` (the date told), `told.ask`, `told.wait`, `told.no`, `told.red` (the release told), `nightly` (the
>   local date `bin/sync --auto` last ran `--nightly`), `ask` (`<ref> <release commit> <plan hash>`, story U8),
>   `ran-ask` (the answered ref `bin/sync --auto` last ran for).

`:52-53`, before:
> `templates/owned-paths`, a major release. A new `hub.conf` key alone needs none. `--nightly` tells once (journal +
> `bin/notify main`) and exits 3.

After:
> `templates/owned-paths`, a major release. A new `hub.conf` key alone needs none. `--nightly` exits 3. With the chat locked
> to the owner and no clash it asks once per plan (`bin/chat ask`, story U8: the reasons, the settings lines, the file counts;
> at most 3400 characters). The owner's `1 <ref>` counts after their Allow on `bin/chat answer`. The next
> `bin/sync --auto` runs `--nightly` again, which applies that release commit and plan only, through the full gate.
> A no, or a red check after a yes, is told once. Otherwise (a clash, no chat locked to the owner, a longer question) it tells once
> (journal + `bin/notify main`) to run `bin/update` in a terminal.

`:94`, before:
> journal line says `not pushed yet (...)`), journals `template update: ade-brain A -> B applied ...` and notifies main.

After:
> journal line says `not pushed yet (...)`), journals `template update: ade-brain A -> B applied ...` (with `(your
> yes on Telegram, <ref>)` when an ask was answered) and notifies main.

### 4. ADR 0008 item 7 (the architect amends it in this build)
`.ade/context/decisions/0008-hub-template-updates.md:45-46`, before:
> announced and wait for `bin/update` in a terminal. `in_agent_session` (bin/lib.sh) refuses `bin/update` in an
> agent session; a scheduled job may run only `bin/update --nightly`, which applies only what this rule allows.

After:
> announced and wait for `bin/update` in a terminal, or, except a conflict or a red gate, for the owner's yes to the
> update's `bin/chat ask` on a chat locked to the owner (story U8). That yes counts only after the owner's Allow on
> `bin/chat answer`, and covers only the release commit and plan asked about; the next `bin/sync --auto` applies it
> through the same gate. `in_agent_session` (bin/lib.sh) refuses `bin/update` in an agent session; a scheduled job may
> run only `bin/update --nightly`, which applies only what this rule allows.

## Acceptance criteria (`tests/test_update.sh`)
The hub's chat is locked to the owner through its access file, and messages go to the suite's fake channel
(`AGENT_CHAT_SEND`, as in `tests/test_chat.sh`). The test answers an ask by writing `chat/asks/<ref>.answer`
(`approved <ts>` or `denied <ts>`), the file `bin/chat answer` writes. No test reads a real bot token or keychain.
1. **upd_ask_sent**: the hooks release, nightly. Exit 3, nothing changed, and exactly one ask, holding "needs your yes:
   a change to hooks or permission rules", the settings line and "Files: 2 added". The journal says "asked on
   Telegram". A second nightly run sends no second ask.
2. **upd_ask_yes**: the ask is answered approved. `bin/sync --auto` the same day applies the release: `bin/hello` is
   there, the full suite ran, the commit is pushed, the journal says "applied (your yes on Telegram, <ref>)" and
   `ask` is gone. A further sync runs no update.
3. **upd_ask_no**: the ask is answered denied. The sync's extra run changes nothing, "you said no" is told once, and no
   new ask goes out.
4. **upd_ask_bound**: the ask is answered approved, then the release tag moves to a commit with one more change. Nothing
   is applied, and one new ask goes out for the new plan.
5. **upd_ask_red**: a new fixture, the hooks release plus a failing test. Its ask is answered approved. Nothing
   changed, and "met a red check" is told once.
6. **upd_ask_terminal_only**: a clash, a chat paired but not locked, a fake channel that fails, and a question over
   3400 characters. Each records no ask and is told "run bin/update in a terminal", as today. The existing `upd_auto`
   loop (no chat paired) passes unchanged, and a `bin/secret` stub in those hubs records no call.
7. **upd_ask_agent**: with an approved ask recorded, `bin/update` and `bin/update --nightly` in an agent session are
   still refused (exit 2), and nothing changed.
8. **upd_ask_suites**: `tests/test_update.sh` and `tests/test_sync.sh` pass.

## Out of scope
- `HUB_UPDATE=ask`, which asks for every release, still only tells. A follow-up can reuse this ask.
- Starting the sync as soon as the answer is recorded. The wait is up to 30 minutes.
- ade-cli's `ade update` on a hub that has no `bin/update` yet. That code lives in a separate repo.
- Withdrawing an ask a newer plan replaced. It stays listed, and answering it applies nothing.
- The known limit in the threat model.
