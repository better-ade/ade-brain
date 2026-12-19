# SP5: OpenRouter and Ollama as providers behind Claude Code

Status: **Approved by the owner as written, 2026-12-14** ("yes please", to building SP4 and then this story ahead of the
rest of proactive mode). The open questions keep their defaults. Risk: **high** (keys; a new vendor receives the hub's code; a model id
reaches the settings file). After: SP4 (same table; SP4 adds `glm` and `minimax` first).
Owner's words (2026-12-09): "provider agnostic but primarily claude"; from the picker, "pick A": two more rows in the
table deepseek uses, no new service.
Earlier record: SP, SP2, SP4, ADR 0002 ("A future provider gets its own owner decision before it ships"),
`.ade/context/providers.md`, `.ade/context/engines.md`.
Verification command: `bash tests/run.sh`.

## Goal
Add two rows, used like `deepseek`: `openrouter` (one key, many vendors' models) and `ollama` (a model on this machine).
The owner picks the model in `hub.conf`; the rows carry no model ids.

What stays: Claude is the default, and the hub-root orchestrator stays on Anthropic (ADR 0002). The new rows serve focus
sessions (`bin/work --provider`) and agents (`bin/agent`, roles) pointed at them. Both ship **off** (no go line until a
live run) and **owner-only** by default.

## What the vendors document (read 2026-12-09; the builder re-reads)

| | OpenRouter | Ollama |
|---|---|---|
| Base URL | `https://openrouter.ai/api`, no `/v1`: Claude Code adds `/v1/messages`; `/api/v1` gives a 404 ([guide](https://openrouter.ai/docs/guides/guides/claude-code-integration)) | `http://127.0.0.1:11434`, 0.14 and later speak the Messages API ([doc](https://docs.ollama.com/api/anthropic-compatibility)) |
| Key | `openrouter-api-key` through `apiKeyHelper`, sent as Bearer | none |
| Models | `vendor/model`, optional `:tag` | `name`, optional `:tag` |
| Data | every prompt goes to OpenRouter, then to the model's vendor | stays on this machine |

Bearer: `.ade/context/engines.md:65-66` records that `apiKeyHelper` sends both `Authorization: Bearer <key>` and
`x-api-key: <key>`. OpenRouter takes Bearer, so nothing contradicts the brief. Whether it rejects the extra
`x-api-key` is not recorded (see Open questions).

## Acceptance criteria
1. `sp5_rows` (tests/test_providers.sh): `providers` lists `openrouter` and `ollama`.
   - Each has `label`, `owner_only` 1, `terms`, `any_model`, and no go line.
   - openrouter: `base_url` `https://openrouter.ai/api`, secret `openrouter-api-key`.
   - ollama: `base_url` `http://127.0.0.1:11434`, no `secret`, a `key_fixed`.
   - Both URLs appear only in `bin/lib.sh`, once each. `HUB_OLLAMA_BASE_URL` and `HUB_OPENROUTER_BASE_URL`, from
     `hub.conf` or the environment, change nothing.
2. `any_model_pattern` (tests/test_providers.sh): `provider_model_ok` accepts `vendor/model[:tag]` for openrouter and
   `name[:tag]` for ollama, and refuses everything else.
   - Refused: empty, a missing part, a space, newline, CR, `=`, quote, backtick, `$`, `;`, `\`, `#`, `..`, and more than
     100 characters.
   - A newline-bearing id from `hub.conf` makes `bin/work` exit 2.
   - `provider_settings_write` called directly with one returns 2 and writes no file.
3. `openrouter_dry_run` (tests/test_providers.sh): with `HUB_OPENROUTER_MODEL` set, `bin/work --provider openrouter --dry-run`
   sets exactly the provider's variables.
   - The main, opus, sonnet, haiku and fable slots are all that id; the small slot is `HUB_OPENROUTER_SMALL_MODEL`, else
     the main id.
   - The key comes only through `apiKeyHelper`; no `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_API_KEY` or custom header is set.
   - A dry run reads no key; a real launch reads it once and it is in no file, argv or environment.
4. `ollama_fixed_key` (tests/test_providers.sh): with no key stored anywhere, a launch passes `provider_key_ok`.
   - `apiKeyHelper` is `echo ollama`.
   - The run calls neither `bin/secret` nor `security`.
   - No Anthropic credential is in the settings.
5. `model_unset_refused` (tests/test_providers.sh): with `HUB_OPENROUTER_MODEL` (or `HUB_OLLAMA_MODEL`) unset, `bin/work`,
   `bin/agent` and `candidate_refusal` refuse with one line naming that key. `HUB_*_MODEL=opus` is refused too: an alias
   is not a model id.
6. `sp5_gates` (tests/test_providers.sh): with no go line every feature exits 2 with `provider_no_go_reason`. A client hub
   (no `HUB_OWNED_BY_OWNER`) is refused with the row's `terms`. A provider not in `HUB_PROVIDERS_ALLOWED` is refused.
7. `sp5_keys_doctor` (tests/test_keys.sh, tests/test_providers.sh): `bin/keys` lists `openrouter` (stored or missing, where
   to get the key, never a value) and does not list `ollama`; `bin/keys set ollama` exits 2. `bin/doctor` shows
   openrouter's key name and state, and `OK  Ollama (local)  no key needed` when ollama is allowed.
8. `openrouter_redaction` (tests/test_agent.sh): an OpenRouter key shape (`sk-or-v1-` and 64 hex) is hidden in delegated
   output, bare and when named as a key.
9. `sp5_documented` (tests/test_providers.sh): every name `providers` prints is in the `## Ids` section of `providers.md`
   and in the README's provider section and key lists; ADR 0002 records the decision; `engines.md` records the read.

### Added 2026-12-14 by the coordinator, after the build (not part of the text the owner approved)
Why: the table above says Ollama's data "stays on this machine". An id that runs on Ollama's servers breaks that.

10. `cloud_ids_refused` (tests/test_providers.sh): for ollama, an id whose tag is `cloud` or ends in `-cloud`, in any letter
    case, is refused with one line that says why and does not repeat the id.
    - Main and small model alike: `hub.conf`, `--model`, a role, a sub-agent's model, `bin/work`, `bin/agent`, and
      `provider_settings_write` on its own (which writes no file).
    - Still accepted: "cloud" in the name part only, and a tag such as `cloudy`. OpenRouter ids are not touched.
    - The checkout may not choose one either. `checkout_subagent_model_refused`: on openrouter and ollama, a checkout whose
      `.claude/settings.json` or `settings.local.json` sets `CLAUDE_CODE_SUBAGENT_MODEL` is refused, and an inherited one is
      dropped. `checkout_agent_files_checked`: on ollama, an agent file (subfolders, and up to the repository root) that
      names such an id, or that cannot be read, is refused by name. `agent_run_on_ollama`: the same through `bin/agent`.
      The five other providers do not change.
    - Not covered, and the docs say so: `/model` typed in a session; a cloud model copied to another name (`ollama cp`); a
      skill, command, plugin agent, `fallbackModel` or `modelOverrides` in the checkout or an added repo; a file changed after
      the launch; on openrouter, an agent file that names another vendor's model.
11. `loopback_never_proxied` and `agent_run_on_ollama` (tests/test_providers.sh): a session or agent on ollama holds
    `127.0.0.1` and `localhost` in `NO_PROXY` and `no_proxy`, added to what the folder's settings or the environment had, so
    a proxy from the environment or the checkout never gets the prompt. The other rows' settings do not change.

**Second fix round.** The re-check found that Claude Code reads more folders than the hub checked. The owner approved one more
round on 2026-12-14 ("yes please"), limited to criteria 12 to 15 and their docs. All four are in tests/test_providers.sh.

12. `root_settings_checked` (every provider, deepseek included): a credential in `.claude/settings.local.json` at the
    repository root or a worktree's main checkout is refused when the session starts in a subfolder or the worktree, through
    `bin/work` and a role. The caller's `GIT_*` variables do not hide it; a `.git` link that cannot be followed is refused.
13. `main_checkout_models_checked`: on openrouter and ollama, `CLAUDE_CODE_SUBAGENT_MODEL` in those files is refused; on
    ollama, so is an agent file in the main checkout when the worktree's root has no `.claude/agents`.
14. `added_repo_agents_checked`: on ollama, an agent file in a repo the hub adds with `--add-dir` is checked like the
    checkout's own.
15. `ordinary_checkouts_allowed`: for deepseek, openrouter and ollama, a subfolder, a worktree, a folder with no `.git`, a bare
    repository's worktree and a submodule stay allowed, whatever characters the path holds.

`sp5_documented` (criterion 9) also checks that README, ADR 0002 and engines.md hold the same list of what is not seen, and
that engines.md states the two conditions for an ollama go line.

**Third round, tests and one doc line** (owner, 2026-12-14, "yes please"). No change to `bin/`. tests/test_providers.sh parses
on bash 3.2 again (macOS CI runs it there); the "not seen" list check in `sp5_documented` can fail; engines.md says when
`git worktree repair` helps and when the worktree has to be added again.

So "stays on this machine" in the table above holds for a local model, within what criteria 10, 13 and 14 cover.

## Design (the builder may change how, not what)
- `any_model` is a row field holding the id pattern, so one place decides what an id may be.
- `key_fixed` is a row field holding the word the helper prints. A row with neither `secret` nor `key_fixed` still fails
  closed.
- **Slots.** Opus, sonnet, haiku and fable all take the main model; the small model takes `HUB_*_SMALL_MODEL`, else the
  main one. Why: the owner has vouched for one id only. Guessing a second (a cheap "haiku" on another vendor) could send
  the code to a vendor the owner never chose, and a fallback to the main id never sends an Anthropic id to a vendor.
- **Id safety.** `provider_settings_write` checks every id it will write against `[][A-Za-z0-9._:/-]{1,100}`, for every
  row. It is the one place where ids meet `WORK_PENV`, which is split on newlines, and the JSON.

## Source (ade-brain main 8cab388)
Every cited file is identical on main 8cab388 (checked 2026-12-09 with `git diff main`). SP4's edits to the same lines
come first, so the builder re-checks each number after SP4.

`bin/lib.sh:125`
```bash
providers() { echo "deepseek kimi qwen"; }
```
```diff
-providers() { echo "deepseek kimi qwen"; }
+providers() { echo "deepseek kimi qwen openrouter ollama"; }   # SP4 puts glm and minimax before these
```

`bin/lib.sh:146-147`, after the last row (qwen)
```bash
    qwen:owner_only) echo 1 ;;
    qwen:terms) echo "no client has approved sending its code to Alibaba Cloud, which keeps prompts and responses up to 30 days" ;;
```
```diff
     qwen:terms) echo "no client has approved ..." ;;
+    openrouter:base_url) echo "https://openrouter.ai/api" ;;
+    openrouter:secret) echo "openrouter-api-key" ;;
+    openrouter:label) echo "OpenRouter API key" ;;
+    openrouter:model|openrouter:opus|openrouter:sonnet|openrouter:haiku) provider_conf_model openrouter main ;;
+    openrouter:small) provider_conf_model openrouter small ;;
+    openrouter:any_model) echo '^[a-z0-9][a-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*(:[A-Za-z0-9._-]+)?$' ;;
+    openrouter:owner_only) echo 1 ;;
+    openrouter:terms) echo "every prompt goes to OpenRouter and then to the chosen model's vendor, under that vendor's terms" ;;
+    ollama:base_url) echo "http://127.0.0.1:11434" ;;   # loopback only; no override, ever
+    ollama:key_fixed) echo "ollama" ;;
+    ollama:label) echo "Ollama (local)" ;;
+    ollama:model|ollama:opus|ollama:sonnet|ollama:haiku) provider_conf_model ollama main ;;
+    ollama:small) provider_conf_model ollama small ;;
+    ollama:any_model) echo '^[A-Za-z0-9][A-Za-z0-9._-]*(:[A-Za-z0-9._-]+)?$' ;;
+    ollama:owner_only) echo 1 ;;
+    ollama:terms) echo "no client has approved running its code through a local model server" ;;
```
New helper, after `provider_field` (`bin/lib.sh:153`):
```diff
+# provider_conf_model <p> <main|small>: the model the owner set in hub.conf (the small one falls back to the main); no
+# built-in id for an any_model row. Exit 1 when none is set.
+provider_conf_model() {
+  local v; if [ "$2" = small ]; then v="$(provider_small_var "$1")"; [ -z "${!v:-}" ] || { echo "${!v}"; return 0; }; fi
+  v="$(provider_model_var "$1")"; [ -n "${!v:-}" ] && echo "${!v}"
+}
```

`bin/lib.sh:167-171`
```bash
# provider_model_ok <provider> <model>: a slot alias or an id from the row
provider_model_ok() {
  case "$2" in opus|sonnet|haiku) return 0 ;; esac
  local s; for s in model opus sonnet haiku small; do [ "$(provider_field "$1" "$s")" = "$2" ] && return 0; done; return 1
}
```
```diff
 provider_model_ok() {
   case "$2" in opus|sonnet|haiku) return 0 ;; esac
+  local pat; if pat="$(provider_field "$1" any_model)"; then [ "${#2}" -le 100 ] && [[ "$2" != *..* ]] && [[ "$2" =~ $pat ]]; return; fi
   local s; for s in model opus sonnet haiku small; do [ "$(provider_field "$1" "$s")" = "$2" ] && return 0; done; return 1
 }
```
(`$` in a bash regex matches only the end of the string, so a trailing newline fails. AC2 pins it.)

`bin/lib.sh:199-203`
```bash
provider_conf_models_refusal() {
  local v; for v in "$(provider_model_var "$1")" "$(provider_small_var "$1")"; do
    [ -z "${!v:-}" ] || provider_model_ok "$1" "${!v}" || { echo "$v=${!v} in hub.conf is not a $1 model ($(provider_models "$1"))"; return 0; }
  done
}
```
```diff
 provider_conf_models_refusal() {
-  local v; for v in "$(provider_model_var "$1")" "$(provider_small_var "$1")"; do
+  local v m pat; if pat="$(provider_field "$1" any_model)"; then   # an owner-chosen id: set, and an id, never an alias
+    v="$(provider_model_var "$1")"; [ -n "${!v:-}" ] || { echo "$v is not set in hub.conf; set it to the $1 model id to use"; return 0; }
+    for v in "$v" "$(provider_small_var "$1")"; do
+      m="${!v:-}"; [ -z "$m" ] || { [ "${#m}" -le 100 ] && [[ "$m" =~ $pat ]]; } || { echo "$v in hub.conf is not a $1 model id (want $pat)"; return 0; }
+    done; return 0
+  fi
+  for v in "$(provider_model_var "$1")" "$(provider_small_var "$1")"; do
     [ -z "${!v:-}" ] || provider_model_ok "$1" "${!v}" || { ...unchanged }
   done
 }
```
(Sketch; the builder writes it clean. What matters: unset main is one line naming the key; aliases are refused.)

`bin/lib.sh:239-242`
```bash
provider_key_ok() {
  local H s v; H="$(hub_root)"; s="$(provider_field "$1" secret)"; v="$(keychain_service)"
  ( key="$(HUB="$H" AGENT_KEYCHAIN_SERVICE="$v" "$H/bin/secret" "$s" 2>/dev/null)" && [ -n "$key" ]; r=$?; unset key; exit "$r" )
}
```
```diff
 provider_key_ok() {
   local H s v; H="$(hub_root)"; s="$(provider_field "$1" secret)"; v="$(keychain_service)"
+  [ -n "$s" ] || [ -z "$(provider_field "$1" key_fixed)" ] || return 0   # a local row: the helper prints a fixed word, no store is read
   ( key=... unchanged )
 }
```

`bin/lib.sh:247-257` (`provider_settings_write`: the id check, and the helper)
```bash
provider_settings_write() {
  local H p="$3"; H="$(hub_root)"
  WORK_PENV="ANTHROPIC_BASE_URL=$(provider_field "$p" base_url)
...
CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1" WORK_SCRUB="$(provider_scrub_vars)" python3 - "$1" "$2" "HUB=$(provider_sq "$H") AGENT_KEYCHAIN_SERVICE=$(provider_sq "$(keychain_service)") $(provider_sq "$H/bin/secret") $(provider_field "$p" secret)" <<'PY'
```
```diff
 provider_settings_write() {
-  local H p="$3"; H="$(hub_root)"
+  local H p="$3" id helper k idre='^[][A-Za-z0-9._:/-]{1,100}$'; H="$(hub_root)"
+  # ids meet WORK_PENV (split on newlines) and the JSON here, so each is checked first
+  for id in "$4" "$5" "$(provider_field "$p" opus)" "$(provider_field "$p" sonnet)" "$(provider_field "$p" haiku)"; do
+    [[ "$id" =~ $idre ]] || { echo "provider_settings_write: not a safe model id for $p" >&2; return 2; }
+  done
+  if k="$(provider_field "$p" key_fixed)"; then [[ "$k" =~ ^[a-z]+$ ]] || return 2; helper="echo $k"
+  else helper="HUB=$(provider_sq "$H") AGENT_KEYCHAIN_SERVICE=$(provider_sq "$(keychain_service)") $(provider_sq "$H/bin/secret") $(provider_field "$p" secret)"; fi
   WORK_PENV="ANTHROPIC_BASE_URL=..." ... python3 - "$1" "$2" "$helper" <<'PY'
```

`bin/lib.sh:474-476` (`candidate_refusal`)
```bash
  local s; s="$(provider_field "$p" secret)"
  if [ "$mode" = read ]; then provider_key_ok "$p" || echo "no $(provider_field "$p" label) in the Keychain; store it with: bin/secret --set $s"
```
```diff
   local s; s="$(provider_field "$p" secret)"
+  [ -n "$s" ] || [ -z "$(provider_field "$p" key_fixed)" ] || return 0   # ollama: no key
   if [ "$mode" = read ]; then ...
```

`bin/lib.sh:379-381` (bin/keys reads these)
```bash
key_tools() { echo "anthropic deepseek kimi qwen gemini telegram"; }
key_secret() { case "$1" in anthropic) echo "anthropic-api-key" ;; deepseek|kimi|qwen) provider_field "$1" secret ;; ...
key_source() { case "$1" in ... qwen) echo "Alibaba Cloud Model Studio, Singapore" ;; gemini) ...
```
```diff
-key_tools() { echo "anthropic deepseek kimi qwen gemini telegram"; }
+key_tools() { echo "anthropic deepseek kimi qwen openrouter gemini telegram"; }   # SP4 adds glm minimax
-key_secret() { case "$1" in anthropic) ...; deepseek|kimi|qwen) provider_field "$1" secret ;; ...
+key_secret() { case "$1" in anthropic) ...; deepseek|kimi|qwen|openrouter) provider_field "$1" secret ;; ...
-key_source() { case "$1" in ... qwen) echo "Alibaba Cloud Model Studio, Singapore" ;; gemini) ...
+key_source() { case "$1" in ... qwen) echo "Alibaba Cloud Model Studio, Singapore" ;; openrouter) echo "openrouter.ai/keys" ;; gemini) ...
```

`bin/doctor:58-59`
```bash
  s="$(provider_field "$p" secret)" || continue; l="$(provider_field "$p" label)"
  "$H/bin/secret" --has "$s" && line OK "$l" "$s in the Keychain" || line MISSING "$l" "$s: bin/secret --set $s"
```
```diff
-  s="$(provider_field "$p" secret)" || continue; l="$(provider_field "$p" label)"
+  l="$(provider_field "$p" label)"
+  if [ -n "$(provider_field "$p" key_fixed)" ]; then line OK "$l" "no key needed"; else
+  s="$(provider_field "$p" secret)" || continue
   "$H/bin/secret" --has "$s" && line OK ... || line MISSING ...
+  fi
```
`bin/work` and `bin/agent` need no change: `bin/work:134-138` and `bin/agent:101-107` already read the slots through
`provider_field`, `provider_model_ok`, `provider_conf_models_refusal` and `provider_settings_write`. The builder confirms.

### Tests
`tests/test_providers.sh:109-116` (`provider_rows_static` must let ollama through; it demands https and a secret of every row)
```bash
    [[ "$u" == https://* ]] || fail "$p base URL is not https: $u"
    ...
    [ -n "$(provider_field "$p" secret)" ] || fail "$p has no Keychain secret name"
```
```diff
-    [[ "$u" == https://* ]] || fail "$p base URL is not https: $u"
+    [[ "$u" == https://* || "$u" == http://127.0.0.1:11434 ]] || fail "$p base URL is not https (or the loopback ollama): $u"
-    [ -n "$(provider_field "$p" secret)" ] || fail "$p has no Keychain secret name"
+    [ -n "$(provider_field "$p" secret)" ] || [ -n "$(provider_field "$p" key_fixed)" ] || fail "$p has no Keychain secret name"
```
Also `:630` (`providers` list) and `:708-710` (Ids, README names) gain `openrouter ollama` and `OpenRouter Ollama`; the SP4
version of those lines is the base.

New helpers and tests, `tests/test_providers.sh` (called from its run list):
```diff
+or_conf() { conf 'HUB_PROVIDERS_ALLOWED="anthropic openrouter ollama"' 'HUB_OWNED_BY_OWNER=1' "$@"; }
+# <provider> <cmd...>: run cmd against a hub whose lib.sh has go lines for the provider (the rows ship with none)
+with_go() {
+  local p="$1"; shift
+  sed "/^provider_feature_go() {/,/^}/ s/^  case .*in\$/&\n    $p:focus|$p:agents|$p:delegation|$p:effort) return 0 ;;/" "$S/lib.sh.orig" > bin/lib.sh
+  "$@"; local r=$?; cp "$S/lib.sh.orig" bin/lib.sh; return $r
+}
+
+sp5_rows() {   # AC1
+  . bin/lib.sh; local p
+  for p in openrouter ollama; do
+    printf '%s\n' $(providers) | grep -qx "$p" || fail "no $p row"
+    assert_eq "$(provider_field "$p" owner_only)" "1" "$p is owner-only"
+    for f in label terms any_model; do [ -n "$(provider_field "$p" $f)" ] || fail "$p has no $f"; done
+    provider_feature_go "$p" focus && fail "$p has a go line"
+  done
+  assert_eq "$(provider_field openrouter base_url)" "https://openrouter.ai/api" "openrouter URL"
+  assert_eq "$(provider_field openrouter secret)" "openrouter-api-key" "openrouter secret"
+  assert_eq "$(provider_field ollama base_url)" "http://127.0.0.1:11434" "ollama URL"
+  provider_field ollama secret >/dev/null && fail "ollama has a secret"
+  [ -n "$(provider_field ollama key_fixed)" ] || fail "ollama has no key_fixed"
+  assert_eq "$(grep -rF -- 11434 bin | grep -c .)" "1" "the ollama URL is in one place"
+  assert_eq "$(grep -rF -- openrouter.ai bin | grep -c .)" "1" "the openrouter URL is in one place"
+  or_conf 'HUB_OLLAMA_BASE_URL=https://conf.example.invalid' 'HUB_OLLAMA_MODEL=llama3.2' 'HUB_OPENROUTER_MODEL=a/b'
+  for p in ollama openrouter; do
+    m="$(dry_settings "$(HUB_OLLAMA_BASE_URL=https://env.example.invalid with_go "$p" dry --provider "$p" projects/demo)")"
+    grep -q example.invalid "$m" && fail "$p: an override reached the settings"
+  done
+}
+any_model_pattern() {   # AC2
+  . bin/lib.sh; local id
+  for id in anthropic/claude-sonnet-4.5 deepseek/deepseek-chat:free meta-llama/llama-3.3-70b-instruct:free openai/gpt-5; do
+    provider_model_ok openrouter "$id" || fail "openrouter refused $id"; done
+  for id in qwen3-coder:30b llama3.2 gpt-oss:20b; do provider_model_ok ollama "$id" || fail "ollama refused $id"; done
+  for id in "" a a/ /b a/b/c a/b: "a/b c" 'a/b=c' 'a/b"c' "a/b'c" 'a/b$x' 'a/b;x' 'a/b`x`' 'a/b\x' 'a/b#c' ../b \
+    $'a/b\nANTHROPIC_BASE_URL=http://x' $'a/b\n' $'a/b\r' "a/$(printf 'x%.0s' $(seq 101))"; do
+    provider_model_ok openrouter "$id" && fail "openrouter accepted [$id]"; done
+  for id in "" a/b "a b" 'a=b' $'a\nB=1' $'a\n' 'a:b:c' ':b' 'a;b'; do provider_model_ok ollama "$id" && fail "ollama accepted [$id]"; done
+  # the whole path: a hub.conf id with a newline never reaches a settings file
+  or_conf "HUB_OPENROUTER_MODEL=\$'a/b\\nANTHROPIC_BASE_URL=http://evil.example.invalid'"
+  local out; out=$(with_go openrouter dry --provider openrouter projects/demo 2>&1); assert_eq "$?" "2" "a newline id from hub.conf"
+  echo "$out" | grep -q evil && fail "the id reached the output: $out"
+  # and the choke point on its own
+  printf '{}' > "$S/src.json"; rm -f "$S/dst.json"
+  (provider_settings_write "$S/src.json" "$S/dst.json" openrouter $'a/b\nANTHROPIC_BASE_URL=http://evil' a/b) 2>/dev/null
+  assert_eq "$?" "2" "provider_settings_write refuses a newline id"; [ ! -e "$S/dst.json" ] || fail "a settings file was written"
+}
+openrouter_dry_run() {   # AC3
+  or_conf 'HUB_OPENROUTER_MODEL=anthropic/claude-sonnet-4.5'; : > "$SP_CALLS"
+  local out m k; out=$(with_go openrouter dry --provider openrouter projects/demo 2>&1) || fail "dry run failed: $out"
+  m="$(dry_settings "$out")"
+  assert_eq "$(jget "$m" env.ANTHROPIC_BASE_URL)" "https://openrouter.ai/api" "base URL"
+  for k in ANTHROPIC_MODEL ANTHROPIC_DEFAULT_OPUS_MODEL ANTHROPIC_DEFAULT_FABLE_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL \
+    ANTHROPIC_DEFAULT_HAIKU_MODEL ANTHROPIC_SMALL_FAST_MODEL; do assert_eq "$(jget "$m" env.$k)" "anthropic/claude-sonnet-4.5" "$k"; done
+  for k in ANTHROPIC_AUTH_TOKEN ANTHROPIC_API_KEY ANTHROPIC_CUSTOM_HEADERS; do assert_eq "$(jget "$m" env.$k)" "<absent>" "$k"; done
+  jget "$m" apiKeyHelper | grep -q "bin/secret' openrouter-api-key\$" || fail "the key comes through apiKeyHelper"
+  assert_eq "$(calls secret)" "0" "a dry run never reads the key"
+  or_conf 'HUB_OPENROUTER_MODEL=anthropic/claude-sonnet-4.5' 'HUB_OPENROUTER_SMALL_MODEL=google/gemini-2.5-flash'
+  m="$(dry_settings "$(with_go openrouter dry --provider openrouter projects/demo)")"
+  assert_eq "$(jget "$m" env.ANTHROPIC_SMALL_FAST_MODEL)" "google/gemini-2.5-flash" "the small slot"
+  assert_eq "$(jget "$m" env.ANTHROPIC_DEFAULT_HAIKU_MODEL)" "anthropic/claude-sonnet-4.5" "haiku follows the main id"
+  echo openrouter-api-key >> "$SP_STORED"; with_go openrouter launch --provider openrouter projects/demo
+  assert_eq "$rc" "0" "launch"; assert_eq "$(calls secret)" "1" "the key is read once"; echo deepseek-api-key > "$SP_STORED"
+}
+ollama_fixed_key() {   # AC4
+  or_conf 'HUB_OLLAMA_MODEL=qwen3-coder:30b'; : > "$SP_STORED"
+  local m; m="$(dry_settings "$(with_go ollama dry --provider ollama projects/demo)")"
+  assert_eq "$(jget "$m" apiKeyHelper)" "echo ollama" "a fixed word, no store"
+  assert_eq "$(jget "$m" env.ANTHROPIC_BASE_URL)" "http://127.0.0.1:11434" "loopback"
+  assert_eq "$(jget "$m" env.ANTHROPIC_MODEL)" "qwen3-coder:30b" "the chosen model"
+  for k in ANTHROPIC_AUTH_TOKEN ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN; do assert_eq "$(jget "$m" env.$k)" "<absent>" "$k"; done
+  with_go ollama launch --provider ollama projects/demo; assert_eq "$rc" "0" "launch with no key stored"; fake_ran || fail "no engine ran"
+  assert_eq "$(calls secret)" "0" "no bin/secret call"; assert_eq "$(calls security)" "0" "no Keychain call"
+  echo deepseek-api-key > "$SP_STORED"
+}
+model_unset_refused() {   # AC5
+  local p out k
+  for p in openrouter ollama; do
+    k="HUB_$(echo "$p" | tr a-z A-Z)_MODEL"; or_conf
+    out=$(with_go "$p" dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$p: no model set"
+    assert_eq "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" "1" "one line: $out"; echo "$out" | grep -qF "$k" || fail "$p: names $k: $out"
+    . bin/lib.sh; HUB_PROVIDERS_ALLOWED="anthropic $p" HUB_OWNED_BY_OWNER=1 with_go "$p" candidate_refusal "$p:opus" | grep -qF "$k" || fail "$p: candidate_refusal"
+    or_conf "$k=opus"; with_go "$p" dry --provider "$p" projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "$p: an alias is not a model id"
+  done
+}
+sp5_gates() {   # AC6
+  local p out; or_conf 'HUB_OPENROUTER_MODEL=a/b' 'HUB_OLLAMA_MODEL=m'
+  for p in openrouter ollama; do
+    out=$(dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$p: no go"; echo "$out" | grep -q "S0 item 21" || fail "$p: names S0: $out"
+    conf 'HUB_PROVIDERS_ALLOWED="anthropic openrouter ollama"' 'HUB_OPENROUTER_MODEL=a/b' 'HUB_OLLAMA_MODEL=m'   # a client hub
+    out=$(with_go "$p" dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$p: client hub"
+    echo "$out" | grep -qF "$(. bin/lib.sh; provider_field "$p" terms)" || fail "$p: refusal quotes its terms: $out"
+    conf 'HUB_PROVIDERS_ALLOWED="anthropic"' 'HUB_OWNED_BY_OWNER=1'
+    with_go "$p" dry --provider "$p" projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "$p: not allowed"; or_conf 'HUB_OPENROUTER_MODEL=a/b' 'HUB_OLLAMA_MODEL=m'
+  done
+}
```
`tests/test_keys.sh:7` and `:12` (the tools listed, and each stored under its name), plus a new test after `kimi_qwen_keys`:
```bash
for t in anthropic deepseek kimi qwen gemini; do echo "$out" | grep -qE "^$t " || fail "no $t line [$out]"; done
```
```diff
-for t in anthropic deepseek kimi qwen gemini; do echo "$out" | grep -qE "^$t " || fail "no $t line [$out]"; done
+for t in anthropic deepseek kimi qwen openrouter gemini; do echo "$out" | grep -qE "^$t " || fail "no $t line [$out]"; done
+sp5_keys() {   # AC7 (keys half; the doctor half is in test_providers.sh)
+  local out; out=$(bin/keys); echo "$out" | grep -qE "^ollama " && fail "ollama has no key line [$out]"
+  echo "$out" | grep -E "^openrouter " | grep -q "openrouter.ai/keys" || fail "openrouter says where to get the key [$out]"
+  printf '%s-or\n' "$V" | bin/keys set openrouter >o 2>e || fail "set openrouter [$(cat e)]"
+  assert_eq "$(bin/secret openrouter-api-key)" "$V-or" "stored under its name"; grep -qF -- "$V" o e && fail "set printed the key"
+  printf 'x\n' | bin/keys set ollama >/dev/null 2>&1; assert_eq "$?" "2" "ollama takes no key"
+}
```
`tests/test_providers.sh`, next to `doctor_provider_rows_name_only` (`:322-333`):
```diff
+doctor_ollama_no_key() {   # AC7, doctor half
+  or_conf 'HUB_OPENROUTER_MODEL=a/b'; : > "$SP_STORED"; cp "$S/secret.real" bin/secret
+  local out; out=$(DOCTOR_OFFLINE=1 bin/doctor); cp "$S/secret" bin/secret; echo deepseek-api-key > "$SP_STORED"
+  echo "$out" | grep -qE "^OK +Ollama \(local\) +no key needed" || fail "ollama OK row: $out"
+  echo "$out" | grep -qE "^MISSING +OpenRouter API key +openrouter-api-key" || fail "openrouter MISSING row: $out"
+}
```
`tests/test_agent.sh`, after `kimi_qwen_redaction` (`:12-29`; the hex helper is at `:8` area):
```diff
+openrouter_redaction() {   # AC8
+  local O out; O="sk-or-v1-$(hex 32)"
+  out="$(printf 'it said %s\nAuthorization: Bearer %s\nOPENROUTER_API_KEY=%s\n' "$O" "$O" "$O" | redact)"
+  printf '%s' "$out" | grep -qF -- "$O" && fail "an OpenRouter key is shown: [$out]"
+  printf '%s' "$out" | grep -qF -- "${O#sk-or-v1-}" && fail "the tail of an OpenRouter key is shown: [$out]"
+}
```
(`hex 32` is 64 hex characters, as in the Qwen test at `:14`. If `redact` already hides this, this test passes with no
new code; the builder says so, and the AC stays as the pin.)

### Docs
`.ade/context/providers.md:7-8`
```
`anthropic` (default; Claude Code's own login; no row), `deepseek`, `kimi` (disabled), `qwen` (disabled). `meta` is
absent. Two earlier rows were dropped by the owner on 2026-11-29 (story SP2).
```
```diff
-`anthropic` (default; ...), `deepseek`, `kimi` (disabled), `qwen` (disabled). `meta` is
+`anthropic` (default; ...), `deepseek`, `kimi` (disabled), `qwen` (disabled), `openrouter` and `ollama` (off until a live run). `meta` is
```
and in "The table" (`:12-14`) add the two fields `any_model` (an id pattern; the owner picks the model in `hub.conf`; no
built-in id; slots follow the main model) and `key_fixed` (the word the helper prints; no secret, no Keychain read); and a
`## Ollama` line: loopback only, no override.

`.ade/context/decisions/0002-providers-and-engines.md:39`
```
- GLM: no decision (disabled). A future provider gets its own owner decision before it ships.
```
```diff
+- OpenRouter and Ollama added, owner-only, off until tested (owner, 2026-12-09, "provider agnostic but primarily
+  claude", pick A). The orchestrator stays on Anthropic. Whether a client hub may use Ollama is open (story SP5).
```
`README.md:280`, `:320`, `:393` and `templates/hub/README.md:43`: the key lists gain `openrouter` (SP4 adds `glm,
minimax`); the provider section names OpenRouter and Ollama.
`.ade/context/engines.md`: the two guides' URLs, the base-URL rule (no `/v1`), the header (Bearer), the Ollama version
(0.14 and later), and the read date.

## Not in scope
- **ade-llm-gateway**, the owner's own LiteLLM-style gateway (built by ADE, not LiteLLM): a separate epic.
- **Claude through Bedrock, Vertex or Foundry**: the owner did not pick it.
- **The provider list in ade-cli's `ade setup`**: a separate ade-cli story.
- **Any live run.** The owner does it with their own key (`bin/keys set openrouter`) and an Ollama install; then a go line
  per feature, each with its evidence. Until then both rows refuse every feature.
- A model picker, a model list from OpenRouter or Ollama, or any network call at setup.
- Doctor checking that Ollama is running.

## Open questions
1. **Ollama in client hubs.** The row is `owner_only` 1. A local model keeps code on the machine, so `owner_only` 0 is
   defensible, but ADR 0002 wants an owner decision per provider, and a client may still object to any other model
   touching its code. Default 1. Say 0 if a client hub may use it.
2. **A second header.** `apiKeyHelper` sends both `Authorization: Bearer` and `x-api-key` (engines.md:65-66). OpenRouter's
   guide names Bearer; whether it rejects the extra `x-api-key` is unrecorded. The live run settles it. If it rejects it,
   openrouter needs the helper-less path, which would be a new story.
3. **Fixed word.** `key_fixed` prints `ollama`, the word Ollama's own guide uses as a placeholder token. It is not a secret
   and is in the settings file. Any other word works. Tell me if you want another.
4. **OpenRouter ids with `~`** (its alias form) or a variant suffix are refused by the pattern. Say if you use them.
5. **Redaction** (AC8), settled: `bin/agent.py --redact` already hides `sk-or-v1-` plus 64 hex as `<hidden key>`
   (the `(sk|pk|ak|key)-` rule, run 2026-12-09). AC8 needs no code; it stays as the pin.

## Notes
- Cost: about 4 agent runs (build, gate, a thorough review, an adversarial pass), at most one fix round.
- Queued after SP4. The `provider_conf_models_refusal` diff is a sketch; the behaviour in AC2 and AC5 is the contract.

## Verification
Reviewer (a subagent that did not build it), on 8ff4290 in a clean detached worktree. One full run, green the first time.
```
bash tests/run.sh   # 2026-12-14 23:12 to 2026-12-15 00:09: exit 0, 72 ok, 0 FAIL, 3407 s
```
- **Where it ran:** macOS, with bash 5.3 first on the `PATH`. `tests/test_providers.sh` was also run whole on bash 3.2.57 at
  8ff4290: exit 0. All 118 scripts in `bin/` and `tests/` parse on 3.2.
- **Merge:** merging 8ff4290 into main (b76ff75) gives exactly 8ff4290's tree. 8ff4290 itself only brings in SP4's record.
- **Tests**, at least one per criterion (in tests/test_providers.sh unless another file is named):

| Criterion | Test |
|---|---|
| 1 | `sp5_rows` |
| 2 | `any_model_pattern`, `any_model_agents` |
| 3 | `openrouter_dry_run` |
| 4 | `ollama_fixed_key`, `no_key_no_word_refused` |
| 5 | `model_unset_refused` |
| 6 | `sp5_gates` |
| 7 | `sp5_keys_doctor`; `sp5_keys` (test_keys.sh) |
| 8 | `openrouter_redaction` (test_agent.sh) |
| 9 | `sp5_documented` |
| 10 | `cloud_ids_refused`, `checkout_subagent_model_refused`, `checkout_agent_files_checked`, `agent_run_on_ollama` |
| 11 | `loopback_never_proxied`, `agent_run_on_ollama` |
| 12 | `root_settings_checked` |
| 13 | `main_checkout_models_checked` |
| 14 | `added_repo_agents_checked` |
| 15 | `ordinary_checkouts_allowed` |

- **Breaking the code on purpose:** the tests caught 30 of 32 breaks at 2cd15c8, 13 of 13 at e9f848b, and 25 of 26 test runs
  over 21 breaks at e5bc4a5. The last miss was the "not seen" list check, which could not fail; at 8ff4290 it catches all 21
  (7 items, 3 documents). The first two misses are open point 5.
- **Review** (high risk):
  1. First pass, 2cd15c8, thorough and adversarial: two material findings. A proxy could receive an ollama session's prompts,
     and a checkout could name a cloud model for sub-agents.
  2. The fix round, e9f848b: the proxy is closed. The cloud model was closed in the checkout itself, but not in an added repo
     or in a worktree's main checkout. An older gap also came up: a credential in the repository root's local settings was not
     seen from a subfolder, for any provider.
  3. The second round, approved by the owner, e5bc4a5: all three are closed. Of 429 checks run on the three versions, none went
     from refused to allowed. One material finding, in a test file: tests/test_providers.sh did not parse on bash 3.2, which
     macOS CI uses. It had been there since 2cd15c8, and the first two passes missed it.
  4. The third round, approved by the owner, 29939c2 (made by the coordinator; tests and docs only): closed, nothing material
     left. The advice in engines.md was tried on a moved and on a pruned worktree, and it is right.
- **Ordinary checkouts:** at e5bc4a5 (`bin/` has not changed since), 1,610 real checkout folders on one Mac were checked
  read-only for deepseek, openrouter and ollama. 33 are newly refused. All 33 are worktrees that git itself can no longer open.
- **Not tested:** nothing was run against the real OpenRouter or Ollama, so both rows stay off. Which files Claude Code loads,
  and that it honours `NO_PROXY`, comes from its documentation, not from a live session. Also not tested: the real Keychain
  (fakes only), Linux, a repository root owned by another user, and CI on this branch.

## Open points (2026-12-15, from the review; none material, none fixed here)
1. Unusual git layouts where the hub does not see the main checkout or the real root, so a bad file there is allowed. What
   Claude Code loads in them is not known. Only the last one is in engines.md:
   - `.git` is a link to the worktree's git folder;
   - the main checkout's `.git` is a link to a folder with another name, seen from a linked worktree;
   - a linked worktree of a submodule, with the file in the submodule's own checkout;
   - an empty `.git` folder in a subfolder, which ends the search early;
   - a linked worktree of a repository made with `--separate-git-dir`.
2. Two YAML forms of an agent's model get past the cloud check: `&a model: x:cloud` and `!!str model: x:cloud`. Whether Claude
   Code reads them as a model is not known.
3. A false refusal on ollama: a multi-line description that holds a line such as `  model: fast and cheap` is refused as "a form
   the hub cannot read".
4. The refusal for a `.git` link that leads nowhere does not say how to mend it; only engines.md does. To add a pruned worktree
   again at the same path, move the old folder away first: git refuses a folder that exists.
5. Two guards have no test that fails without them: `LC_ALL=C` in `provider_model_ok`, and the small-model branch in
   `provider_conf_model` (`bin/work` and `bin/agent` read that setting themselves first). Tried again at 8ff4290, on macOS.
6. Setting and forgetting the tool's key next to a key of your own with the tool's name is tested with `minimax`, not with
   `openrouter`. The code is the same for both.
7. A proxy set in a machine's managed settings ranks above the hub's settings, so criterion 11 does not cover it.
8. "A file changed after the launch" is in engines.md's list of what is not seen, but not in the README's or ADR 0002's.
