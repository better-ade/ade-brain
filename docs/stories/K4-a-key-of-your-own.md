# K4: a key of your own (`bin/keys set fishaudio`)

Status: **Approved (2026-12-06)** by the owner: "there should be awayt to set custom named keys", then, shown the
change below, "ok add fishaudio on keys and others".

Risk: **high** (secrets). Review: the build's thorough review plus one adversarial pass, on the stronger model; at
most one fix round. Verification: `bash tests/run.sh` (docs/architecture.md), run by the reviewer.

## Why
`bin/keys set` takes only the AI tools it lists (anthropic, deepseek, kimi, qwen, gemini, telegram). A key for anything
else (Fish Audio, ElevenLabs, ...) had to go through `bin/secret --set`, and `bin/keys` never showed it.

Default (coordinator): Fish Audio is a key of your own named `fishaudio`, not a new tool. A tool line says
"missing" in every hub and "ready for bin/agent", which is wrong for a service no engine uses.

## The change
### 1. `bin/keys set <name>` and `bin/keys forget <name>` take a name of your own
`bin/keys:27-28`
```
# an unknown name is not repeated: it may be a key typed in the wrong place
tool_name() { case " $(key_tools) " in *" $1 "*) key_secret "$1" ;; *) echo "keys: unknown tool" >&2; bad ;; esac; }
```
`bin/keys:382-389`
```
  set) [ $# -eq 2 ] || bad; s="$(tool_name "$2")" || exit 2; keychain
    [ "$2" != anthropic ] || echo "keys: the Anthropic key is used by bin/agent --live-test; role runs use it only with HUB_AGENT_ANTHROPIC_KEY=1 in hub.conf (else the Claude login)" >&2
    # exec, so a signal reaches the store itself; bin/secret reads the value (never this script) and prints the note only
    # once the key is stored and read back. A failed, refused or cancelled store says nothing of the kind (story K1)
    exec "$H/bin/secret" --set "$s" --note "keys: $2 stored in $(secret_store_label); agents never see it. Share it sealed: bin/keys share <github-user> $2" ;;
  forget) [ $# -eq 2 ] || bad; s="$(tool_name "$2")" || exit 2; keychain
    "$H/bin/secret" --has "$s" || { echo "keys: no key stored for $2" >&2; exit 1; }
    exec "$H/bin/secret" --forget "$s" ;;
```
```diff
 # an unknown name is not repeated: it may be a key typed in the wrong place
-tool_name() { case " $(key_tools) " in *" $1 "*) key_secret "$1" ;; *) echo "keys: unknown tool" >&2; bad ;; esac; }
+# key_ref <tool|name>: a tool's secret name, or the name itself for a key of your own (other_name_ok, story K4)
+key_ref() { case " $(key_tools) " in *" $1 "*) key_secret "$1" ;; *) other_name_ok "$1" && echo "$1" && return 0
+  echo "keys: not a tool, and not a name for a key of your own (2 to 24 characters: a-z, 0-9 and -, a letter first, at most 4 digits)" >&2; bad ;; esac; }
 ...
-  set) [ $# -eq 2 ] || bad; s="$(tool_name "$2")" || exit 2; keychain
+  set) [ $# -eq 2 ] || bad; s="$(key_ref "$2")" || exit 2; keychain
 ...
-    exec "$H/bin/secret" --set "$s" --note "keys: $2 stored in $(secret_store_label); agents never see it. Share it sealed: bin/keys share <github-user> $2" ;;
+    note="keys: $2 stored in $(secret_store_label); agents never see it. Share it sealed: bin/keys share <github-user> $2"
+    is_tool "$2" || note="$note. A script reads it at run time: \$(bin/secret $2)"
+    exec "$H/bin/secret" --set "$s" --note "$note" ;;
-  forget) [ $# -eq 2 ] || bad; s="$(tool_name "$2")" || exit 2; keychain
+  forget) [ $# -eq 2 ] || bad; s="$(key_ref "$2")" || exit 2; keychain
```
`other_name_ok` (in `bin/keys` or `bin/lib.sh`): `^[a-z][a-z0-9-]{1,23}$`, at most 4 digits, not any tool's secret
name (`key_secret` of each `key_tools` entry), and `bin/paste-guard --scan` exits 0 on it (10, or anything else,
refuses). The refusal never repeats the name: it may be the key itself.

### 2. The list shows keys of your own, names only
`bin/keys:372-381`: after the tools' loop, one line per stored key of your own, the same shape as a tool's line:
```diff
-    done ;;
+    done
+    for n in $(other_names); do printf '%-10s %-8s %s\n' "$n" stored "$n"; echo "  your own key: bin/secret $n reads it"; done ;;
```
`other_names`: `secret_names` that pass `other_name_ok` (so no tool secret, no `ssh.<name>`, nothing key-shaped).
~~`ade keys` matches `^<tool> +stored` for the tools it asks about, so these lines change nothing there.~~ Wrong (review
F1): ade-cli reads `<name> stored` as a provider's key (`ade:1450`, `ade:1552`) and still asks for `glm` and `muse`. So
those two names are refused for a key of your own (section 4, amended).

### 3. Usage and docs
- `bin/keys` USAGE: `set <tool|name>`, `forget <tool|name>`.
- `README.md:279-280`: one more line, `bin/keys set fishaudio   # a key of your own: any name, read with bin/secret fishaudio`.
- `.ade/context/hub-interface.md`, "`bin/keys`": the name rule and the list line (a shared contract).

### 4. One existing check changes
`tests/test_keys.sh:139-145` (`glm_muse_gone`) asserts `bin/keys set glm` exits 2. **Amended (review F1, owner
2026-12-06: "k4 a"):** `glm` and `muse` stay refused, because ade-cli still reads them as provider keys. The check keeps
"no tool line, no `key_secret`" and keeps the exit-2 assertion, now from the name rule.
`tests/test_keys.sh:28` (a key typed as the tool is refused, exit 2, never repeated) stays as it is.

## Acceptance criteria (`tests/test_keys.sh`)
1. **other_key_set**: `bin/keys set fishaudio` stores the value under `fishaudio`; `bin/secret fishaudio` reads it
   back; the output names `bin/secret fishaudio` and never holds the value.
2. **other_key_listed**: `bin/keys` (the file store) prints `fishaudio   stored   fishaudio`, never the value, and
   no tool secret (`kimi-api-key`) or `ssh.<name>` line.
3. **other_key_forget**: `bin/keys forget fishaudio` removes it; a second forget exits 1.
4. **other_key_name_refused**: an uppercase name, 25 characters, a 32-character hex string, a name with 5 digits,
   `ssh.web`, `kimi-api-key` and a key shape (`sk-ant-...`) each exit 2, store nothing, and are not repeated in the
   output.
5. **other_key_scan_unsure**: when `bin/paste-guard --scan` cannot tell (no usable python3), the name is refused.
6. **glm_muse_gone** (as amended in 4): still no `glm` or `muse` tool line or key name, and `bin/keys set glm` and
   `bin/keys set muse` each exit 2.

## Fix round (review of b15cafb, 2026-12-06; the owner chose F1 (a): "k4 a")
- **F1 (a):** `other_name_ok` also refuses `glm` and `muse` (`bin/keys:34`). `.ade/context/hub-interface.md` says so.
- **F2:** `secret_names`' Keychain branch (`bin/lib.sh:821`) reads each `security dump-keychain` item whole: an item's
  `acct` comes before its `svce`, so the old awk printed the next item's account. A test feeds a dump in Apple's order
  through `stub_security` (`SECURITY_DUMP`). This touches `bin/secret --list`, out of scope above, because the list
  depends on it.
- **F3:** `.ade/context/providers.md:78-79` names `<tool|name>` and the name rule.
- **F4:** the name rule spells out a-z and 0-9, so a UTF-8 locale on Linux cannot widen it; a test under `en_US.UTF-8`.
- **F5:** `.ade/context/paste-guard.md:22` and `bin/paste-guard:11` name `bin/keys` as a `--scan` caller.
- **F6:** `templates/hub/README.md:43` says `bin/keys set <tool|name>`.

## Out of scope
- Wiring `fishaudio` into any tool; this stores and lists it only.
- `bin/keys share` (it already takes any stored name) and `bin/secret`.
- ade-cli: `ade keys set <name>` passes through to `bin/keys` unchanged; its help text says `<tool>` (a later ade-cli
  change).

## Verification
Reviewer (ade-reviewer subagent), 2026-12-06, on ad5fc82 (branch k4-other-keys, worktree clean before and after), risk
high. The build's thorough review and the one adversarial pass (F1 to F6) were on b15cafb; this is the gate after the
one fix round.
- `bash tests/run.sh`, with nothing else running: EXIT=0, 64 ok, 0 FAIL, 2466 s; tail: `ok test_update.sh`,
  `ok test_work.sh`, `ok e2e_adopt.sh`, `ok e2e_keys_link.sh`, `ok e2e_keys.sh`, `ok e2e_share.sh`.
- Each AC has a named test in tests/test_keys.sh: other_key_set, other_key_listed, other_key_forget,
  other_key_name_refused, other_key_scan_unsure, glm_muse_gone.
- Fix round, each test run against the unfixed code on a scratch copy:
  - F1 (a): without `glm muse` in other_name_ok, glm_muse_gone fails (`bin/keys set glm is refused: got [0] want [2]`).
    ade-cli's `key_stored` and `keys_list` match `$1 == <provider> && $2 == "stored"` over `KEY_PROVIDERS`
    (anthropic deepseek glm muse gemini); every one is now refused as a name.
  - F2: with 65b575f's bin/lib.sh, other_key_keychain_listed fails (lists alice and bob-work). The new awk gives
    `fishaudio kimi-api-key` on the fixture with macOS awk, gawk and mawk.
  - F4: other_key_name_ascii passes with the old `[a-z]` regex on macOS. On Ubuntu 24.04 (glibc 2.39, bash 5.2,
    `en_US.utf8` in `locale -a`) it fails with the old regex (`a name with é is refused under en_US.UTF-8: got [0]
    want [2]`) and passes with the fix. Where en_US.UTF-8 is missing it prints a skip line and still ends `ok`.
  - F3, F5, F6: the docs say what the fix round lists.
- A guard outside this story changed: tests/test_providers.sh glm_muse_gone (story SP2) now allows the three K4 lines
  (two in bin/keys, one in .ade/context/hub-interface.md), matched whole with `grep -vxF`. Each mutation fails it: a
  glm function in bin/lib.sh, a glm row in providers.md, an edited bin/keys line, an allowed line copied to
  bin/lib.sh, a new bin file naming GLM and z.ai, an edited hub-interface.md line. An exact copy of an allowed line in
  the same file still passes (the list matches content, not count).
- Secrets: gitleaks on the two commits, no leaks; tests/fixtures/keychain-dump.txt is synthetic (no data section,
  made-up accounts). Every test stubs `security`; the reviewer made no real `security` call. The value moves only on
  stdin into `bin/secret --set`; the list and the refusals print names only.
- Not covered by a test (minor, not blocking): the awk's `genp` check and its exact service match (each survives a
  mutation on the fixture); a secret stored straight as `glm` or `muse` staying off the list (it shares other_name_ok
  with `set`).
- Scope: 13 files, all in this story and its fix round, plus the SP2 guard above.
- Result: Done.
