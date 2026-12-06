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
`ade keys` matches `^<tool> +stored` for the tools it asks about, so these lines change nothing there.

### 3. Usage and docs
- `bin/keys` USAGE: `set <tool|name>`, `forget <tool|name>`.
- `README.md:279-280`: one more line, `bin/keys set fishaudio   # a key of your own: any name, read with bin/secret fishaudio`.
- `.ade/context/hub-interface.md`, "`bin/keys`": the name rule and the list line (a shared contract).

### 4. One existing check changes
`tests/test_keys.sh:139-145` (`glm_muse_gone`) asserts `bin/keys set glm` exits 2. `glm` and `muse` are now valid
names for a key of your own, so the check keeps "no tool line, no `key_secret`" and drops the exit-2 assertion.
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
6. **glm_muse_gone** (changed as in 4): still no `glm` or `muse` tool line or key name.

## Out of scope
- Wiring `fishaudio` into any tool; this stores and lists it only.
- `bin/keys share` (it already takes any stored name) and `bin/secret`.
- ade-cli: `ade keys set <name>` passes through to `bin/keys` unchanged; its help text says `<tool>` (a later ade-cli
  change).
