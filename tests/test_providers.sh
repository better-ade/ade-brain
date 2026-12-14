#!/bin/bash
# Story SP: DeepSeek behind Claude Code (docs/stories/SP-providers.md). One function per acceptance check.
# bash tests/test_providers.sh [check ...] runs only the named checks (all of them by default).
# Hermetic: a fake `claude` and stub `osascript`, `security` and bin/secret sit first on PATH (or in the hub copy). The
# real claude, the real Keychain and any vendor are never reached. The stub key value must never appear in anything
# bin/work prints or writes, nor in the engine's argv or environment.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
# never inherit the shell's Claude config dir: a launch without a CLAUDE_CONFIG_DIR prefix must land in $CLAUDE_HOME
unset CLAUDE_CONFIG_DIR HUB_CLAUDE_CONFIG_DIR
S="$(mktemp -d)"; mkdir -p "$S/tmp" "$S/home"; export TMPDIR="$S/tmp" HOME="$S/home"   # never the tester's HOME
# every temp dir this suite (and make_hub) made goes when it exits
trap 'rm -rf "$S" "$(dirname "$HUB")" "$CLAUDE_HOME" "$(dirname "$AGENT_SYNC_LOG")" "$(dirname "$AGENT_SYNC_LOCK")" "$(dirname "$METHOD_FIXTURE")"' EXIT
bin/new projects/demo >/dev/null
export SP_ROOT="$S" SP_CAP="$S/cap" SP_CALLS="$S/calls" SP_KEYFILE="$S/key" SP_STORED="$S/stored" SP_NONCE="fake-$$-$RANDOM"
KEY="sk-SPTEST-$RANDOM$RANDOM-c0ffee"; printf '%s' "$KEY" > "$SP_KEYFILE"; chmod 600 "$SP_KEYFILE"; : > "$SP_CALLS"
echo deepseek-api-key > "$SP_STORED"
# stub `security`: accounts listed in $SP_STORED exist; -w prints the stub key
cat > "$S/security" <<'STUB'
#!/bin/bash
op="$1"; shift; acct=""; w=0
while [ $# -gt 0 ]; do case "$1" in -a) acct="$2"; shift 2;; -w) w=1; shift;; *) shift;; esac; done
echo "security $op $acct" >> "$SP_CALLS"
case "$op" in find-generic-password) grep -qx "$acct" "$SP_STORED" || exit 44; [ "$w" = 1 ] && cat "$SP_KEYFILE"; exit 0;; esac
exit 1
STUB
# stub `osascript`: copies the launcher and the settings file it names, then runs the launcher synchronously
cat > "$S/osascript" <<'STUB'
#!/bin/bash
echo "osascript" >> "$SP_CALLS"
[ "${SP_OSA_FAIL:-}" = 1 ] && { echo "osascript stub: failing on purpose" >&2; exit 1; }
L=$(printf '%s\n' "$@" | grep -o 'bash -l [^"]*' | head -1); L="${L#bash -l }"
[ -f "$L" ] || { echo "osascript stub: no launcher in [$*]" >&2; exit 1; }
mkdir -p "$SP_CAP"; cp "$L" "$SP_CAP/launcher"
m=$(grep -o -- "--settings '[^']*'" "$L" | head -1 | sed "s/^--settings '//; s/'\$//")
[ -n "$m" ] && [ -f "$m" ] && { cp "$m" "$SP_CAP/settings.json"; python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777)[2:])' "$m" > "$SP_CAP/settings.mode"; echo "$m" > "$SP_CAP/settings.path"; }
bash "$L" > "$SP_CAP/launcher.out" 2>&1
STUB
# the fake engine: writes a marker, its argv, whether its environment holds the key, and a /model-style settings write
cat > "$S/claude" <<'STUB'
#!/bin/bash
[ "${1:-}" = --version ] && { echo "fake claude"; exit 0; }
mkdir -p "$SP_CAP"; echo "FAKE-CLAUDE $SP_NONCE" > "$SP_CAP/marker"
printf '%s\n' "$@" > "$SP_CAP/argv"
if env | grep -qF -- "$(cat "$SP_KEYFILE")"; then echo yes; else echo no; fi > "$SP_CAP/env-has-key"
env | sed 's/=.*//' | sort > "$SP_CAP/env-names"
echo "${CLAUDE_CONFIG_DIR:-}" > "$SP_CAP/config-dir"
d="${CLAUDE_CONFIG_DIR:-$CLAUDE_HOME}"
case "$d" in "$HUB"/*|"$CLAUDE_HOME"|"$SP_ROOT"/*) mkdir -p "$d"; printf '{"model":"deepseek-v4-pro"}\n' > "$d/settings.json" ;;
  *) echo "$d" > "$SP_CAP/outside-write" ;; esac   # never write outside the test's temp dirs
STUB
# stub bin/secret (installed into the hub copy): counts its calls; SP_SECRET_MODE=fail exits 1, =empty prints nothing
cat > "$S/secret" <<'STUB'
#!/bin/bash
echo "secret $*" >> "$SP_CALLS"; echo "hub=${HUB:-} svc=${AGENT_KEYCHAIN_SERVICE:-}" >> "$SP_ROOT/secret-env"
case "$1" in --has) grep -qx "$2" "$SP_STORED"; exit;; esac
case "${SP_SECRET_MODE:-ok}" in fail) echo "secret: $1 not stored" >&2; exit 1;; empty) exit 0;; esac
cat "$SP_KEYFILE"
STUB
chmod +x "$S/security" "$S/osascript" "$S/claude" "$S/secret"
cp bin/secret "$S/secret.real"; cp "$S/secret" bin/secret
export PATH="$S:$PATH" AGENT_CLAUDE=claude
cp bin/lib.sh "$S/lib.sh.orig"
DS_URL="https://api.deepseek.com/anthropic"

conf() { printf '%s\n' "$@" > hub.conf; }
allow() { conf 'HUB_PROVIDERS_ALLOWED="anthropic deepseek"' 'HUB_OWNED_BY_OWNER=1' "$@"; }   # an owner's own hub
client() { conf 'HUB_PROVIDERS_ALLOWED="anthropic deepseek"' "$@"; }                         # a client hub
no_key_in() { local f; for f in "$@"; do [ ! -e "$f" ] || ! grep -qF -- "$KEY" "$f" || fail "the key value is in $f"; done; }
settings_of() { printf '%s\n' "$1" | grep -o -- "--settings '[^']*'" | head -1 | sed "s/^--settings '//; s/'\$//"; }
jget() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."): d = d.get(k, "<absent>") if isinstance(d, dict) else "<absent>"
print(json.dumps(d) if not isinstance(d, str) else d)' "$1" "$2"; }
agents_json() { eval "$(printf '%s\n' "$1" | head -1 | sed -E 's/^.* --agents /printf %s /; s/ --(permission-mode|model|effort) [^ ]*//g; s/ -- .*$//')"; }
calls() { grep -c "^$1" "$SP_CALLS"; }
# the merged settings file has a new name on each run (story I1); dry prints it as agent-settings.X
dry() { (set -o pipefail; WORK_DRY=1 bin/work "$@" | sed -E 's/agent-settings\.[A-Za-z0-9]+/agent-settings.X/g'); }
# a provider dry run prints the command, then the merged settings JSON (no file is kept): the JSON, as a file to read
dry_settings() { printf '%s\n' "$1" | sed 1d > "$S/dry.json"; echo "$S/dry.json"; }
# launch [bin/work args]: a non-dry run through the stubs; sets rc, output in $SP_CAP/work.out
launch() {
  [ "$(command -v osascript)" = "$S/osascript" ] || fail "osascript is not the stub"
  [ "$(command -v claude)" = "$S/claude" ] || fail "claude is not the fake"
  rm -rf "$SP_CAP"; mkdir -p "$SP_CAP"; : > "$SP_CALLS"
  bin/work "$@" > "$S/work.out" 2>&1; rc=$?; cp "$S/work.out" "$SP_CAP/work.out"
  [ ! -e "$SP_CAP/outside-write" ] || fail "the engine's config dir is outside the test: $(cat "$SP_CAP/outside-write")"
  if [ -e "$SP_CAP/marker" ]; then assert_eq "$(cat "$SP_CAP/marker")" "FAKE-CLAUDE $SP_NONCE" "the engine that ran is the fake"; fi
  no_key_in "$SP_CAP"/*
}
fake_ran() { [ -e "$SP_CAP/marker" ]; }
with_lib_edit() {  # <sed delete pattern> <cmd...>: run cmd against a hub whose lib.sh has that go line removed
  local pat="$1"; shift
  grep -q "$pat" bin/lib.sh || fail "lib.sh has no line matching [$pat] to edit"
  sed "/$pat/d" "$S/lib.sh.orig" > bin/lib.sh
  "$@"; local r=$?; cp "$S/lib.sh.orig" bin/lib.sh; return $r
}
agent() {  # <folder> <file> <front matter lines...>
  local f="$1" n="$2"; shift 2; mkdir -p "$f/.claude/agents"
  { echo ---; printf '%s\n' "$@"; echo ---; echo "You help."; } > "$f/.claude/agents/$n.md"
}

# AC1
provider_rows_static() {
  . bin/lib.sh; local ids p u tbl
  ids="$(providers)"; [ -n "$ids" ] || fail "no provider rows"
  tbl=$(grep -oE '^ *[a-z0-9-]+:base_url\)' bin/lib.sh | sed -E 's/^ *//; s/:base_url\)//' | sort | tr '\n' ' ')
  assert_eq "$tbl" "$(printf '%s\n' $ids | sort | tr '\n' ' ')" "providers lists every table row"
  for p in deepseek kimi qwen; do printf '%s\n' $ids | grep -qx "$p" || fail "no $p row"; done
  for p in $ids; do
    u="$(provider_field "$p" base_url)"
    [[ "$u" == https://* || "$u" == http://127.0.0.1:11434 ]] || fail "$p base URL is not https (or the loopback Ollama): $u"
    [[ "$u" != */ ]] || fail "$p base URL ends in /"
    [[ "$u" != */v1 ]] || fail "$p base URL ends in /v1"
    [ -n "$(provider_field "$p" secret)" ] || [ -n "$(provider_field "$p" key_fixed)" ] || fail "$p has no Keychain secret name and no fixed word"
    [ -n "$(provider_field "$p" label)" ] || fail "$p has no doctor label"
  done
  assert_eq "$(provider_field deepseek base_url)" "$DS_URL" "deepseek base URL"
  assert_eq "$(provider_field deepseek secret)" "deepseek-api-key" "deepseek secret name"
}
# AC2
dry_run_deepseek() {
  allow; : > "$SP_CALLS"
  local out m; out=$(dry --provider deepseek projects/demo 2>&1) || fail "dry run failed: $out"
  echo "$out" | grep -qF "AGENT_FOLDER='projects/demo' CLAUDE_CONFIG_DIR='$HUB/.local/providers/deepseek' claude --settings '" || fail "config dir prefix: $out"
  echo "$out" | grep -q -- "--remote-control" && fail "remote control in a provider session"
  m="$(settings_of "$out")"; [ "$m" != "$HUB/projects/demo/.claude/settings.json" ] || fail "the folder's own settings were passed"
  [ ! -e "$m" ] || fail "a dry run kept the merged settings file: $m"
  m="$(dry_settings "$out")"
  assert_eq "$(jget "$m" env.ANTHROPIC_BASE_URL)" "$DS_URL" "base URL"
  assert_eq "$(jget "$m" env.ANTHROPIC_MODEL)" "deepseek-flash" "main model"
  assert_eq "$(jget "$m" env.ANTHROPIC_DEFAULT_OPUS_MODEL)" "deepseek-v4-pro" "opus slot"
  assert_eq "$(jget "$m" env.ANTHROPIC_DEFAULT_FABLE_MODEL)" "deepseek-v4-pro" "fable slot takes the opus value (never an Anthropic id to a vendor)"
  assert_eq "$(jget "$m" env.ANTHROPIC_DEFAULT_SONNET_MODEL)" "deepseek-flash" "sonnet slot"
  assert_eq "$(jget "$m" env.ANTHROPIC_DEFAULT_HAIKU_MODEL)" "deepseek-flash" "haiku slot"
  assert_eq "$(jget "$m" env.ANTHROPIC_SMALL_FAST_MODEL)" "deepseek-flash" "small-fast slot"
  assert_eq "$(jget "$m" env.CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC)" "1" "nonessential traffic off"
  grep -q CLAUDE_CODE_SUBAGENT_MODEL "$m" && fail "subagent model set"
  printf '%s' "$out" | grep -qF -- "$KEY" && fail "the key is in the dry-run output"
  no_key_in "$m"
  assert_eq "$(calls secret)" "0" "a dry run never reads the key"
  launch --provider deepseek projects/demo; assert_eq "$rc" "0" "launch exit"
  assert_eq "$(cat "$SP_CAP/settings.mode")" "600" "merged settings file mode"
}
# AC3, AC30
launcher_file_holds_no_key() {
  allow; launch --provider deepseek projects/demo
  assert_eq "$rc" "0" "launch exit ($(cat "$SP_CAP/work.out"))"
  [ -s "$SP_CAP/launcher" ] && [ -s "$SP_CAP/settings.json" ] || fail "launcher and settings not captured"
  no_key_in "$SP_CAP/launcher" "$SP_CAP/settings.json" "$SP_CAP/work.out"
  grep -qE 'ANTHROPIC_(AUTH_TOKEN|API_KEY)=' "$SP_CAP/launcher" "$SP_CAP/settings.json" && fail "an auth variable is set"
  grep -qE '"ANTHROPIC_(AUTH_TOKEN|API_KEY)"' "$SP_CAP/settings.json" && fail "an auth variable is in the env block"
  assert_eq "$(cat "$SP_CAP/env-has-key")" "no" "the engine's environment holds no key"
  grep -qxE 'ANTHROPIC_(AUTH_TOKEN|API_KEY)' "$SP_CAP/env-names" && fail "the engine got an auth variable"
  fake_ran || fail "the fake engine did not run"
}
# AC4, AC30
engine_argv_holds_no_key() {
  allow; launch --provider deepseek projects/demo
  [ -s "$SP_CAP/argv" ] || fail "no argv captured"
  no_key_in "$SP_CAP/argv"; grep -qx -- "--settings" "$SP_CAP/argv" || fail "argv has no --settings"
}
# AC5
fail_closed_on_missing_key() {
  allow; SP_SECRET_MODE=fail launch --provider deepseek projects/demo
  assert_eq "$rc" "1" "missing key exit"; assert_contains "$SP_CAP/work.out" "bin/secret --set deepseek-api-key" "hint"
  fake_ran && fail "the engine started without a key"; assert_eq "$(calls osascript)" "0" "no terminal opened"
}
fail_closed_on_empty_key() {
  allow; SP_SECRET_MODE=empty launch --provider deepseek projects/demo
  assert_eq "$rc" "1" "empty key exit"; assert_contains "$SP_CAP/work.out" "bin/secret --set deepseek-api-key" "hint"
  fake_ran && fail "the engine started with an empty key"; assert_eq "$(calls osascript)" "0" "no terminal opened"
}
# AC6, AC30
key_checked_once_before_launch() {
  allow; launch --provider deepseek projects/demo; assert_eq "$rc" "0" "launch exit"
  assert_eq "$(calls secret)" "1" "bin/secret calls"
  assert_eq "$(grep '^secret' "$SP_CALLS")" "secret deepseek-api-key" "bin/secret reads the deepseek key"
  assert_eq "$(grep -E '^(secret|osascript)' "$SP_CALLS" | awk '{print $1}' | tr '\n' ' ')" "secret osascript " "key read before the launch"
}
single_merged_settings_keeps_hooks() {
  allow; launch --provider deepseek projects/demo; assert_eq "$rc" "0" "launch exit"
  assert_eq "$(jget "$SP_CAP/settings.json" apiKeyHelper)" "HUB='$HUB' AGENT_KEYCHAIN_SERVICE='hub' '$HUB/bin/secret' deepseek-api-key" "apiKeyHelper"
  # the folder's hooks; a session started outside the folder gets them with the hub's own path (story I1)
  python3 -c 'import json,sys; a=json.load(open(sys.argv[1])); b=json.load(open(sys.argv[2]))
n = lambda h: json.loads(json.dumps(h).replace("\\\"$CLAUDE_PROJECT_DIR\\\"/../../", "\\\"%s\\\"/" % sys.argv[3]))
assert a.get("hooks") and a["hooks"] in (b["hooks"], n(b["hooks"])), "hooks differ"' "$SP_CAP/settings.json" projects/demo/.claude/settings.json "$HUB" || fail "merged settings lost the folder hooks"
  assert_eq "$(grep -cx -- "--settings" "$SP_CAP/argv")" "1" "one --settings"
}
# AC7 (skip)
checkout_base_url_conflict_refused() {
  grep -q 'The `env` block of the `--settings` layer \*\*wins\*\*' "$REPO/.ade/context/engines.md" || fail "engines.md no longer records that the provider layer wins"
  echo "SKIP AC7 checkout_base_url_conflict_refused: S0 item 21: the provider layer's env wins over checkout and user settings (engines.md, Settings precedence)"
}
# AC8
provider_implies_no_remote() {
  allow; local out; out=$(dry --provider deepseek projects/demo) || fail "dry run"
  echo "$out" | grep -q -- "--remote-control" && fail "--provider leaves remote control on"
  dry projects/demo | grep -q -- "--remote-control demo" || fail "anthropic keeps remote control"
}
# AC9
provider_rejects_wrapper_from_each_source() {
  allow; local out
  out=$(dry --provider deepseek --claude mywrap projects/demo 2>&1); assert_eq "$?" "2" "--claude wrapper"
  echo "$out" | grep -q "plain claude" || fail "wrapper refusal names the rule: $out"
  dry --provider deepseek --claude /opt/bin/claude projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "a claude path is not plain claude"
  allow 'HUB_CLAUDE=mywrap'
  env -u AGENT_CLAUDE WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "HUB_CLAUDE wrapper"
  allow; AGENT_CLAUDE=mywrap WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "AGENT_CLAUDE wrapper"
  dry --provider deepseek --claude claude projects/demo >/dev/null || fail "--claude claude accepted"
  allow 'HUB_CLAUDE=claude'
  env -u AGENT_CLAUDE WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null || fail "HUB_CLAUDE=claude accepted"
  allow; AGENT_CLAUDE=claude WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null || fail "AGENT_CLAUDE=claude accepted"
}
# AC10
provider_model_rules() {
  allow; local out
  out=$(dry --provider deepseek --model sonnet projects/demo) || fail "slot alias refused"
  echo "$out" | grep -q -- " --model sonnet" || fail "--model sonnet passed"
  dry --provider deepseek --model deepseek-v4-pro projects/demo | grep -q -- " --model deepseek-v4-pro" || fail "row id refused"
  out=$(dry --provider deepseek --model claude-sonnet-4-5 projects/demo 2>&1); assert_eq "$?" "2" "Anthropic id refused"
  echo "$out" | grep -q "deepseek" || fail "refusal names the provider: $out"
  bin/new projects/agbad >/dev/null; agent projects/agbad x 'name: x' 'description: d' 'model: claude-sonnet-4-5'
  dry --provider deepseek projects/agbad >/dev/null 2>&1; assert_eq "$?" "2" "agent with an Anthropic model id"
  bin/new projects/aginh >/dev/null; agent projects/aginh y 'name: y' 'description: d' 'model: inherit'
  dry --provider deepseek projects/aginh >/dev/null || fail "agent with model: inherit"
  dry --provider deepseek projects/aginh --agent-model claude-opus-4 >/dev/null 2>&1; assert_eq "$?" "2" "--agent-model Anthropic id"
  dry --provider deepseek projects/aginh --agent-model haiku >/dev/null || fail "--agent-model slot alias"
}
hub_model_not_passed() {
  allow 'HUB_MODEL=claude-sonnet-4-5' 'HUB_AGENT_MODEL=sonnet'
  bin/new projects/hm >/dev/null; agent projects/hm z 'name: z' 'description: d'
  local out; out=$(dry --provider deepseek projects/hm) || fail "HUB_MODEL broke a provider session"
  echo "$out" | grep -q -- " --model" && fail "HUB_MODEL passed: $out"
  assert_eq "$(agents_json "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["z"].get("model",""))')" "" "HUB_AGENT_MODEL not passed"
  dry projects/hm | grep -q -- " --model claude-sonnet-4-5" || fail "anthropic sessions still get HUB_MODEL"
}
# AC11
provider_effort_accepted() {
  allow; dry --provider deepseek --effort high projects/demo | grep -q -- " --effort high" || fail "--effort high with deepseek"
}
provider_effort_refused() {
  allow; local out
  out=$(with_lib_edit 'deepseek:effort)' env WORK_DRY=1 bin/work --provider deepseek --effort high projects/demo 2>&1); assert_eq "$?" "2" "--effort with a no-go"
  echo "$out" | grep -q "S0 item 21" || fail "effort refusal names S0: $out"
  allow 'HUB_EFFORT=high'
  with_lib_edit 'deepseek:effort)' env WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "HUB_EFFORT with a no-go"
  allow; bin/new projects/eff >/dev/null; agent projects/eff e 'name: e' 'description: d'
  with_lib_edit 'deepseek:effort)' env WORK_DRY=1 bin/work --provider deepseek projects/eff --agent-effort high >/dev/null 2>&1; assert_eq "$?" "2" "--agent-effort with a no-go"
  dry --provider deepseek projects/demo >/dev/null || fail "lib.sh restored"
}
# AC12
hub_provider_model_override() {
  allow 'HUB_DEEPSEEK_MODEL=deepseek-v4-pro' 'HUB_DEEPSEEK_SMALL_MODEL=deepseek-flash'
  local m; m="$(dry_settings "$(dry --provider deepseek projects/demo)")"
  assert_eq "$(jget "$m" env.ANTHROPIC_MODEL)" "deepseek-v4-pro" "HUB_DEEPSEEK_MODEL"
  assert_eq "$(jget "$m" env.ANTHROPIC_SMALL_FAST_MODEL)" "deepseek-flash" "HUB_DEEPSEEK_SMALL_MODEL"
  allow 'HUB_DEEPSEEK_SMALL_MODEL=opus'
  m="$(dry_settings "$(dry --provider deepseek projects/demo)")"
  assert_eq "$(jget "$m" env.ANTHROPIC_SMALL_FAST_MODEL)" "deepseek-v4-pro" "a slot alias resolves through the row"
}
hub_provider_model_checked() {
  local out
  allow 'HUB_DEEPSEEK_MODEL=deepseek-v4-flash'
  out=$(dry --provider deepseek projects/demo 2>&1); assert_eq "$?" "2" "stale HUB_DEEPSEEK_MODEL"
  echo "$out" | grep -q HUB_DEEPSEEK_MODEL || fail "refusal names the setting: $out"
  allow 'HUB_DEEPSEEK_SMALL_MODEL=claude-haiku-4-5'
  dry --provider deepseek projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "stale HUB_DEEPSEEK_SMALL_MODEL"
}
# AC13
no_base_url_override() {
  allow 'HUB_DEEPSEEK_BASE_URL=https://conf.example.invalid'
  local m; m="$(dry_settings "$(HUB_DEEPSEEK_BASE_URL=https://env.example.invalid WORK_DRY=1 bin/work --provider deepseek projects/demo)")"
  assert_eq "$(jget "$m" env.ANTHROPIC_BASE_URL)" "$DS_URL" "base URL comes only from the table"
  grep -q "example.invalid" "$m" && fail "an override reached the settings file"
  grep -q "BASE_URL" bin/work && grep -q 'HUB_.*BASE_URL' bin/work && fail "bin/work reads a HUB_*_BASE_URL"
  return 0
}
# AC14
provider_env_not_trusted() {
  rm -f hub.conf; local plain out
  plain=$(dry projects/demo)
  out=$(HUB_PROVIDER=deepseek HUB_PROVIDERS_ALLOWED="anthropic deepseek" WORK_DRY=1 bin/work projects/demo 2>&1) || fail "env provider broke the default run: $out"
  ms() { sed -E 's/agent-settings\.[A-Za-z0-9]+/agent-settings.X/g'; }   # each run merges its own settings file (story I1)
  assert_eq "$(echo "$out" | ms)" "$(echo "$plain" | ms)" "HUB_PROVIDER from the environment is ignored"
  HUB_PROVIDERS_ALLOWED="anthropic deepseek" WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "HUB_PROVIDERS_ALLOWED from the environment is ignored"
  allow 'HUB_PROVIDER=deepseek'
  dry projects/demo | grep -qF "CLAUDE_CONFIG_DIR='$HUB/.local/providers/deepseek'" || fail "HUB_PROVIDER in hub.conf picks the session provider"
  dry --provider anthropic projects/demo | grep -q CLAUDE_CONFIG_DIR && fail "--provider anthropic overrides hub.conf"
  return 0
}
provider_not_allowed() {
  local out
  rm -f hub.conf; out=$(dry --provider deepseek projects/demo 2>&1); assert_eq "$?" "2" "allowed list unset"
  echo "$out" | grep -q HUB_PROVIDERS_ALLOWED || fail "refusal names HUB_PROVIDERS_ALLOWED: $out"
  conf 'HUB_PROVIDERS_ALLOWED=anthropic'; dry --provider deepseek projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "anthropic only"
  conf 'HUB_PROVIDERS_ALLOWED="anthropic meta"'; dry --provider meta projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "a provider with no row"
}
# AC15
no_go_pair_refused_by_work() {
  conf 'HUB_PROVIDERS_ALLOWED="anthropic deepseek kimi"' 'HUB_OWNED_BY_OWNER=1'; local out
  out=$(dry --provider kimi projects/demo 2>&1); assert_eq "$?" "2" "kimi refused"
  echo "$out" | grep -q "S0 item 21" || fail "kimi refusal names S0 item 21: $out"
  out=$(with_lib_edit 'deepseek:focus)' env WORK_DRY=1 bin/work --provider deepseek projects/demo 2>&1); assert_eq "$?" "2" "deepseek focus no-go"
  echo "$out" | grep -q "S0 item 21" || fail "deepseek refusal names S0 item 21: $out"
  launch --provider kimi projects/demo; assert_eq "$rc" "2" "kimi launch refused"
  assert_eq "$(calls secret)" "0" "a refused provider never reads a key"; fake_ran && fail "kimi engine ran"
  return 0
}
# AC16
agents_provider_check() {
  allow; bin/new projects/three >/dev/null
  agent projects/three none 'name: plain' 'description: d'
  agent projects/three same 'name: same' 'description: d' 'provider: deepseek'
  agent projects/three other 'name: other' 'description: d' 'provider: qwen'
  local out; out=$(dry --provider deepseek projects/three 2>"$S/err") || fail "agents run: $(cat "$S/err")"
  assert_eq "$(agents_json "$out" | python3 -c 'import json,sys; print(" ".join(sorted(json.load(sys.stdin))))')" "plain same" "agents kept"
  assert_contains "$S/err" "work: delegatable (not in --agents): other (provider qwen)" "left-out agent named"
  agents_json "$out" | grep -q provider && fail "provider: leaked into the agents JSON"
  return 0
}
# AC17
doctor_provider_rows_name_only() {
  allow; cp "$S/secret.real" bin/secret; local out
  out=$(DOCTOR_OFFLINE=1 bin/doctor); cp "$S/secret" bin/secret
  echo "$out" | grep -qE "^OK +DeepSeek API key +deepseek-api-key" || fail "deepseek OK row: $out"
  echo "$out" | grep -qiE "kimi|qwen|moonshot|alibaba|glm|minimax|openrouter|Ollama \(local" && fail "a row for a provider that is not allowed"
  printf '%s' "$out" | grep -qF -- "$KEY" && fail "doctor printed the key"
  : > "$SP_STORED"; cp "$S/secret.real" bin/secret
  out=$(DOCTOR_OFFLINE=1 bin/doctor); cp "$S/secret" bin/secret; echo deepseek-api-key > "$SP_STORED"
  echo "$out" | grep -qE "^MISSING +DeepSeek API key +deepseek-api-key" || fail "deepseek MISSING row: $out"
  rm -f hub.conf; DOCTOR_OFFLINE=1 bin/doctor | grep -q "DeepSeek" && fail "no row when only anthropic is allowed"
  return 0
}
# SP2 fix round: an allowlist entry with no row (muse after SP2) is flagged; anthropic and gemini have no row and are fine
doctor_flags_dropped_provider() {
  conf 'HUB_PROVIDERS_ALLOWED="anthropic deepseek muse gemini"' 'HUB_OWNED_BY_OWNER=1'; cp "$S/secret.real" bin/secret; local out
  out=$(DOCTOR_OFFLINE=1 bin/doctor); cp "$S/secret" bin/secret
  echo "$out" | grep -qE "^MISSING .*muse is no longer in bin/lib.sh; remove it from HUB_PROVIDERS_ALLOWED" || fail "dropped muse is flagged: $out"
  echo "$out" | grep -qE "(anthropic|gemini|deepseek) is no longer" && fail "a valid entry is flagged: $out"
  return 0
}
readme_section() { awk '/^## /{p=($0=="## Providers behind Claude Code")} p' README.md; }
# AC18
meta_row_only_with_a_go() {
  . bin/lib.sh; providers | grep -qx meta && fail "meta row in the table"
  grep -qE '^ *meta:' bin/lib.sh && fail "meta case in lib.sh"
  in_a_hub || [ -n "$(readme_section)" ] || fail "README has no provider section"   # the template's README (story H4)
  readme_section | grep -i meta | grep -v "not offered" | grep -q . && fail "README offers meta"
  return 0
}
# AC19 (skip)
allowed_tools_applied() {
  grep -qF "Tool restriction (AC19): none needed for DeepSeek." "$REPO/.ade/context/engines.md" || fail "engines.md lost the tool restriction finding"
  echo "SKIP AC19 allowed_tools_applied: none needed for DeepSeek (engines.md, Tool restriction)"
}
# AC20
readme_provider_section() {
  in_a_hub && return 0   # the template's README section (story H4)
  local s; s="$(readme_section)"; [ -n "$s" ] || fail "README has no provider section"
  local w; for w in "--provider" "HUB_PROVIDERS_ALLOWED" "bin/secret --set deepseek-api-key" "Remote Control is off" \
    "plain \`claude\`" "Data sharing" "never in the environment, argv or a file" "Kimi, Qwen, GLM, MiniMax, OpenRouter and Ollama are disabled" "Meta is not offered"; do
    printf '%s\n' "$s" | grep -qF -- "$w" || fail "README provider section lacks [$w]"
  done
}
# AC21
adr_0002_provider_section() {
  local a; a=$(ls "$REPO"/.ade/context/decisions/0002-*.md 2>/dev/null); [ "$(echo "$a" | grep -c .)" = 1 ] || fail "exactly one ADR 0002: [$a]"
  sec() { awk -v h="$1" '/^#+ /{p=($0==h)} p' "$a"; }
  [ -n "$(sec "## Providers (story SP)")" ] || fail "ADR 0002 has no provider section"
  sec "### Credential option" | grep -q "option 1" || fail "credential option 1"
  sec "### Credential option" | grep -q "apiKeyHelper" || fail "credential option names the helper"
  sec "### Credential option" | grep -q "CLAUDE_CODE_SUBPROCESS_ENV_SCRUB" || fail "credential option names the scrub variable"
  sec "### Data sharing per hub" | grep -q "HUB_OWNED_BY_OWNER=1" || fail "data sharing records the owner rule"
  sec "### Data sharing per hub" | grep -q "2026-11-09" || fail "data sharing rule is dated"
  sec "### Vendor API terms" | grep -q "Terms of Use §4.3" || fail "DeepSeek terms cite ToU §4.3"
  sec "### Vendor API terms" | grep -q "https://cdn.deepseek.com/policies/en-US/deepseek-terms-of-use.html" || fail "DeepSeek terms URL"
  sec "### Vendor API terms" | grep -q "People's Republic of China" || fail "DeepSeek storage location"
}
# AC23
hermetic_fake_engine_only() {
  assert_eq "$(command -v claude)" "$S/claude" "claude on PATH is the fake"
  assert_eq "$AGENT_CLAUDE" "claude" "AGENT_CLAUDE"
  allow; launch --provider deepseek projects/demo; fake_ran || fail "the fake engine did not run"
  assert_eq "$(cat "$SP_CAP/marker")" "FAKE-CLAUDE $SP_NONCE" "marker written by the fake"
}
# AC25
provider_config_dir_isolated() {
  allow; printf '{"model":"opus"}\n' > "$CLAUDE_HOME/settings.json"
  launch --provider deepseek projects/demo; assert_eq "$rc" "0" "launch exit"
  assert_eq "$(cat "$SP_CAP/config-dir")" "$HUB/.local/providers/deepseek" "the engine's CLAUDE_CONFIG_DIR"
  assert_eq "$(cat "$CLAUDE_HOME/settings.json")" '{"model":"opus"}' "the owner's settings.json is unchanged"
  assert_contains "$HUB/.local/providers/deepseek/settings.json" '"model":"deepseek-v4-pro"' "/model wrote to the provider dir"
  rm -f "$CLAUDE_HOME/settings.json"
}
# AC26
provider_memory_linked() {
  allow; launch --provider deepseek projects/demo; assert_eq "$rc" "0" "launch exit"
  local P="$HUB/.local/providers/deepseek/projects"
  assert_eq "$(readlink "$P/$(encode_path "$HUB")/memory")" "$HUB/memory" "hub memory link"
  assert_eq "$(readlink "$P/$(encode_path "$HUB/projects/demo")/memory")" "$HUB/projects/demo/memory" "folder memory link"
  local R; R="$(mktemp -d "$S/tmp/rc.XXXXXX")/rc"; mkdir -p "$R"; bin/new projects/withrepo >/dev/null
  printf '| rc | %s | main | Owner | none |\n' "$R" >> projects/withrepo/ACCESS.md
  launch --provider deepseek projects/withrepo; assert_eq "$rc" "0" "repo launch exit"
  assert_eq "$(readlink "$P/$(encode_path "$R")/memory")" "$HUB/projects/withrepo/memory" "checkout memory link"
  launch --provider deepseek projects/demo; assert_eq "$rc" "0" "a second launch keeps the links"
}
# AC27
provider_resume_refused() {
  allow; local f
  for f in --resume --continue -r -c; do
    launch --provider deepseek projects/demo "$f"; assert_eq "$rc" "2" "$f exit"
    assert_contains "$SP_CAP/work.out" "does not resume" "$f names the rule"
    assert_eq "$(calls secret)" "0" "$f: no key read"; fake_ran && fail "$f: the engine ran"
  done
  launch --provider deepseek --resume projects/demo; assert_eq "$rc" "2" "--resume before the folder"
  return 0
}
# AC28
provider_layer_flags() {
  allow; bin/new projects/flags >/dev/null
  python3 -c 'import json,sys; p=sys.argv[1]; s=json.load(open(p)); s["env"]={"CLAUDE_CODE_SUBAGENT_MODEL":"x","ANTHROPIC_BASE_URL":"https://other.invalid","KEEP":"1"}; json.dump(s,open(p,"w"))' projects/flags/.claude/settings.json
  local out m; out=$(dry --provider deepseek projects/flags) || fail "dry run"; m="$(dry_settings "$out")"
  assert_eq "$(jget "$m" skipWebFetchPreflight)" "true" "skipWebFetchPreflight"
  assert_eq "$(jget "$m" env.CLAUDE_CODE_SUBPROCESS_ENV_SCRUB)" "1" "subprocess env scrub"
  assert_eq "$(jget "$m" env.ANTHROPIC_BASE_URL)" "$DS_URL" "provider env wins over the folder env"
  assert_eq "$(jget "$m" env.KEEP)" "1" "other folder env kept"
  grep -q CLAUDE_CODE_SUBAGENT_MODEL "$m" && fail "subagent model in the settings file"
  echo "$out" | grep -q CLAUDE_CODE_SUBAGENT_MODEL && fail "subagent model in the command"
  return 0
}
# AC29
anthropic_path_unchanged() {
  local a b; for c in "" 'HUB_PROVIDERS_ALLOWED="anthropic deepseek"'; do
    if [ -n "$c" ]; then conf "$c"; else rm -f hub.conf; fi
    a=$(dry --provider anthropic projects/demo) || fail "--provider anthropic"; b=$(dry projects/demo)
    assert_eq "$a" "$b" "--provider anthropic is the default command"
    echo "$a" | grep -q CLAUDE_CONFIG_DIR && fail "anthropic has a config dir prefix"
    echo "$a" | grep -qF -- "--settings '$TMPDIR/agent-settings.X'" || fail "anthropic uses the folder settings (merged with settings.local.json, story I1)"
  done
  launch projects/demo; assert_eq "$rc" "0" "anthropic launch"; assert_eq "$(calls secret)" "0" "anthropic reads no key"
  grep -qE "^trap 'rm -f \"\\\$0\" '\\\\''[^']*/agent-settings\.[A-Za-z0-9]+'\\\\'' \"\\\$R\"' EXIT$" "$SP_CAP/launcher" || fail "anthropic launcher trap (itself, its merged settings (story I1) and its session record): $(sed -n 2p "$SP_CAP/launcher")"
}

# AC31: owner rule (2026-11-09): DeepSeek only in the owner's own hubs; a client hub refuses it even when allowed
deepseek_client_hub_refused() {
  client; local out
  out=$(dry --provider deepseek projects/demo 2>&1); assert_eq "$?" "2" "client hub refuses deepseek"
  echo "$out" | grep -q "HUB_OWNED_BY_OWNER" || fail "refusal names HUB_OWNED_BY_OWNER: $out"
  echo "$out" | grep -q "ADR 0002" || fail "refusal names ADR 0002: $out"
  echo "$out" | grep -qi "training" && echo "$out" | grep -q "China" || fail "refusal gives the reason: $out"
  client 'HUB_PROVIDER=deepseek'; dry projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "client hub with HUB_PROVIDER=deepseek"
  client 'HUB_OWNED_BY_OWNER=0'; dry --provider deepseek projects/demo >/dev/null 2>&1; assert_eq "$?" "2" "HUB_OWNED_BY_OWNER=0 is a client hub"
  client; launch --provider deepseek projects/demo; assert_eq "$rc" "2" "client launch refused"
  assert_eq "$(calls secret)" "0" "a client hub never reads the deepseek key"; fake_ran && fail "client hub engine ran"
  client; dry projects/demo >/dev/null || fail "anthropic sessions still run in a client hub"
}
# AC32
deepseek_owned_hub_allowed() {
  allow; dry --provider deepseek projects/demo >/dev/null || fail "owned hub allows deepseek"
  allow 'HUB_PROVIDER=deepseek'; dry projects/demo | grep -qF "CLAUDE_CONFIG_DIR='$HUB/.local/providers/deepseek'" || fail "owned hub HUB_PROVIDER=deepseek"
}
# AC33
owned_by_owner_env_not_trusted() {
  client; local out
  out=$(HUB_OWNED_BY_OWNER=1 WORK_DRY=1 bin/work --provider deepseek projects/demo 2>&1); assert_eq "$?" "2" "env HUB_OWNED_BY_OWNER ignored"
  echo "$out" | grep -q "HUB_OWNED_BY_OWNER" || fail "env refusal names the rule: $out"
  out=$(HUB_OWNED_BY_OWNER=1 DOCTOR_OFFLINE=1 bin/doctor); echo "$out" | grep -qE "^MISSING +client hub" || fail "doctor ignores env HUB_OWNED_BY_OWNER: $out"
}
# AC34
doctor_flags_client_hub_deepseek() {
  local out; client; out=$(DOCTOR_OFFLINE=1 bin/doctor)
  echo "$out" | grep -qE "^MISSING +client hub +.*deepseek.*HUB_OWNED_BY_OWNER" || fail "doctor flags a client hub listing deepseek: $out"
  allow; DOCTOR_OFFLINE=1 bin/doctor | grep -q "client hub" && fail "owned hub flagged"
  rm -f hub.conf; DOCTOR_OFFLINE=1 bin/doctor | grep -q "client hub" && fail "a hub without deepseek flagged"
  return 0
}

# B1: an Anthropic credential or a provider switch beats apiKeyHelper; none may reach a provider session
SCRUB="ANTHROPIC_AUTH_TOKEN ANTHROPIC_API_KEY ANTHROPIC_CUSTOM_HEADERS CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY CLAUDE_CODE_OAUTH_TOKEN"
plant_value() { case "$1" in CLAUDE_CODE_USE_*) echo 1 ;; *) echo "sk-ant-FAKE-PLANT-$1" ;; esac; }
# a folder whose code lives in a separate (clean) checkout, so its own settings are only merged, never loaded as project settings
repo_folder() {  # <folder>
  local R; R="$(mktemp -d "$S/tmp/co.XXXXXX")/co"; mkdir -p "$R"; bin/new "$1" >/dev/null
  printf '| co | %s | main | Owner | none |\n' "$R" >> "$1/ACCESS.md"; echo "$R"
}
set_env_block() {  # <settings file> <KEY=VALUE...>: writes (or adds) an env block
  local f="$1"; shift; mkdir -p "$(dirname "$f")"
  python3 -c 'import json,os,sys; p=sys.argv[1]; s=json.load(open(p)) if os.path.exists(p) else {}
s.setdefault("env", {}).update(dict(a.split("=",1) for a in sys.argv[2:])); json.dump(s, open(p,"w"))' "$f" "$@"
}
# AC35
provider_env_creds_scrubbed() {
  allow; local v envs=""
  for v in $SCRUB; do envs="$envs $v=$(plant_value "$v")"; done
  rm -rf "$SP_CAP"; mkdir -p "$SP_CAP"; : > "$SP_CALLS"
  env $envs bin/work --provider deepseek projects/demo > "$S/work.out" 2>&1; rc=$?
  assert_eq "$rc" "0" "launch exit with planted credentials ($(cat "$S/work.out"))"; fake_ran || fail "the fake engine did not run"
  for v in $SCRUB; do
    grep -qx "$v" "$SP_CAP/env-names" && fail "the engine saw $v from the launching environment"
    grep -qF -- "-u $v " "$SP_CAP/launcher" || fail "the launcher does not unset $v"
  done
  grep -q "FAKE-PLANT" "$SP_CAP/argv" "$SP_CAP/settings.json" && fail "a planted value reached the engine's argv or settings"
  # the anthropic path is untouched: its own login and env are its business
  dry projects/demo | grep -q -- "env -u" && fail "the anthropic command changed"
  return 0
}
# AC36
folder_env_creds_dropped() {
  allow; local v kv="KEEP=1" m
  repo_folder projects/fenv >/dev/null
  for v in $SCRUB; do kv="$kv $v=$(plant_value "$v")"; done
  set_env_block projects/fenv/.claude/settings.json $kv
  local out; out=$(dry --provider deepseek projects/fenv 2>&1) || fail "dry run: $out"
  m="$(dry_settings "$out")"
  for v in $SCRUB; do assert_eq "$(jget "$m" "env.$v")" "<absent>" "$v dropped from the merged env (dry)"; done
  assert_eq "$(jget "$m" env.KEEP)" "1" "other folder env kept"
  launch --provider deepseek projects/fenv; assert_eq "$rc" "0" "launch exit ($(cat "$SP_CAP/work.out"))"
  for v in $SCRUB; do assert_eq "$(jget "$SP_CAP/settings.json" "env.$v")" "<absent>" "$v dropped from the merged env"; grep -qx "$v" "$SP_CAP/env-names" && fail "the engine saw $v"; done
  grep -q "FAKE-PLANT" "$SP_CAP/settings.json" && fail "a planted value is in the merged settings"
  return 0
}
# AC37
checkout_env_creds_refused() {
  allow; local R f v out
  R="$(repo_folder projects/cenv)"
  for f in settings.json settings.local.json; do
    for v in $SCRUB; do
      rm -rf "$R/.claude"; set_env_block "$R/.claude/$f" "$v=$(plant_value "$v")"
      launch --provider deepseek projects/cenv; assert_eq "$rc" "2" "$f with $v: exit"
      assert_contains "$SP_CAP/work.out" "$R/.claude/$f" "$f with $v: refusal names the file"
      assert_contains "$SP_CAP/work.out" "$v" "$f with $v: refusal names the key"
      assert_eq "$(calls secret)" "0" "$f with $v: no key read"; fake_ran && fail "$f with $v: the engine ran"
      grep -q "FAKE-PLANT" "$SP_CAP/work.out" && fail "the refusal printed the planted value"
    done
  done
  rm -rf "$R/.claude"; set_env_block "$R/.claude/settings.local.json" "KEEP=1"
  dry --provider deepseek projects/cenv >/dev/null || fail "a checkout env without credentials is accepted"
  # a folder with no repo works in its own folder: its settings are also the checkout's, so a credential there is refused
  bin/new projects/nenv >/dev/null; set_env_block projects/nenv/.claude/settings.json "ANTHROPIC_AUTH_TOKEN=$(plant_value ANTHROPIC_AUTH_TOKEN)"
  out=$(dry --provider deepseek projects/nenv 2>&1); assert_eq "$?" "2" "no-repo folder with a credential in its settings"
  echo "$out" | grep -q ANTHROPIC_AUTH_TOKEN || fail "no-repo refusal names the key: $out"
  dry projects/nenv >/dev/null || fail "the anthropic path does not check the checkout env"
}
# AC38 (M1): the helper reads the same Keychain item as the pre-check
helper_pins_hub_and_service() {
  allow 'HUB_KEYCHAIN_SERVICE=svc-conf'; rm -f "$SP_ROOT/secret-env"
  launch --provider deepseek projects/demo; assert_eq "$rc" "0" "launch exit"
  local h; h="$(jget "$SP_CAP/settings.json" apiKeyHelper)"
  assert_eq "$h" "HUB='$HUB' AGENT_KEYCHAIN_SERVICE='svc-conf' '$HUB/bin/secret' deepseek-api-key" "helper pins hub and service"
  assert_eq "$(cat "$SP_ROOT/secret-env")" "hub=$HUB svc=svc-conf" "the pre-check read hub and service"
  # the helper, run by /bin/sh from a bare environment, reads the very same item
  rm -f "$SP_ROOT/secret-env"
  env -i PATH="$PATH" SP_CALLS="$SP_CALLS" SP_ROOT="$SP_ROOT" SP_KEYFILE="$SP_KEYFILE" SP_STORED="$SP_STORED" /bin/sh -c "$h" >/dev/null || fail "helper failed"
  assert_eq "$(cat "$SP_ROOT/secret-env")" "hub=$HUB svc=svc-conf" "the helper reads the pre-check's item"
  rm -f "$SP_ROOT/secret-env"; AGENT_KEYCHAIN_SERVICE=svc-env launch --provider deepseek projects/demo; assert_eq "$rc" "0" "launch exit"
  assert_eq "$(jget "$SP_CAP/settings.json" apiKeyHelper)" "HUB='$HUB' AGENT_KEYCHAIN_SERVICE='svc-env' '$HUB/bin/secret' deepseek-api-key" "helper takes the env service"
  assert_eq "$(cat "$SP_ROOT/secret-env")" "hub=$HUB svc=svc-env" "pre-check took the env service"
}
# AC39 (M3)
merged_settings_removed_after_launch() {
  allow; launch --provider deepseek projects/demo; assert_eq "$rc" "0" "launch exit"; fake_ran || fail "the fake did not run"
  local m; m="$(cat "$SP_CAP/settings.path")"; [ -n "$m" ] || fail "no settings path captured"
  [ ! -e "$m" ] || fail "the merged settings file is still there after the launcher exited: $m"
  ls "$TMPDIR"/agent-work.* >/dev/null 2>&1 && fail "a launcher file is left: $(ls "$TMPDIR"/agent-work.*)"
  return 0
}
# AC40 (M3)
agents_no_go_refused() {
  allow; bin/new projects/agng >/dev/null; agent projects/agng a 'name: a' 'description: d'
  local out; out=$(with_lib_edit 'deepseek:agents)' env WORK_DRY=1 bin/work --provider deepseek projects/agng 2>&1); assert_eq "$?" "2" "--agents with a no-go"
  echo "$out" | grep -q "S0 item 21" || fail "agents refusal names S0: $out"
  with_lib_edit 'deepseek:agents)' env WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null || fail "a folder with no agents needs no agents go"
  dry --provider deepseek projects/agng >/dev/null || fail "lib.sh restored"
}
# AC41 (m1)
no_settings_left_behind() {
  allow; rm -f "$TMPDIR"/agent-settings.* "$TMPDIR"/agent-work.*
  dry --provider deepseek projects/demo >/dev/null || fail "dry run"
  ls "$TMPDIR"/agent-settings.* >/dev/null 2>&1 && fail "a dry run left a settings file"
  SP_OSA_FAIL=1 launch --provider deepseek projects/demo; [ "$rc" != 0 ] || fail "a failed hand-off exits non-zero"
  ls "$TMPDIR"/agent-settings.* "$TMPDIR"/agent-work.* >/dev/null 2>&1 && fail "a failed hand-off left files: $(ls "$TMPDIR")"
  SP_OSA_FAIL=1 launch projects/demo
  ls "$TMPDIR"/agent-work.* >/dev/null 2>&1 && fail "a failed anthropic hand-off left its launcher"
  return 0
}
# AC42 (m2)
hub_env_mismatch_refused() {
  allow; rm -rf "$S/hub2"; cp -R "$HUB" "$S/hub2"; local out
  out=$(HUB="$S/hub2" WORK_DRY=1 "$HUB/bin/work" --provider deepseek projects/demo 2>&1); assert_eq "$?" "2" "HUB from another hub"
  echo "$out" | grep -q "HUB=" || fail "refusal names HUB: $out"
  HUB="$(cd "$HUB" && pwd -P)" WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null || fail "the same hub by its real path"
  env -u HUB WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null || fail "HUB unset"
  rm -rf "$S/hub2"
}
# AC43 (m3)
owner_only_default_refuses() {
  . bin/lib.sh; local p; for p in kimi qwen; do assert_eq "$(provider_field "$p" owner_only)" "1" "$p is owner-only until a client approves it"; done
  client; local out
  out=$(with_lib_edit 'deepseek:owner_only)' env WORK_DRY=1 bin/work --provider deepseek projects/demo 2>&1); assert_eq "$?" "2" "no owner_only value refuses in a client hub"
  echo "$out" | grep -q "HUB_OWNED_BY_OWNER" || fail "refusal names HUB_OWNED_BY_OWNER: $out"
  allow; with_lib_edit 'deepseek:owner_only)' env WORK_DRY=1 bin/work --provider deepseek projects/demo >/dev/null || fail "an owned hub still runs"
}
# AC44 (m4)
config_dir_symlink_refused() {
  allow; local fake="$S/fake-dot-claude" P="$HUB/.local/providers"
  rm -rf "$fake"; mkdir -p "$fake" "$P"; rm -rf "$P/deepseek"; ln -s "$fake" "$P/deepseek"
  launch --provider deepseek projects/demo; assert_eq "$rc" "2" "config dir symlinked out"
  assert_contains "$SP_CAP/work.out" "outside" "refusal says why"; fake_ran && fail "engine ran"; assert_eq "$(calls secret)" "0" "no key read"
  rm -f "$P/deepseek"; mkdir -p "$P/deepseek"; rm -rf "$P/deepseek/projects"; ln -s "$fake" "$P/deepseek/projects"
  launch --provider deepseek projects/demo; assert_eq "$rc" "2" "projects symlinked out"
  rm -f "$P/deepseek/projects"; mv "$HUB/.local" "$S/real-local"; ln -s "$fake" "$HUB/.local"
  launch --provider deepseek projects/demo; assert_eq "$rc" "2" ".local symlinked out"
  rm -f "$HUB/.local"; mv "$S/real-local" "$HUB/.local"
  assert_eq "$(ls -A "$fake")" "" "nothing was written to the fake ~/.claude"
  launch --provider deepseek projects/demo; assert_eq "$rc" "0" "a real config dir runs"
}
# --- story SP2: Kimi and Qwen behind Claude Code; Muse dropped ---
KIMI_URL="https://api.moonshot.ai/anthropic"; QWEN_URL="https://dashscope-intl.aliyuncs.com/apps/anthropic"
# with_lib_go <provider> <cmd...>: run cmd against a hub whose lib.sh gives <provider> a go for focus (the line a
# spike's go verdict would add), so the mechanism can be shown before any verdict exists
with_lib_go() {
  local p="$1"; shift
  awk -v p="$p" '{print} f && /case "\$1:\$2" in/ {print "    " p ":focus) return 0 ;;"; f=0} /^provider_feature_go\(\) \{/ {f=1}' "$S/lib.sh.orig" > bin/lib.sh
  grep -q "^    $p:focus) return 0 ;;" bin/lib.sh || fail "could not add a $p go line"
  "$@"; local r=$?; cp "$S/lib.sh.orig" bin/lib.sh; return $r
}
# SP2 AC1
kimi_qwen_rows() {
  . bin/lib.sh; local p f u hits
  assert_eq "$(providers)" "deepseek kimi qwen glm minimax openrouter ollama" "the provider rows"
  assert_eq "$(provider_field kimi base_url)" "$KIMI_URL" "kimi base URL (Moonshot's international Claude Code guide)"
  assert_eq "$(provider_field qwen base_url)" "$QWEN_URL" "qwen base URL (Model Studio, Singapore, pay-as-you-go)"
  assert_eq "$(provider_field kimi secret)" "kimi-api-key" "kimi secret name"
  assert_eq "$(provider_field qwen secret)" "qwen-api-key" "qwen secret name"
  for p in kimi qwen; do
    for f in label model opus sonnet haiku small terms; do [ -n "$(provider_field "$p" "$f")" ] || fail "$p has no $f"; done
    assert_eq "$(provider_field "$p" owner_only)" "1" "$p is owner-only"
    u="$(provider_field "$p" base_url)"
    hits="$(grep -rlF -- "$u" "$REPO/bin" "$REPO/templates" | grep -vxF "$REPO/bin/lib.sh")"
    [ -z "$hits" ] || fail "$p's base URL is outside bin/lib.sh: $hits"
  done
}
# SP2 AC2
kimi_qwen_dry_run() {
  conf 'HUB_PROVIDERS_ALLOWED="anthropic kimi qwen"' 'HUB_OWNED_BY_OWNER=1'
  local p out m want got
  for p in kimi qwen; do
    : > "$SP_CALLS"
    out=$(with_lib_go "$p" dry --provider "$p" projects/demo 2>&1) || fail "$p dry run with a go: $out"
    echo "$out" | grep -qF "AGENT_FOLDER='projects/demo' CLAUDE_CONFIG_DIR='$HUB/.local/providers/$p' claude --settings '" || fail "$p config dir prefix: $out"
    m="$(dry_settings "$out")"
    case "$p" in
      kimi) want="ANTHROPIC_BASE_URL=$KIMI_URL ANTHROPIC_DEFAULT_FABLE_MODEL=kimi-k3 ANTHROPIC_DEFAULT_HAIKU_MODEL=kimi-k3 ANTHROPIC_DEFAULT_OPUS_MODEL=kimi-k3 ANTHROPIC_DEFAULT_SONNET_MODEL=kimi-k3 ANTHROPIC_MODEL=kimi-k3 ANTHROPIC_SMALL_FAST_MODEL=kimi-k3" ;;
      qwen) want="ANTHROPIC_BASE_URL=$QWEN_URL ANTHROPIC_DEFAULT_FABLE_MODEL=qwen3.7-max ANTHROPIC_DEFAULT_HAIKU_MODEL=qwen3.6-flash ANTHROPIC_DEFAULT_OPUS_MODEL=qwen3.7-max ANTHROPIC_DEFAULT_SONNET_MODEL=qwen3.7-max ANTHROPIC_MODEL=qwen3.7-max ANTHROPIC_SMALL_FAST_MODEL=qwen3.6-flash" ;;
    esac
    got="$(python3 -c 'import json, sys; e = json.load(open(sys.argv[1]))["env"]; print(" ".join("%s=%s" % (k, e[k]) for k in sorted(e) if k.startswith("ANTHROPIC_")))' "$m")"
    assert_eq "$got" "$want" "$p sets exactly its own ANTHROPIC_ variables (no key, no token)"
    assert_eq "$(jget "$m" env.CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC)" "1" "$p nonessential traffic off"
    assert_eq "$(jget "$m" env.CLAUDE_CODE_SUBPROCESS_ENV_SCRUB)" "1" "$p subprocess env scrub"
    grep -q CLAUDE_CODE_SUBAGENT_MODEL "$m" && fail "$p subagent model set"
    assert_eq "$(jget "$m" apiKeyHelper)" "HUB='$HUB' AGENT_KEYCHAIN_SERVICE='$(. bin/lib.sh; keychain_service)' '$HUB/bin/secret' $p-api-key" "$p key only through apiKeyHelper"
    printf '%s' "$out" | grep -qF -- "$KEY" && fail "the key is in $p's dry-run output"
    assert_eq "$(calls secret)" "0" "a $p dry run never reads the key"
  done
  echo kimi-api-key > "$SP_STORED"; with_lib_go kimi launch --provider kimi projects/demo; echo deepseek-api-key > "$SP_STORED"
  assert_eq "$rc" "0" "kimi launch with a go ($(cat "$S/work.out"))"
  assert_eq "$(cat "$SP_CAP/env-has-key")" "no" "the kimi key is not in the engine's environment"
  assert_eq "$(jget "$SP_CAP/settings.json" apiKeyHelper | sed 's/.* //')" "kimi-api-key" "the launched session reads kimi-api-key through apiKeyHelper"
}
# SP2 AC3 and AC7: no live spike has run, so every feature is a no-go, as engines.md records
kimi_qwen_feature_go() {
  . bin/lib.sh; local p f out row
  for p in kimi qwen; do
    for f in focus agents delegation effort remote; do provider_feature_go "$p" "$f" && fail "$p has a go for $f without a spike verdict"; done
    row="$(grep -E "^\| $p \|" "$REPO/.ade/context/engines.md")"; [ -n "$row" ] || fail "engines.md has no $p verdict row"
    printf '%s\n' "$row" | grep -qi "go\*\*\|\*\*go" && fail "engines.md records a go for $p: $row"
  done
  conf 'HUB_PROVIDERS_ALLOWED="anthropic kimi qwen"' 'HUB_OWNED_BY_OWNER=1'
  for p in kimi qwen; do
    out=$(dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$p focus is a no-go"
    echo "$out" | grep -qF "$(provider_no_go_reason "$p" focus)" || fail "$p refusal gives provider_no_go_reason: $out"
  done
  launch --provider qwen projects/demo; assert_eq "$rc" "2" "qwen launch refused"
  assert_eq "$(calls secret)" "0" "a no-go provider never reads a key"; fake_ran && fail "qwen engine ran"
  # a client hub: refused for the owner rule, with each vendor's own reason (not DeepSeek's)
  conf 'HUB_PROVIDERS_ALLOWED="anthropic kimi qwen"'
  for p in kimi qwen; do
    out=$(unset HUB_OWNED_BY_OWNER; provider_hub_refusal "$p"); echo "$out" | grep -q "HUB_OWNED_BY_OWNER" || fail "$p client refusal: $out"
    echo "$out" | grep -qF "$(provider_field "$p" terms)" || fail "$p client refusal gives its own terms: $out"
    echo "$out" | grep -q "People's Republic" && fail "$p refusal repeats DeepSeek's terms: $out"
  done
  return 0
}
# --- story SP4: GLM (Z.ai) and MiniMax behind Claude Code ---
GLM_URL="https://api.z.ai/api/anthropic"; MINIMAX_URL="https://api.minimax.io/anthropic"
# SP4 AC1
glm_minimax_rows() {
  . bin/lib.sh; local p f u hits
  for p in glm minimax; do providers | tr ' ' '\n' | grep -qx "$p" || fail "providers lacks $p"; done
  assert_eq "$(provider_field glm base_url)" "$GLM_URL" "glm base URL (Z.ai's Claude Code guide)"
  assert_eq "$(provider_field minimax base_url)" "$MINIMAX_URL" "minimax base URL (MiniMax's Claude Code guide)"
  for p in glm minimax; do
    assert_eq "$(provider_field "$p" secret)" "$p-api-key" "$p secret name"
    for f in label model opus sonnet haiku small terms; do [ -n "$(provider_field "$p" "$f")" ] || fail "$p has no $f"; done
    assert_eq "$(provider_field "$p" owner_only)" "1" "$p is owner-only"
    u="$(provider_field "$p" base_url)"
    hits="$(grep -rlF -- "$u" "$REPO/bin" "$REPO/templates" | grep -vxF "$REPO/bin/lib.sh")"
    [ -z "$hits" ] || fail "$p's base URL is outside bin/lib.sh: $hits"
  done
  provider_field glm terms | grep -qF "generally processed in Singapore" || fail "glm terms say what Z.ai's policy says: $(provider_field glm terms)"
}
# SP4 AC2 (the model ids: engines.md, "GLM and MiniMax"; Claude Code never sends a [1m] suffix, so no row carries one)
glm_minimax_dry_run() {
  conf 'HUB_PROVIDERS_ALLOWED="anthropic glm minimax"' 'HUB_OWNED_BY_OWNER=1'
  local p out m want got
  for p in glm minimax; do
    : > "$SP_CALLS"
    out=$(with_lib_go "$p" dry --provider "$p" projects/demo 2>&1) || fail "$p dry run with a go: $out"
    echo "$out" | grep -qF "AGENT_FOLDER='projects/demo' CLAUDE_CONFIG_DIR='$HUB/.local/providers/$p' claude --settings '" || fail "$p config dir prefix: $out"
    m="$(dry_settings "$out")"
    case "$p" in
      glm) want="ANTHROPIC_BASE_URL=$GLM_URL ANTHROPIC_DEFAULT_FABLE_MODEL=glm-5.4 ANTHROPIC_DEFAULT_HAIKU_MODEL=glm-5.3-flash ANTHROPIC_DEFAULT_OPUS_MODEL=glm-5.4 ANTHROPIC_DEFAULT_SONNET_MODEL=glm-5.4 ANTHROPIC_MODEL=glm-5.4 ANTHROPIC_SMALL_FAST_MODEL=glm-5.3-flash" ;;
      minimax) want="ANTHROPIC_BASE_URL=$MINIMAX_URL ANTHROPIC_DEFAULT_FABLE_MODEL=MiniMax-M4 ANTHROPIC_DEFAULT_HAIKU_MODEL=MiniMax-M4 ANTHROPIC_DEFAULT_OPUS_MODEL=MiniMax-M4 ANTHROPIC_DEFAULT_SONNET_MODEL=MiniMax-M4 ANTHROPIC_MODEL=MiniMax-M4 ANTHROPIC_SMALL_FAST_MODEL=MiniMax-M4" ;;
    esac
    got="$(python3 -c 'import json, sys; e = json.load(open(sys.argv[1]))["env"]; print(" ".join("%s=%s" % (k, e[k]) for k in sorted(e) if k.startswith("ANTHROPIC_")))' "$m")"
    assert_eq "$got" "$want" "$p sets exactly its own ANTHROPIC_ variables (no key, no token)"
    assert_eq "$(jget "$m" env.CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC)" "1" "$p nonessential traffic off"
    assert_eq "$(jget "$m" env.CLAUDE_CODE_SUBPROCESS_ENV_SCRUB)" "1" "$p subprocess env scrub"
    grep -q CLAUDE_CODE_SUBAGENT_MODEL "$m" && fail "$p subagent model set"
    assert_eq "$(jget "$m" apiKeyHelper)" "HUB='$HUB' AGENT_KEYCHAIN_SERVICE='$(. bin/lib.sh; keychain_service)' '$HUB/bin/secret' $p-api-key" "$p key only through apiKeyHelper"
    printf '%s' "$out" | grep -qF -- "$KEY" && fail "the key is in $p's dry-run output"
    assert_eq "$(calls secret)" "0" "a $p dry run never reads the key"
    echo "$p-api-key" > "$SP_STORED"; with_lib_go "$p" launch --provider "$p" projects/demo; echo deepseek-api-key > "$SP_STORED"
    assert_eq "$rc" "0" "$p launch with a go ($(cat "$S/work.out"))"
    assert_eq "$(cat "$SP_CAP/env-has-key")" "no" "the $p key is not in the engine's environment"
    assert_eq "$(jget "$SP_CAP/settings.json" apiKeyHelper | sed 's/.* //')" "$p-api-key" "the launched session reads $p-api-key through apiKeyHelper"
  done
}
# SP4 AC3: no live run yet, so every feature is a no-go, as engines.md records
glm_minimax_no_go() {
  . bin/lib.sh; local p f out row
  for p in glm minimax; do
    for f in focus agents delegation effort remote; do provider_feature_go "$p" "$f" && fail "$p has a go for $f without a spike verdict"; done
    row="$(grep -E "^\| $p \|" "$REPO/.ade/context/engines.md")"; [ -n "$row" ] || fail "engines.md has no $p verdict row"
    printf '%s\n' "$row" | grep -qi "go\*\*\|\*\*go" && fail "engines.md records a go for $p: $row"
  done
  bin/new projects/gmng >/dev/null; agent projects/gmng a 'name: a' 'description: d'
  for p in glm minimax; do
    conf 'HUB_PROVIDERS_ALLOWED="anthropic glm minimax"' 'HUB_OWNED_BY_OWNER=1' "HUB_ROLE_X=$p:sonnet"
    out=$(dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$p focus is a no-go"
    echo "$out" | grep -qF "$(provider_no_go_reason "$p" focus)" || fail "$p focus refusal gives provider_no_go_reason: $out"
    # effort and agents are asked only once focus is a go
    out=$(with_lib_go "$p" dry --provider "$p" --effort high projects/demo 2>&1); assert_eq "$?" "2" "$p effort is a no-go"
    echo "$out" | grep -qF "$(provider_no_go_reason "$p" effort)" || fail "$p effort refusal: $out"
    out=$(with_lib_go "$p" dry --provider "$p" projects/gmng 2>&1); assert_eq "$?" "2" "$p agents is a no-go"
    echo "$out" | grep -qF "$(provider_no_go_reason "$p" agents)" || fail "$p agents refusal: $out"
    out=$(with_lib_go "$p" dry --provider "$p" projects/demo 2>&1); echo "$out" | grep -q -- "--remote-control" && fail "$p session has Remote Control: $out"
    : > "$SP_CALLS"; rm -rf "$SP_CAP"
    out=$(echo task | bin/agent --role x --folder projects/demo 2>&1); assert_eq "$?" "2" "$p delegation is a no-go"
    echo "$out" | grep -qF "$(provider_no_go_reason "$p" delegation)" || fail "$p delegation refusal: $out"
    assert_eq "$(calls secret)" "0" "a refused $p delegation never reads a key"; fake_ran && fail "$p engine ran for a role"
    launch --provider "$p" projects/demo; assert_eq "$rc" "2" "$p launch refused"
    assert_eq "$(calls secret)" "0" "a no-go provider never reads a key"; fake_ran && fail "$p engine ran"
    # a client hub: refused for the owner rule, with the row's own terms, go or no go
    conf 'HUB_PROVIDERS_ALLOWED="anthropic glm minimax"'
    out=$(with_lib_go "$p" dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "a client hub refuses $p"
    echo "$out" | grep -q "HUB_OWNED_BY_OWNER" || fail "$p client refusal names the owner rule: $out"
    echo "$out" | grep -qF "$(provider_field "$p" terms)" || fail "$p client refusal gives its own terms: $out"
    # and a role's run (candidate_refusal), which has its own call of the same rule
    conf 'HUB_PROVIDERS_ALLOWED="anthropic glm minimax"' "HUB_ROLE_X=$p:sonnet"; : > "$SP_CALLS"; rm -rf "$SP_CAP"
    out=$(echo task | bin/agent --role x --folder projects/demo 2>&1); assert_eq "$?" "2" "a client hub refuses a $p role"
    echo "$out" | grep -q "HUB_OWNED_BY_OWNER" || fail "$p role refusal names the owner rule: $out"
    echo "$out" | grep -qF "$(provider_field "$p" terms)" || fail "$p role refusal gives the row's terms: $out"
    assert_eq "$(calls secret)" "0" "a refused $p role never reads a key"; fake_ran && fail "$p engine ran for a role in a client hub"
  done
  # doctor names a missing key, and says that nothing can use it while the row has no go; a provider in use gets no such note
  conf 'HUB_PROVIDERS_ALLOWED="anthropic deepseek glm minimax"' 'HUB_OWNED_BY_OWNER=1'; : > "$SP_STORED"; cp "$S/secret.real" bin/secret
  out=$(DOCTOR_OFFLINE=1 bin/doctor); cp "$S/secret" bin/secret; echo deepseek-api-key > "$SP_STORED"
  for p in glm minimax; do echo "$out" | grep -E "^MISSING .*$p-api-key" | grep -q "nothing can use it yet" || fail "doctor asks for a $p key nothing can use: $out"; done
  echo "$out" | grep -E "^MISSING .*deepseek-api-key" | grep -q "nothing can use it yet" && fail "deepseek is in use: $out"
  return 0
}
# SP2 AC6, SP4 AC6 (GLM came back with SP4; Muse stays dropped)
muse_gone() {
  . bin/lib.sh; local out hits p
  providers | tr ' ' '\n' | grep -qx muse && fail "muse row"
  provider_field muse base_url >/dev/null && fail "muse base_url"
  grep -qE '^ *muse:' bin/lib.sh && fail "muse case in lib.sh"
  conf 'HUB_PROVIDERS_ALLOWED="anthropic muse"' 'HUB_OWNED_BY_OWNER=1'
  out=$(dry --provider muse projects/demo 2>&1); assert_eq "$?" "2" "muse is an unknown provider"
  echo "$out" | grep -qF "no provider 'muse' in bin/lib.sh" || fail "muse refusal says there is no such provider: $out"
  # no Muse in the code, the hub templates, the docs or the contracts (dated stories, journals and ADRs keep history).
  # One exception, story K4 (review F1 (a), owner 2026-12-06): bin/keys refuses muse as a name for a key of your
  # own, because ade-cli still reads "<name> stored" as its provider key. Only these exact lines may name it; any
  # other line that does, or a change to one of these, fails.
  cat > "$S/k4.allowed" <<'K4'
bin/keys:  # nor a name ade reads as an AI tool's key in this list (ade-cli KEYS_ASKED/KEY_PROVIDERS still hold muse)
bin/keys:  for t in $(key_tools) muse; do [ "$1" != "$t" ] && [ "$1" != "$(key_secret "$t")" ] || return 1; done
.ade/context/hub-interface.md:  starts with a tool's name, so `^<tool> +stored` matches tools only. The rule also refuses `muse`: ade-cli
K4
  hits="$(cd "$REPO" && grep -riE 'muse|meta-model' bin templates personas README.md docs/*.md .ade/context/*.md 2>/dev/null |
    grep -vxF -f "$S/k4.allowed")"
  [ -z "$hits" ] || fail "Muse is still named in: $hits"
  in_a_hub && return 0
  for p in DeepSeek Kimi Qwen GLM MiniMax OpenRouter Ollama; do readme_section | grep -qF "$p" || fail "README provider section lacks $p"; done
}
# SP4 AC7: every row is in the contract's Ids and in each list of key tools a person reads
providers_documented() {
  . bin/lib.sh; local f p l
  f="$(awk '/^## Ids/{p=1; next} /^## /{p=0} p' "$REPO/.ade/context/providers.md")"
  for p in anthropic $(providers); do printf '%s' "$f" | grep -qF "\`$p\`" || fail "providers.md Ids lacks $p: $f"; done
  in_a_hub && return 0   # the template's READMEs (story H4)
  for l in "$(grep -F "store a tool's key from a hidden prompt (" "$REPO/README.md")" "$(awk '/An AI tool.s key \(/{p=1} p{printf "%s ", $0} p && /\)/{exit}' "$REPO/README.md")" \
    "$(grep -F "the AI tools' keys (" "$REPO/templates/hub/README.md")"; do
    [ -n "$l" ] || fail "a README key list is gone"
    for p in $(providers); do printf '%s' "$l" | grep -qE "[(, ]$p[,)]" || fail "a README key list lacks $p: $l"; done
  done
}
# SP4 AC8
glm_minimax_recorded() {
  local a e; a="$(tr '\n' ' ' < "$REPO/.ade/context/decisions/0002-providers-and-engines.md" | tr -s ' ')"
  printf '%s' "$a" | grep -qF "GLM and MiniMax added, owner-only, off until tested (owner, 2026-12-08); GLM's 2026-11-29 drop reversed" || fail "ADR 0002 lacks the owner's decision"
  e="$(awk '/^## GLM and MiniMax/{p=1; print; next} /^## /{p=0} p' "$REPO/.ade/context/engines.md")"; [ -n "$e" ] || fail "engines.md has no GLM and MiniMax section"
  local w; for w in "$GLM_URL" "$MINIMAX_URL" ANTHROPIC_AUTH_TOKEN 'glm-5.4[1m]' 'MiniMax-M4[1m]' CLAUDE_CODE_AUTO_COMPACT_WINDOW "Claude Code 2.1.346" \
    "Key shape" "could not be read" "| 2026-12-14 | glm |" "| 2026-12-14 | minimax |" "bin/keys set glm" "bin/keys set minimax"; do
    printf '%s\n' "$e" | grep -qF -- "$w" || fail "engines.md's GLM and MiniMax section lacks [$w]"; done
}
# --- story SP5: OpenRouter and Ollama behind Claude Code; the rows carry no model id, hub.conf does ---
OR_URL="https://openrouter.ai/api"; OL_URL="http://127.0.0.1:11434"; OR_ID="anthropic/claude-sonnet-4.5"; OL_ID="qwen3-coder:30b"
or_conf() { conf 'HUB_PROVIDERS_ALLOWED="anthropic openrouter ollama"' 'HUB_OWNED_BY_OWNER=1' "$@"; }
# with_go <provider> <cmd...>: run cmd against a hub whose lib.sh gives <provider> a go for every feature but remote
with_go() {
  local p="$1"; shift
  awk -v p="$p" '{print} f && /case "\$1:\$2" in/ {print "    " p ":focus|" p ":agents|" p ":delegation|" p ":effort) return 0 ;;"; f=0} /^provider_feature_go\(\) \{/ {f=1}' "$S/lib.sh.orig" > bin/lib.sh
  grep -q "^    $p:focus|" bin/lib.sh || fail "could not add $p's go lines"
  "$@"; local r=$?; cp "$S/lib.sh.orig" bin/lib.sh; return $r
}
role() { echo task | bin/agent --role x --folder projects/demo 2>&1; }   # HUB_ROLE_X names the candidate
refusal() { ( . bin/lib.sh; candidate_refusal "$1" ) 2>&1; }              # what bin/agent and bin/roles ask
env_of() { python3 -c 'import json, sys; e = json.load(open(sys.argv[1]))["env"]; print(" ".join("%s=%s" % (k, e[k]) for k in sorted(e) if k.startswith("ANTHROPIC_")))' "$1"; }
# SP5 AC1
sp5_rows() {
  . bin/lib.sh; local p f u m
  for p in openrouter ollama; do
    providers | tr ' ' '\n' | grep -qx "$p" || fail "providers lacks $p"
    assert_eq "$(provider_field "$p" owner_only)" "1" "$p is owner-only"
    for f in label terms any_model; do [ -n "$(provider_field "$p" "$f")" ] || fail "$p has no $f"; done
    for f in focus agents delegation effort remote; do provider_feature_go "$p" "$f" && fail "$p has a go for $f without a live run"; done
  done
  assert_eq "$(provider_field openrouter base_url)" "$OR_URL" "openrouter base URL"
  assert_eq "$(provider_field openrouter secret)" "openrouter-api-key" "openrouter secret name"
  assert_eq "$(provider_field ollama base_url)" "$OL_URL" "ollama base URL"
  provider_field ollama secret >/dev/null && fail "ollama has a secret name"
  [ -n "$(provider_field ollama key_fixed)" ] || fail "ollama has no key_fixed"
  provider_field openrouter key_fixed >/dev/null && fail "openrouter has a key_fixed"
  for u in "$OR_URL" "$OL_URL"; do
    assert_eq "$(grep -rhF -- "$u" "$REPO/bin" "$REPO/templates" | grep -c .)" "1" "$u is written once"
    grep -qF -- "$u" "$REPO/bin/lib.sh" || fail "$u is not in bin/lib.sh"
  done
  or_conf 'HUB_OLLAMA_BASE_URL=https://conf.example.invalid' 'HUB_OPENROUTER_BASE_URL=https://conf.example.invalid' "HUB_OLLAMA_MODEL=$OL_ID" "HUB_OPENROUTER_MODEL=$OR_ID"
  for p in openrouter ollama; do
    m="$(dry_settings "$(HUB_OLLAMA_BASE_URL=https://env.example.invalid HUB_OPENROUTER_BASE_URL=https://env.example.invalid with_go "$p" dry --provider "$p" projects/demo)")"
    assert_eq "$(jget "$m" env.ANTHROPIC_BASE_URL)" "$(provider_field "$p" base_url)" "$p: the base URL comes only from the table"
    grep -q example.invalid "$m" && fail "$p: an override reached the settings"
  done
  return 0
}
# SP5 AC2
any_model_pattern() {
  or_conf; unset HUB_OPENROUTER_MODEL HUB_OPENROUTER_SMALL_MODEL HUB_OLLAMA_MODEL HUB_OLLAMA_SMALL_MODEL; . bin/lib.sh
  local id out x100 p m s c nl=$'a/b\nANTHROPIC_BASE_URL=http://evil'; x100="$(printf 'x%.0s' $(seq 100))"
  for id in anthropic/claude-sonnet-4.5 deepseek/deepseek-chat:free meta-llama/llama-3.3-70b-instruct:free openai/gpt-5 "a/${x100:2}"; do
    provider_model_ok openrouter "$id" || fail "openrouter refused $id"; done
  for id in qwen3-coder:30b llama3.2 gpt-oss:20b "$x100"; do provider_model_ok ollama "$id" || fail "ollama refused $id"; done
  for id in "" a llama3.2 a/ /b a/b/c a/b: a/:t "a/b c" " a/b" 'a/b=c' 'a/b"c' "a/b'c" 'a/b$x' 'a/b;x' 'a/b`x`' 'a/b\x' 'a/b#c' ../b a/.. a/b..c 'a/b[1m]' \
    "$nl" $'a/b\n' $'a/b\r' 'é/b' 'a/é' "a/${x100:1}"; do
    provider_model_ok openrouter "$id" && fail "openrouter accepted [$id]"; done
  for id in "" a/b "a b" 'a=b' 'a"b' "a'b" 'a$b' 'a;b' 'a`b`' 'a\b' 'a#b' a: :b a:b:c .. a..b $'a\nB=1' $'a\n' $'a\r' 'é' "x$x100"; do
    provider_model_ok ollama "$id" && fail "ollama accepted [$id]"; done
  # the whole path: a hub.conf id with a newline stops bin/work, and is not repeated
  or_conf "HUB_OPENROUTER_MODEL=\$'a/b\\nANTHROPIC_BASE_URL=http://evil.example.invalid'"
  out=$(with_go openrouter dry --provider openrouter projects/demo 2>&1); assert_eq "$?" "2" "a newline id from hub.conf: $out"
  printf '%s' "$out" | grep -q HUB_OPENROUTER_MODEL || fail "the refusal does not name the setting: $out"
  printf '%s' "$out" | grep -q evil && fail "the id reached the output: $out"
  out=$(with_go openrouter dry --provider openrouter --model 'a b' projects/demo 2>&1); assert_eq "$?" "2" "a bad --model"
  printf '%s' "$out" | grep -q evil && fail "a bad --model printed the hub.conf id: $out"
  # the choke point on its own: the main, small and slot ids, for every row; a good id is written
  ids() { ( HUB_OPENROUTER_MODEL="$4"; printf '{}' > "$S/src.json"; rm -f "$S/dst.json"; provider_settings_write "$S/src.json" "$S/dst.json" "$1" "$2" "$3" ) 2>"$S/ids.err"; }
  ids openrouter a/b a/b a/b || fail "a good id is refused: $(cat "$S/ids.err")"; [ -s "$S/dst.json" ] || fail "no settings for a good id"
  for id in "openrouter|$nl|a/b|a/b" "openrouter|a/b|$nl|a/b" "openrouter|a/b|a/b|$nl" "openrouter||a/b|a/b" "deepseek|$nl|deepseek-flash|a/b"; do
    IFS='|' read -r -d '' p m s c <<< "$id"; ids "$p" "$m" "$s" "${c%$'\n'}"; assert_eq "$?" "2" "provider_settings_write refuses [$id]"
    [ ! -e "$S/dst.json" ] || fail "a settings file was written for [$id]"; grep -q evil "$S/ids.err" && fail "the refusal repeats the id"
  done
  return 0
}
# SP5 AC3
openrouter_dry_run() {
  or_conf "HUB_OPENROUTER_MODEL=$OR_ID"; : > "$SP_CALLS"; local out m k
  out=$(with_go openrouter dry --provider openrouter projects/demo 2>&1) || fail "dry run failed: $out"
  echo "$out" | grep -qF "AGENT_FOLDER='projects/demo' CLAUDE_CONFIG_DIR='$HUB/.local/providers/openrouter' claude --settings '" || fail "config dir prefix: $out"
  m="$(dry_settings "$out")"
  assert_eq "$(env_of "$m")" "ANTHROPIC_BASE_URL=$OR_URL ANTHROPIC_DEFAULT_FABLE_MODEL=$OR_ID ANTHROPIC_DEFAULT_HAIKU_MODEL=$OR_ID ANTHROPIC_DEFAULT_OPUS_MODEL=$OR_ID ANTHROPIC_DEFAULT_SONNET_MODEL=$OR_ID ANTHROPIC_MODEL=$OR_ID ANTHROPIC_SMALL_FAST_MODEL=$OR_ID" \
    "exactly the provider's ANTHROPIC_ variables (no key, no token, no header)"
  assert_eq "$(jget "$m" env.CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC)" "1" "nonessential traffic off"
  assert_eq "$(jget "$m" env.CLAUDE_CODE_SUBPROCESS_ENV_SCRUB)" "1" "subprocess env scrub"
  assert_eq "$(jget "$m" apiKeyHelper)" "HUB='$HUB' AGENT_KEYCHAIN_SERVICE='$(. bin/lib.sh; keychain_service)' '$HUB/bin/secret' openrouter-api-key" "the key comes only through apiKeyHelper"
  assert_eq "$(calls secret)" "0" "a dry run never reads the key"; printf '%s' "$out" | grep -qF -- "$KEY" && fail "the key is in the dry-run output"
  or_conf "HUB_OPENROUTER_MODEL=$OR_ID" 'HUB_OPENROUTER_SMALL_MODEL=google/gemini-2.5-flash'
  m="$(dry_settings "$(with_go openrouter dry --provider openrouter projects/demo)")"
  assert_eq "$(jget "$m" env.ANTHROPIC_SMALL_FAST_MODEL)" "google/gemini-2.5-flash" "the small slot"
  for k in ANTHROPIC_MODEL ANTHROPIC_DEFAULT_HAIKU_MODEL; do assert_eq "$(jget "$m" env.$k)" "$OR_ID" "$k follows the main id"; done
  # launch checks every file it captured, and the engine's argv, for the key
  echo openrouter-api-key > "$SP_STORED"; with_go openrouter launch --provider openrouter projects/demo; echo deepseek-api-key > "$SP_STORED"
  assert_eq "$rc" "0" "launch ($(cat "$S/work.out"))"; fake_ran || fail "no engine ran"
  assert_eq "$(calls secret)" "1" "the key is read once"; assert_eq "$(cat "$SP_CAP/env-has-key")" "no" "the key is not in the engine's environment"
  export SP_SECRET_MODE=fail; with_go openrouter launch --provider openrouter projects/demo; unset SP_SECRET_MODE
  assert_eq "$rc" "1" "no key, no session"; fake_ran && fail "the engine ran with no key"
  return 0
}
# SP5 AC4
ollama_fixed_key() {
  or_conf "HUB_OLLAMA_MODEL=$OL_ID" "HUB_ROLE_X=ollama:sonnet"; : > "$SP_STORED"; : > "$SP_CALLS"; local m
  m="$(dry_settings "$(with_go ollama dry --provider ollama projects/demo)")"
  assert_eq "$(jget "$m" apiKeyHelper)" "echo ollama" "a fixed word, no store"
  assert_eq "$(env_of "$m")" "ANTHROPIC_BASE_URL=$OL_URL ANTHROPIC_DEFAULT_FABLE_MODEL=$OL_ID ANTHROPIC_DEFAULT_HAIKU_MODEL=$OL_ID ANTHROPIC_DEFAULT_OPUS_MODEL=$OL_ID ANTHROPIC_DEFAULT_SONNET_MODEL=$OL_ID ANTHROPIC_MODEL=$OL_ID ANTHROPIC_SMALL_FAST_MODEL=$OL_ID" \
    "exactly the provider's ANTHROPIC_ variables, no Anthropic credential"
  assert_eq "$(jget "$m" env.CLAUDE_CODE_OAUTH_TOKEN)" "<absent>" "no login token"
  with_go ollama launch --provider ollama projects/demo; assert_eq "$rc" "0" "launch with no key stored ($(cat "$S/work.out"))"; fake_ran || fail "no engine ran"
  assert_eq "$(jget "$SP_CAP/settings.json" apiKeyHelper)" "echo ollama" "the launched session's helper"
  ( . bin/lib.sh; provider_key_ok ollama ) || fail "provider_key_ok refuses the fixed word"
  assert_eq "$(with_go ollama refusal ollama:sonnet)" "" "a role needs no key either"
  with_go ollama bin/roles | grep -qE '^x +ollama:sonnet' || fail "bin/roles does not pick ollama: $(with_go ollama bin/roles)"
  assert_eq "$(calls secret)" "0" "no bin/secret call"; assert_eq "$(calls security)" "0" "no Keychain call"
  echo deepseek-api-key > "$SP_STORED"
}
# SP5: a row with neither a key nor a fixed word is refused everywhere (Claude Code would send its own login instead)
cut_row() {   # <provider> <sed expression>: run under with_go, so only the missing key can refuse it
  local out mode
  sed -i.bak "$2" bin/lib.sh && rm -f bin/lib.sh.bak; grep -q "^ *$1:$3" bin/lib.sh && fail "the $1 row was not edited"
  ( . bin/lib.sh; provider_key_ok "$1" ) && fail "$1: provider_key_ok passes with neither"
  launch --provider "$1" projects/demo; [ "$rc" != 0 ] || fail "$1: bin/work launched with neither"; fake_ran && fail "$1: the engine ran with neither"
  out=$(dry --provider "$1" projects/demo 2>&1); assert_eq "$?" "2" "$1: no settings with neither: $out"
  for mode in has read; do [ -n "$( . bin/lib.sh; candidate_refusal "$1:sonnet" "" "$mode" )" ] || fail "$1: candidate_refusal ($mode) passes with neither"; done
  out=$(role); assert_eq "$?" "2" "$1: bin/agent with neither: $out"
  printf '%s' "$out" | grep -q "neither a key name nor a fixed word" || fail "$1: the role's refusal says why: $out"
  ( . bin/lib.sh; printf '{}' > "$S/src.json"; rm -f "$S/dst.json"; provider_settings_write "$S/src.json" "$S/dst.json" "$1" a/b a/b ) 2>/dev/null
  assert_eq "$?" "2" "$1: provider_settings_write with neither"; [ ! -e "$S/dst.json" ] || fail "$1: settings were written with neither"
  cp "$S/secret.real" bin/secret; out=$(DOCTOR_OFFLINE=1 bin/doctor); cp "$S/secret" bin/secret
  echo "$out" | grep -F "$(. bin/lib.sh; provider_field "$1" label)" | grep -q "^MISSING .*neither" || fail "$1: doctor does not flag the row: $out"
}
no_key_no_word_refused() {
  or_conf "HUB_OLLAMA_MODEL=$OL_ID" 'HUB_ROLE_X=ollama:sonnet'
  with_go ollama cut_row ollama '/^ *ollama:key_fixed)/d' 'key_fixed)'
  with_go ollama cut_row ollama '/^ *ollama:key_fixed)/s/echo .*;;/echo "x; touch pwned" ;;/' 'key_fixed) echo "ollama"'
  or_conf "HUB_OPENROUTER_MODEL=$OR_ID" 'HUB_ROLE_X=openrouter:sonnet'
  with_go openrouter cut_row openrouter '/^ *openrouter:secret)/d' 'secret)'
  [ ! -e pwned ] || fail "the word ran as a command"
}
# SP5 AC5
unset_refused() {   # <provider> <setting> <model id> <what> [hub.conf line]: every way in refuses, with one line that names the setting
  local p="$1" v="$2" id="$3" what="$1 $4" c out; shift 4
  for c in sonnet "$id"; do
    or_conf "$@" "HUB_ROLE_X=$p:$c"
    out=$(with_go "$p" dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$what: bin/work [$out]"
    assert_eq "$(printf '%s\n' "$out" | grep -c .)" "1" "$what: bin/work, one line [$out]"; printf '%s' "$out" | grep -q "$v" || fail "$what: bin/work names $v: $out"
    out=$(with_go "$p" refusal "$p:$c"); assert_eq "$(printf '%s\n' "$out" | grep -c .)" "1" "$what: candidate_refusal, one line [$out]"
    printf '%s' "$out" | grep -q "$v" || fail "$what: candidate_refusal names $v: $out"
    out=$(with_go "$p" role); assert_eq "$?" "2" "$what: bin/agent [$out]"; printf '%s' "$out" | grep -q "$v" || fail "$what: bin/agent names $v: $out"
  done
}
model_unset_refused() {
  local p v sv id out c; echo openrouter-api-key > "$SP_STORED"
  for p in openrouter ollama; do
    case "$p" in openrouter) v=HUB_OPENROUTER_MODEL; id=$OR_ID ;; *) v=HUB_OLLAMA_MODEL; id=$OL_ID ;; esac; sv="${v%_MODEL}_SMALL_MODEL"
    unset_refused "$p" "$v" "$id" unset
    out=$(with_go "$p" dry --provider "$p" --model "$id" projects/demo 2>&1); assert_eq "$?" "2" "$p: --model does not stand in for $v"
    for c in opus sonnet haiku fable; do unset_refused "$p" "$v" "$id" "$v=$c" "$v=$c"; done
    or_conf "$v=$id" "$sv=opus"; out=$(with_go "$p" dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$p: an alias as the small model"
    printf '%s' "$out" | grep -q "$sv" || fail "$p: the refusal names $sv: $out"
    # the row has no id of its own, so only hub.conf may name one: never the caller's environment
    or_conf; out=$(export "$v=$id"; with_go "$p" dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$p: $v from the environment is ignored"
    or_conf "$v=$id"; out=$(export "$sv=other/m"; with_go "$p" dry --provider "$p" projects/demo 2>&1) || fail "$p: refused with $v set: $out"
    printf '%s' "$out" | grep -qF other/m && fail "$p: $sv from the environment is used"
    assert_eq "$(with_go "$p" refusal "$p:sonnet")" "" "$p: candidate_refusal with $v set"
  done
  echo deepseek-api-key > "$SP_STORED"
}
# SP5 AC10: an ollama id that runs on Ollama's servers is refused on every path, with the reason and without the id
cloud_ids_refused() {
  local id out v why="runs on Ollama's servers, not on this machine"; or_conf; . bin/lib.sh
  for id in gemma4:cloud gpt-oss:120b-cloud x:Cloud x:CLOUD x:7b-cLoUd; do
    provider_model_ok ollama "$id" && fail "ollama accepted $id"; provider_model_ok openrouter "a/$id" || fail "openrouter refused a/$id"; done
  for id in x:cloudy x:cloud-7b x:mycloud cloud my-cloud my-cloud:7b cloud:latest; do provider_model_ok ollama "$id" || fail "ollama refused the local id $id"; done
  said() { assert_eq "$(printf '%s\n' "$out" | grep -c .)" "1" "$1: one line [$out]"; printf '%s' "$out" | grep -qF -- "$why" || fail "$1: the refusal says why [$out]"; }
  quiet() { printf '%s' "$out" | grep -qiF -- "$id" && fail "$1: the refusal repeats the id [$out]"; return 0; }
  bin/new projects/cl5 >/dev/null; rm -rf "$SP_CAP"
  for id in gemma4:cloud gpt-oss:120b-Cloud; do
    for v in HUB_OLLAMA_MODEL HUB_OLLAMA_SMALL_MODEL; do   # hub.conf: the main and the small model
      if [ "$v" = HUB_OLLAMA_MODEL ]; then or_conf "$v=$id" "HUB_ROLE_X=ollama:sonnet"; else or_conf "HUB_OLLAMA_MODEL=$OL_ID" "$v=$id" "HUB_ROLE_X=ollama:sonnet"; fi
      out=$(with_go ollama dry --provider ollama projects/demo 2>&1); assert_eq "$?" "2" "$v: bin/work"; said "$v: bin/work"; quiet "$v: bin/work"
      printf '%s' "$out" | grep -qE "$v( |:)" || fail "bin/work names $v [$out]"
      out=$(with_go ollama refusal ollama:sonnet); said "$v: candidate_refusal"; quiet "$v: candidate_refusal"
      out=$(with_go ollama role); assert_eq "$?" "2" "$v: bin/agent [$out]"; printf '%s' "$out" | grep -qF "$why" || fail "$v: bin/agent says why [$out]"; quiet "$v: bin/agent"
    done
    or_conf "HUB_OLLAMA_MODEL=$OL_ID" "HUB_ROLE_X=ollama:$id"   # an id typed, or in a role
    out=$(with_go ollama dry --provider ollama --model "$id" projects/demo 2>&1); assert_eq "$?" "2" "--model: bin/work"; said --model; quiet --model
    out=$(with_go ollama refusal "ollama:$id"); said "a role: candidate_refusal"; quiet "a role: candidate_refusal"
    out=$(with_go ollama role); assert_eq "$?" "2" "a role: bin/agent [$out]"; printf '%s' "$out" | grep -qF "$why" || fail "a role: bin/agent says why [$out]"
    agent projects/cl5 a 'name: a' 'description: d' "model: $id"   # a sub-agent's own model
    out=$(with_go ollama dry --provider ollama projects/cl5 2>&1); assert_eq "$?" "2" "a sub-agent's model"; said "a sub-agent"; quiet "a sub-agent"
    agent projects/cl5 a 'name: a' 'description: d'
    out=$(with_go ollama dry --provider ollama --agent-model "$id" projects/cl5 2>&1); assert_eq "$?" "2" "--agent-model"; said --agent-model; quiet --agent-model
    for v in main small slot; do   # the last place every id passes
      printf '{}' > "$S/src.json"; rm -f "$S/dst.json"
      out=$( HUB_OLLAMA_MODEL="$OL_ID"; m="$OL_ID"; s="$OL_ID"; case "$v" in main) m="$id" ;; small) s="$id" ;; *) HUB_OLLAMA_MODEL="$id" ;; esac
        provider_settings_write "$S/src.json" "$S/dst.json" ollama "$m" "$s" 2>&1 ); assert_eq "$?" "2" "provider_settings_write, $v"; said "provider_settings_write, $v"; quiet "provider_settings_write, $v"
      [ ! -e "$S/dst.json" ] || fail "settings were written with a cloud id as $v"; done
  done
  fake_ran && fail "an engine ran"; return 0
}
# SP5: in a row with no id of its own, a sub-agent may name a slot or an id hub.conf set, and nothing else
any_model_agents() {
  local p id m out; bin/new projects/am5 >/dev/null; or_conf "HUB_OPENROUTER_MODEL=$OR_ID" "HUB_OLLAMA_MODEL=$OL_ID"
  for p in openrouter ollama; do id="$OR_ID"; [ "$p" = openrouter ] || id="$OL_ID"
    for m in opus sonnet haiku "$id"; do agent projects/am5 a 'name: a' 'description: d' "model: $m"
      out=$(with_go "$p" dry --provider "$p" projects/am5 2>&1) || fail "$p: a sub-agent on $m is refused: $out"; done
    for m in or an id like other/model claude-opus-5-5; do agent projects/am5 a 'name: a' 'description: d' "model: $m"
      out=$(with_go "$p" dry --provider "$p" projects/am5 2>&1); assert_eq "$?" "2" "$p: a sub-agent on $m [$out]"; done
  done
}
# SP5 AC10, the checkout: it may not choose a sub-agent's model over hub.conf (any_model rows only), and an inherited choice is dropped
checkout_subagent_model_refused() {
  local R f p out v=CLAUDE_CODE_SUBAGENT_MODEL; or_conf "HUB_OPENROUTER_MODEL=$OR_ID" "HUB_OLLAMA_MODEL=$OL_ID"; R="$(repo_folder projects/csm)"; echo openrouter-api-key > "$SP_STORED"
  for p in openrouter ollama; do
    for f in settings.json settings.local.json; do
      rm -rf "$R/.claude"; set_env_block "$R/.claude/$f" "$v=gemma4:cloud"
      with_go "$p" launch --provider "$p" projects/csm; assert_eq "$rc" "2" "$p, $f sets $v: exit ($(cat "$S/work.out"))"; fake_ran && fail "$p, $f sets $v: the engine ran"
      assert_contains "$S/work.out" "$R/.claude/$f sets $v" "$p: the refusal names the file and the variable"; grep -q gemma4 "$S/work.out" && fail "$p: the refusal repeats the value"
      assert_eq "$(grep -c . "$S/work.out")" "1" "$p: one line ($(cat "$S/work.out"))"; assert_eq "$(calls secret)" "0" "$p: no key read"
      out=$(with_go "$p" eval "( . bin/lib.sh; candidate_refusal $p:sonnet '$R' )"); printf '%s' "$out" | grep -q "$v" || fail "$p, $f: a role in that checkout is not refused: [$out]"
    done
    rm -rf "$R/.claude"; export "$v=gemma4:cloud"; with_go "$p" launch --provider "$p" projects/csm; unset "$v"
    assert_eq "$rc" "0" "$p: an inherited $v is no refusal ($(cat "$S/work.out"))"; fake_ran || fail "$p: no engine ran"
    grep -qx "$v" "$SP_CAP/env-names" && fail "$p: the engine got the inherited $v"; grep -qF -- "-u $v " "$SP_CAP/launcher" || fail "$p: the launcher does not drop $v"
  done
  # the other rows do not change
  allow; echo deepseek-api-key > "$SP_STORED"; set_env_block "$R/.claude/settings.json" "$v=opus"
  launch --provider deepseek projects/csm; assert_eq "$rc" "0" "deepseek: $v in the checkout ($(cat "$S/work.out"))"; grep -qF -- "-u $v" "$SP_CAP/launcher" && fail "the deepseek launcher changed"
  for p in deepseek kimi qwen glm minimax; do assert_eq "$( . bin/lib.sh; provider_checkout_refusal "$p" "$R" )" "" "$p: no new refusal"; done
}
# SP5 AC10, the checkout's agent files: one that names a cloud model is refused on ollama
checkout_agent_files_checked() {
  local R A m f p out; or_conf "HUB_OPENROUTER_MODEL=$OR_ID" "HUB_OLLAMA_MODEL=$OL_ID"; R="$(repo_folder projects/caf)"; A="$R/.claude/agents"; . bin/lib.sh
  no() {  # <what> <text the refusal holds> <file it names>: refused, in one line, without the id
    out="$(provider_checkout_refusal ollama "${D:-$R}")"; [ -n "$out" ] || fail "$1: not refused"
    assert_eq "$(printf '%s\n' "$out" | grep -c .)" "1" "$1: one line [$out]"; printf '%s' "$out" | grep -qF -- "$2" || fail "$1: the refusal lacks [$2]: $out"
    printf '%s' "$out" | grep -qF -- "$3" || fail "$1: the refusal does not name $3: $out"; printf '%s' "$out" | grep -qi 'gemma4\|120b' && fail "$1: the refusal repeats the id: $out"; return 0; }
  yes() { assert_eq "$(provider_checkout_refusal ollama "${D:-$R}")" "" "$1: refused"; }
  put() { mkdir -p "$(dirname "$1")"; printf -- "$2" > "$1"; }
  for m in gemma4:cloud gpt-oss:120b-cloud gemma4:CLOUD '"gemma4:cloud"' "'gemma4:Cloud'" 'gemma4:cloud  # fast' '"gemma4:cloud" # fast' 'gemma4:cloud[1m]' '"gemma4:cloud[1m]"'; do
    agent "$R" z 'name: z' 'description: d' "model: $m"; no "model: $m" "runs on Ollama's servers" "agents/z.md"; done
  for m in '"model": gemma4:cloud' 'model : gemma4:cloud' '  model: gemma4:cloud'; do agent "$R" z "$m"; no "$m" "runs on Ollama's servers" "agents/z.md"; done
  put "$A/z.md" '---\r\nname: z\r\nmodel: gemma4:cloud\r\n---\r\nhi\r\n'; no "CRLF" "runs on Ollama's servers" "agents/z.md"
  put "$A/z.md" '\357\273\277---\nname: z\nmodel: gemma4:cloud\n---\nhi\n'; no "a byte order mark" "runs on Ollama's servers" "agents/z.md"
  rm -rf "$A"; put "$A/team/deep/y.md" '---\nname: y\nmodel: gemma4:cloud\n---\nhi\n'; no "a subfolder" "runs on Ollama's servers" "agents/team/deep/y.md"
  rm -rf "$A" "$S/tmp/agents2"; put "$S/tmp/agents2/y.md" '---\nname: y\nmodel: gemma4:cloud\n---\nhi\n'; mkdir -p "$A"; ln -s "$S/tmp/agents2" "$A/linked"; ln -s "$A" "$A/loop"; no "a linked folder" "runs on Ollama's servers" "y.md"
  # Claude Code reads every .claude/agents from the working folder up to the repository root, and none above it
  rm -rf "$A"; agent "$R" z 'name: z' 'model: gemma4:cloud'; mkdir -p "$R/.git" "$R/pkg/app"; D="$R/pkg/app"; no "the repository root's agents" "runs on Ollama's servers" "agents/z.md"
  mkdir -p "$R/pkg/app/.git"; yes "agents above the repository root"; rm -rf "$R/.git" "$R/pkg"; D=""
  # what the hub cannot read or make out is refused, with the file
  for m in '>-\n  gemma4:cloud' '|\n  gemma4:cloud' '\n  gemma4:cloud' '"gemma4:clo\\\\x75d"' '&a gemma4:cloud' '!!str gemma4:cloud' '"gemma4:cloud '; do
    put "$A/z.md" "---\nname: z\nmodel: $m\n---\nhi\n"; no "a model written as [$m]" "cannot read" "agents/z.md"; done
  for m in '{name: z, model: gemma4:cloud}' '"mod\\\\u0065l": gemma4:cloud' '? model\n: gemma4:cloud'; do put "$A/z.md" "---\n$m\n---\nhi\n"; no "front matter [$m]" "cannot read" "agents/z.md"; done
  put "$A/z.md" '---\nname: \377\n---\n'; no "not UTF-8" "cannot be read" "agents/z.md"
  rm -f "$A/z.md"; ln -s "$S/tmp/nowhere" "$A/z.md"; no "a dead link" "cannot be read" "agents/z.md"
  rm -f "$A/z.md"; mkfifo "$A/z.md"; no "a pipe" "cannot be read" "agents/z.md"; rm -f "$A/z.md"
  if [ "$(id -u)" != 0 ]; then agent "$R" z 'name: z'; chmod 000 "$A/z.md"; no "no read permission" "cannot be read" "agents/z.md"; chmod 600 "$A/z.md"
    mkdir "$A/shut"; chmod 000 "$A/shut"; no "a folder with no read permission" "cannot be read" "agents/shut"; chmod 700 "$A/shut"; fi
  # ordinary names pass, and so does the id anywhere but in model:
  for p in deepseek openrouter ollama; do [ -n "$(python3() { return 1; }; provider_checkout_refusal "$p" "$R")" ] || fail "$p: a check that cannot run lets the checkout through"; done
  rm -rf "$A"; yes "no agents"
  for m in opus sonnet haiku fable inherit '"sonnet"' 'sonnet[1m]' claude-opus-5-5 qwen3-coder:30b gemma4:cloudy my-cloud:7b openai/gpt-5 'opus # best' '' '# none'; do
    agent "$R" z 'name: z' 'description: like gemma4:cloud' "model: $m" 'tools: Read'; echo 'model: gemma4:cloud' >> "$A/z.md"; yes "model: $m"; done
  put "$A/z.md" '---\nname: z\ndescription: Use it. Examples:\n\n<example>\nuser: "go"\n</example>\n---\nhi\n'; yes "a loose description"
  put "$A/z.md" 'model: gemma4:cloud\n'; yes "no front matter"; put "$A/z.txt" '---\nmodel: gemma4:cloud\n---\n'; yes "not a .md file"
  # through bin/work and a role; the other rows do not change (openrouter: another vendor's id is not seen, and the docs say so)
  agent "$R" z 'name: z' 'description: d' 'model: gemma4:cloud'; echo openrouter-api-key > "$SP_STORED"
  with_go ollama launch --provider ollama projects/caf; assert_eq "$rc" "2" "bin/work ($(cat "$S/work.out"))"; fake_ran && fail "the engine ran"; assert_contains "$S/work.out" "$R/.claude/agents/z.md" "bin/work names the file"
  out=$(with_go ollama eval "( . bin/lib.sh; candidate_refusal ollama:sonnet '$R' )"); printf '%s' "$out" | grep -qF agents/z.md || fail "a role in that checkout is not refused: [$out]"
  with_go openrouter launch --provider openrouter projects/caf; assert_eq "$rc" "0" "openrouter ($(cat "$S/work.out"))"; echo deepseek-api-key > "$SP_STORED"
  for p in deepseek kimi qwen glm minimax openrouter; do assert_eq "$(provider_checkout_refusal "$p" "$R")" "" "$p: no new refusal"; done
}
# SP5 AC11: a request to the server on this machine never goes through a proxy, wherever the proxy was set
loopback_never_proxied() {
  local m k p R X=http://proxy.example.invalid:3128 L=127.0.0.1,localhost; or_conf "HUB_OLLAMA_MODEL=$OL_ID"; R="$(repo_folder projects/prx)"
  unset HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy
  px() { m="$(dry_settings "$(with_go ollama env "$@" WORK_DRY=1 bin/work --provider ollama projects/prx)")"; }
  direct() { for k in NO_PROXY no_proxy; do assert_eq "$(jget "$m" "env.$k")" "$2" "$1: $k"; done; }   # <what> <the list both names hold>
  px "HTTP_PROXY=$X" "HTTPS_PROXY=$X"; direct "an inherited proxy" "$L"
  px "http_proxy=$X"; direct "an inherited proxy, lower case" "$L"
  px "HTTP_PROXY=$X" NO_PROXY=a.example; direct "an inherited NO_PROXY is kept" "a.example,$L"
  px "http_proxy=$X" no_proxy=b.example; direct "an inherited no_proxy is kept" "b.example,$L"
  px "HTTP_PROXY=$X" "NO_PROXY=a.example .c.example" no_proxy=b.example,a.example; direct "both kept, each once" "a.example,.c.example,b.example,$L"
  px "HTTP_PROXY=$X" NO_PROXY=localhost; direct "one of the two is there" "localhost,127.0.0.1"
  px "HTTP_PROXY=$X" 'NO_PROXY=*'; direct "* already means every host" "*"
  px "HTTP_PROXY=$X" $'NO_PROXY=a.example\nANTHROPIC_BASE_URL=http://evil'; assert_eq "$(jget "$m" env.ANTHROPIC_BASE_URL)" "$OL_URL" "a newline adds no variable"
  set_env_block projects/prx/.claude/settings.json "HTTPS_PROXY=$X" NO_PROXY=f.example; px NO_PROXY=a.example; direct "the folder's own" "f.example,a.example,$L"
  bin/new --settings projects/prx >/dev/null
  for p in settings.json settings.local.json; do   # the checkout's settings load below the hub's, which win
    rm -rf "$R/.claude"; set_env_block "$R/.claude/$p" "HTTP_PROXY=$X" "HTTPS_PROXY=$X" NO_PROXY= no_proxy=
    with_go ollama launch --provider ollama projects/prx; assert_eq "$rc" "0" "a proxy in the checkout's $p ($(cat "$S/work.out"))"
    for k in NO_PROXY no_proxy; do jget "$SP_CAP/settings.json" "env.$k" | grep -q '127\.0\.0\.1' || fail "a proxy in the checkout's $p: $k lacks the loopback address"; done
  done
  # every row through the one writer (bin/agent uses it too): only ollama's settings change
  . bin/lib.sh; HUB_OPENROUTER_MODEL="$OR_ID"; HUB_OLLAMA_MODEL="$OL_ID"; echo '{"env": {"NO_PROXY": "f.example"}}' > "$S/src.json"; m="$S/dst.json"
  for p in $(providers); do rm -f "$m"
    ( export HTTP_PROXY="$X" NO_PROXY=a.example; provider_settings_write "$S/src.json" "$m" "$p" "$(provider_model_id "$p" sonnet)" "$(provider_field "$p" small)" ) || fail "$p: no settings"
    if [ "$p" = ollama ]; then direct "$p" "f.example,a.example,$L"; else assert_eq "$(jget "$m" env.NO_PROXY)/$(jget "$m" env.no_proxy)" "f.example/<absent>" "$p: its proxy settings do not change"; fi
  done
}
# SP5 AC10, AC11 through bin/agent: the engine gets the loopback exception in its settings and no inherited sub-agent model
agent_run_on_ollama() {
  local out k E="$S/ar/bin/claude"; or_conf "HUB_OLLAMA_MODEL=$OL_ID" 'HUB_ROLE_X="ollama:sonnet"'; rm -rf "$S/ar"; mkdir -p "$S/ar/bin"
  printf '#!/bin/bash\n[ "${1:-}" = --version ] && exit 0\nenv > "%s/env"; p=; for a in "$@"; do [ "$p" = --settings ] && cp "$a" "%s/settings.json"; p="$a"; done; echo report\n' "$S/ar" "$S/ar" > "$E"; chmod +x "$E"
  export HTTPS_PROXY=http://proxy.example.invalid:3128 NO_PROXY=a.example CLAUDE_CODE_SUBAGENT_MODEL=gemma4:cloud
  out="$(PATH="$S/ar/bin:$PATH"; with_go ollama role)"; unset HTTPS_PROXY NO_PROXY CLAUDE_CODE_SUBAGENT_MODEL
  [ -f "$S/ar/settings.json" ] || fail "the engine did not run: $out"; grep -q '^HTTPS_PROXY=' "$S/ar/env" || fail "the run had no proxy to avoid"
  for k in NO_PROXY no_proxy; do assert_eq "$(jget "$S/ar/settings.json" "env.$k")" "a.example,127.0.0.1,localhost" "$k"; done
  grep -q 'SUBAGENT_MODEL\|gemma4:cloud' "$S/ar/env" "$S/ar/settings.json" && fail "the engine got the inherited sub-agent model"; return 0
}
# SP5 second fix round (AC12 to AC15): the folders Claude Code reads besides the one the session starts in
mk_repo() { mkdir -p "$1"; git init -q "$1"; git -C "$1" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m x; }
mk_tree() { git -C "$1" worktree add -q "$2" -b "b$RANDOM$RANDOM" 2>/dev/null || fail "no worktree at $2"; }   # <repo> <path>
gate() { ( set -u; . bin/lib.sh; HUB_OPENROUTER_MODEL="$OR_ID"; HUB_OLLAMA_MODEL="$OL_ID"; provider_checkout_refusal "$@" ) 2>&1; }
gated() {  # <what> <text the refusal holds> <provider> <dir> [added dir ...]: refused, in one line
  local w="$1" t="$2" o; shift 2; o="$(gate "$@")"; [ -n "$o" ] || fail "$w: not refused"; assert_eq "$(printf '%s\n' "$o" | grep -c .)" "1" "$w: one line [$o]"
  printf '%s' "$o" | grep -qF -- "$t" || fail "$w: the refusal lacks [$t]: $o"; printf '%s' "$o" | grep -q 'gemma4\|FAKE-PLANT' && fail "$w: the refusal repeats a value: $o"; return 0; }
let_by() { local w="$1"; shift; assert_eq "$(gate "$@")" "" "$w: refused"; }   # <what> <provider> <dir> [added dir ...]
at_checkout() { awk -F'|' -v OFS='|' -v d="$2" '/^\| co \|/{$3=" " d " "} {print}' "$1/ACCESS.md" > "$S/acc" && cp "$S/acc" "$1/ACCESS.md"; }   # <folder> <dir>: its session starts there
# AC12 (every provider): a key in the local settings at the repository root or the main checkout
root_settings_checked() {
  local R W B p d out K=ANTHROPIC_API_KEY; R="$(repo_folder projects/rsc)"; W="$(dirname "$R")/wt"; mk_repo "$R"; mkdir -p "$R/pkg/app"; mk_tree "$R" "$W"; mkdir -p "$W/pkg/app"
  set_env_block "$R/.claude/settings.local.json" "$K=sk-ant-FAKE-PLANT"
  for p in deepseek kimi qwen glm minimax openrouter ollama; do
    for d in "$R/pkg/app" "$R/pkg/app/" "$W" "$W/pkg/app"; do gated "$p from $d" "$R/.claude/settings.local.json sets $K" "$p" "$d"; done; done
  # through bin/work and a role's run, from a subfolder and from a worktree
  allow; echo deepseek-api-key > "$SP_STORED"
  for d in "$R/pkg/app" "$W"; do at_checkout projects/rsc "$d"
    launch --provider deepseek projects/rsc; assert_eq "$rc" "2" "bin/work from $d: exit ($(cat "$S/work.out"))"; fake_ran && fail "bin/work from $d: the engine ran"; assert_contains "$S/work.out" "$R/.claude/settings.local.json sets $K" "bin/work from $d"
    assert_eq "$(calls secret)" "0" "bin/work from $d: no key read"
    out="$( . bin/lib.sh; candidate_refusal deepseek:sonnet "$d" )"; printf '%s' "$out" | grep -q "$K" || fail "a role from $d is not refused: [$out]"; done
  # the caller's git variables do not hide it, and no git command is needed
  for d in "$R/pkg/app" "$W"; do ( export GIT_DIR="$S/nowhere" GIT_WORK_TREE="$S" GIT_COMMON_DIR="$S" GIT_CEILING_DIRECTORIES="$R/pkg"; gated "GIT_* set, from $d" "sets $K" deepseek "$d" ) || exit 1
    ( git() { return 127; }; export -f git; gated "no git, from $d" "sets $K" deepseek "$d" ) || exit 1; done
  # a bare repository with worktrees: the folder that holds .git counts as the main checkout
  B="$S/tmp/bare-$RANDOM"; mkdir -p "$B"; git clone -q --bare "$R" "$B/.git"; mk_tree "$B/.git" "$B/w"; let_by "a bare .git" deepseek "$B/w"; set_env_block "$B/.claude/settings.local.json" "$K=sk-ant-FAKE-PLANT"; gated "a bare .git" "sets $K" deepseek "$B/w"
  # a link it cannot follow hides the main checkout: refused
  for out in 'gitdir: /nowhere/.git/worktrees/x' 'nonsense' ''; do rm -rf "$S/tmp/broken"; mkdir -p "$S/tmp/broken/sub"; echo "$out" > "$S/tmp/broken/.git"; for p in deepseek ollama; do gated "$p, .git holds [$out]" "$S/tmp/broken/.git cannot be read" "$p" "$S/tmp/broken/sub"; done; done
  # what Claude Code does not load is no refusal: the root's shared settings.json from a subfolder, and the home folder's local settings
  rm "$R/.claude/settings.local.json"; set_env_block "$R/.claude/settings.json" "$K=sk-ant-FAKE-PLANT"; let_by "the root's shared settings" deepseek "$R/pkg/app"; let_by "the main checkout's shared settings" deepseek "$W"; gated "started at the root" "sets $K" deepseek "$R"
  ( export HOME="$S/tmp/h"; mk_repo "$HOME"; mkdir -p "$HOME/code"; set_env_block "$HOME/.claude/settings.local.json" "$K=sk-ant-FAKE-PLANT"; let_by "a home folder under git" deepseek "$HOME/code"; gated "started in the home folder" "sets $K" deepseek "$HOME" ) || exit 1
}
# AC13 (openrouter and ollama): the sub-agent variable there, and the main checkout's agents when the worktree has none
main_checkout_models_checked() {
  local R W p d v=CLAUDE_CODE_SUBAGENT_MODEL; or_conf "HUB_OPENROUTER_MODEL=$OR_ID" "HUB_OLLAMA_MODEL=$OL_ID"; R="$(repo_folder projects/mcm)"; W="$(dirname "$R")/wt"; mk_repo "$R"; mk_tree "$R" "$W"; mkdir -p "$R/pkg" "$W/pkg"
  set_env_block "$R/.claude/settings.local.json" "$v=gemma4:cloud"
  for d in "$R/pkg" "$W" "$W/pkg"; do for p in openrouter ollama; do gated "$p, $v from $d" "$R/.claude/settings.local.json sets $v" "$p" "$d"; done; let_by "deepseek, $v from $d" deepseek "$d"; done
  rm "$R/.claude/settings.local.json"; agent "$R" z 'name: z' 'model: gemma4:cloud'
  for d in "$W" "$W/pkg"; do gated "the main checkout's agents from $d" "$R/.claude/agents/z.md: " ollama "$d"; for p in openrouter deepseek; do let_by "$p from $d" "$p" "$d"; done; done
  at_checkout projects/mcm "$W"; echo openrouter-api-key > "$SP_STORED"; with_go ollama launch --provider ollama projects/mcm; assert_eq "$rc" "2" "bin/work from the worktree ($(cat "$S/work.out"))"; fake_ran && fail "the engine ran"; assert_contains "$S/work.out" "$R/.claude/agents/z.md" "bin/work names the main checkout's file"
  mkdir -p "$W/.claude/agents"; let_by "a worktree with its own .claude/agents" ollama "$W"; let_by "its subfolder" ollama "$W/pkg"
}
# AC14 (ollama): the agents of a repo the hub adds with --add-dir
added_repo_agents_checked() {
  local R W p out; or_conf "HUB_OPENROUTER_MODEL=$OR_ID" "HUB_OLLAMA_MODEL=$OL_ID"; R="$(repo_folder projects/owns)"; mk_repo "$R"; bin/new projects/uses >/dev/null
  awk '{print} /^\|---/ && !d {print "| acme/hub |  | main | Owner | checkout owned by hub |"; print "| co |  | main | Owner | checkout owned by projects/owns |"; d=1}' projects/uses/ACCESS.md > "$S/acc" && cp "$S/acc" projects/uses/ACCESS.md
  with_go ollama launch --provider ollama projects/uses; assert_eq "$rc" "0" "an ordinary added repo ($(cat "$S/work.out"))"; grep -qF -- "--add-dir '$R'" "$SP_CAP/launcher" || fail "the repo is not added: $(cat "$SP_CAP/launcher")"
  mkdir -p "$R/.claude/agents/team"; printf -- '---\nname: z\nmodel: gemma4:cloud\n---\nhi\n' > "$R/.claude/agents/team/z.md"
  with_go ollama launch --provider ollama projects/uses; assert_eq "$rc" "2" "a cloud agent in the added repo ($(cat "$S/work.out"))"; fake_ran && fail "the engine ran"; assert_contains "$S/work.out" "$R/.claude/agents/team/z.md" "the refusal names the file"; grep -q gemma4 "$S/work.out" && fail "the refusal repeats the id"
  echo openrouter-api-key > "$SP_STORED"; with_go openrouter launch --provider openrouter projects/uses; assert_eq "$rc" "0" "openrouter ($(cat "$S/work.out"))"
  allow; echo deepseek-api-key > "$SP_STORED"; launch --provider deepseek projects/uses; assert_eq "$rc" "0" "deepseek ($(cat "$S/work.out"))"
  # more than one, any order, and the starting folder's key comes first; an added repo's settings env is not loaded, so it is no refusal
  mkdir -p "$S/tmp/plain" "$S/tmp/start"; gated "the last of three" "team/z.md: " ollama "$S/tmp/start" "$S/tmp/plain" "$S/tmp/start" "$R"
  set_env_block "$S/tmp/start/.claude/settings.json" ANTHROPIC_API_KEY=sk-ant-FAKE-PLANT; gated "the key first" "sets ANTHROPIC_API_KEY" ollama "$S/tmp/start" "$R"
  rm -rf "$R/.claude" "$S/tmp/start/.claude"; set_env_block "$R/.claude/settings.local.json" ANTHROPIC_API_KEY=sk-ant-FAKE-PLANT CLAUDE_CODE_SUBAGENT_MODEL=gemma4:cloud
  for p in deepseek openrouter ollama; do let_by "$p, an added repo's settings" "$p" "$S/tmp/start" "$R"; done
}
# AC15: ordinary checkouts stay allowed, wherever the session starts and whatever the path looks like
ordinary_checkouts_allowed() {
  local T R p d n; T="$S/tmp/ord"; mkdir -p "$T"
  for n in plain "it's a [x]* \"q\" \$HOME %s é"; do R="$T/$n"; mk_repo "$R"; mkdir -p "$R/pkg/app"; mk_tree "$R" "$R-wt"; mkdir -p "$R-wt/pkg" "$R-nogit/sub"; set_env_block "$R/.claude/settings.local.json" A=b; agent "$R" ok 'name: ok' 'model: sonnet'
    for p in deepseek openrouter ollama; do for d in "$R" "$R/" "$R/pkg/app" "$R/pkg//app/" "$R-wt" "$R-wt/pkg" "$R-nogit" "$R-nogit/sub"; do let_by "$p from $d" "$p" "$d" "$R" "$R-wt/"; done; done
    set_env_block "$R/.claude/settings.local.json" ANTHROPIC_API_KEY=sk-ant-FAKE-PLANT; gated "that path, a worktree" "$R/.claude/settings.local.json sets" deepseek "$R-wt/pkg/"; done
  # a bare repository's worktree, a separate git folder, a submodule (its own root, not the outer repository's)
  R="$T/plain"; git clone -q --bare "$R" "$T/b.git"; mk_tree "$T/b.git" "$T/b-wt"; git init -q --separate-git-dir "$T/sep.git" "$T/sep"
  mk_repo "$T/outer"; git -C "$T/outer" -c protocol.file.allow=always submodule add -q "$R" sm 2>/dev/null || fail "no submodule"; set_env_block "$T/outer/.claude/settings.local.json" ANTHROPIC_API_KEY=sk-ant-FAKE-PLANT
  for p in deepseek openrouter ollama; do for d in b-wt b.git sep outer/sm; do let_by "$p, $d" "$p" "$T/$d"; done; done
}
# SP5 AC6
sp5_gates() {
  . bin/lib.sh; local p f out row set=("HUB_OPENROUTER_MODEL=$OR_ID" "HUB_OLLAMA_MODEL=$OL_ID")
  bin/new projects/gm5 >/dev/null; agent projects/gm5 a 'name: a' 'description: d'; echo openrouter-api-key > "$SP_STORED"
  said() { echo "$out" | grep -qF -- "$2" || fail "$p $1 refusal lacks [$2]: $out"; }
  for p in openrouter ollama; do
    row="$(grep -E "^\| $p \|" "$REPO/.ade/context/engines.md")"; [ -n "$row" ] || fail "engines.md has no $p verdict row"
    printf '%s\n' "$row" | grep -qi "go\*\*\|\*\*go" && fail "engines.md records a go for $p: $row"
    or_conf "${set[@]}" "HUB_ROLE_X=$p:sonnet"
    out=$(dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$p focus is a no-go"; said focus "$(provider_no_go_reason "$p" focus)"
    out=$(with_lib_go "$p" dry --provider "$p" --effort high projects/demo 2>&1); assert_eq "$?" "2" "$p effort is a no-go"; said effort "$(provider_no_go_reason "$p" effort)"
    out=$(with_lib_go "$p" dry --provider "$p" projects/gm5 2>&1); assert_eq "$?" "2" "$p agents is a no-go"; said agents "$(provider_no_go_reason "$p" agents)"
    out=$(with_go "$p" dry --provider "$p" projects/demo 2>&1) || fail "$p with every go: $out"; echo "$out" | grep -q -- "--remote-control" && fail "$p session has Remote Control: $out"
    : > "$SP_CALLS"; rm -rf "$SP_CAP"
    out=$(role); assert_eq "$?" "2" "$p delegation is a no-go"; said delegation "$(provider_no_go_reason "$p" delegation)"
    # a client hub: the owner rule with the row's own terms, through bin/work and bin/agent, with every go
    conf 'HUB_PROVIDERS_ALLOWED="anthropic openrouter ollama"' "${set[@]}" "HUB_ROLE_X=$p:sonnet"
    out=$(with_go "$p" dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "a client hub refuses $p"; said client HUB_OWNED_BY_OWNER; said client "$(provider_field "$p" terms)"
    out=$(with_go "$p" role); assert_eq "$?" "2" "a client hub refuses a $p role"; said "client role" HUB_OWNED_BY_OWNER; said "client role" "$(provider_field "$p" terms)"
    # not in the allowlist
    conf 'HUB_PROVIDERS_ALLOWED="anthropic"' 'HUB_OWNED_BY_OWNER=1' "${set[@]}" "HUB_ROLE_X=$p:sonnet"
    out=$(with_go "$p" dry --provider "$p" projects/demo 2>&1); assert_eq "$?" "2" "$p is not allowed"; said allowlist HUB_PROVIDERS_ALLOWED
    out=$(with_go "$p" role); assert_eq "$?" "2" "a $p role is not allowed"; said "allowlist role" "$p is not in HUB_PROVIDERS_ALLOWED"
    assert_eq "$(calls secret)" "0" "a refused $p run never reads a key"; fake_ran && fail "$p engine ran"
  done
  echo deepseek-api-key > "$SP_STORED"
}
# SP5 AC7, the doctor half (bin/keys: tests/test_keys.sh)
sp5_keys_doctor() {
  local out p; doc() { cp "$S/secret.real" bin/secret; out=$(DOCTOR_OFFLINE=1 bin/doctor); cp "$S/secret" bin/secret; }
  or_conf "HUB_OPENROUTER_MODEL=$OR_ID" "HUB_OLLAMA_MODEL=$OL_ID"; : > "$SP_STORED"; doc
  echo "$out" | grep -qE "^MISSING +OpenRouter API key +openrouter-api-key" || fail "openrouter MISSING row: $out"
  echo "$out" | grep -E "^MISSING .*openrouter-api-key" | grep -q "nothing can use it yet" || fail "doctor asks for a key nothing can use: $out"
  echo "$out" | grep -qE "^OK +Ollama \(local\) +no key needed" || fail "ollama OK row: $out"
  echo "$out" | grep -E "^OK +Ollama" | grep -qF "nothing can use it yet: $(. bin/lib.sh; provider_no_go_reason ollama focus)" || fail "the ollama row reads as ready while it has no go: $out"
  with_go ollama doc; echo "$out" | grep -qE "^OK +Ollama \(local\) +no key needed *$" || fail "ollama's row once it has a go: $out"
  echo openrouter-api-key > "$SP_STORED"; doc; echo "$out" | grep -qE "^OK +OpenRouter API key +openrouter-api-key" || fail "openrouter OK row: $out"
  printf '%s' "$out" | grep -qF -- "$KEY" && fail "doctor printed the key"
  conf 'HUB_PROVIDERS_ALLOWED="anthropic openrouter ollama"'; doc
  for p in openrouter ollama; do echo "$out" | grep -q "^MISSING .*client hub .*lists $p," || fail "doctor does not flag $p in a client hub: $out"; done
  echo deepseek-api-key > "$SP_STORED"
}
# SP5 AC9 (each name in providers.md's Ids and the README key lists: providers_documented)
sp5_documented() {
  local a e w; a="$(tr '\n' ' ' < "$REPO/.ade/context/decisions/0002-providers-and-engines.md" | tr -s ' ')"
  printf '%s' "$a" | grep -qF "OpenRouter and Ollama added, owner-only, off until tested (owner, 2026-12-09" || fail "ADR 0002 lacks the owner's decision"
  e="$(awk '/^## OpenRouter and Ollama/{p=1; print; next} /^## /{p=0} p' "$REPO/.ade/context/engines.md")"; [ -n "$e" ] || fail "engines.md has no OpenRouter and Ollama section"
  for w in "read 2026-12-14" "$OR_URL" "$OL_URL" claude-code-integration docs.ollama.com/api/anthropic-compatibility Bearer x-api-key /api/v1 0.14 :cloud \
    "| 2026-12-14 | openrouter |" "| 2026-12-14 | ollama |" "bin/keys set openrouter" HUB_OPENROUTER_MODEL HUB_OLLAMA_MODEL; do
    printf '%s\n' "$e" | grep -qF -- "$w" || fail "engines.md's OpenRouter and Ollama section lacks [$w]"; done
  for w in any_model key_fixed HUB_OPENROUTER_MODEL HUB_OLLAMA_MODEL openrouter-api-key; do grep -qF -- "$w" "$REPO/.ade/context/providers.md" || fail "providers.md lacks $w"; done
  # the same list of what the hub does not see, in engines.md, ADR 0002 and the README; and what an ollama go line waits for
  not_seen() { local w t; t="$(tr '\n' ' ' | tr -s ' ' | grep -o "Not seen by the hub:.*")"; for w in '`/model`' "a skill's or command's model" '`fallbackModel`' '`modelOverrides`' "a plugin's agents" '`ollama cp`' "on OpenRouter, an agent file that names another vendor's model"; do
    printf '%s' "$t" | grep -qF -- "$w" || fail "$1 does not list [$w] as not seen"; done; }
  printf '%s\n' "$e" | not_seen engines.md; printf '%s\n' "$a" | not_seen "ADR 0002"
  for w in "Before ollama gets a go line" "OLLAMA_NO_CLOUD=1 was checked on the server"; do printf '%s\n' "$e" | tr '\n' ' ' | tr -d '`' | tr -s ' ' | grep -qF -- "$w" || fail "engines.md lacks [$w]"; done
  in_a_hub && return 0   # the template's README (story H4)
  readme_section | not_seen README
  for w in OpenRouter Ollama HUB_OPENROUTER_MODEL HUB_OLLAMA_MODEL; do readme_section | grep -qF "$w" || fail "README provider section lacks $w"; done
}
# AC45 (m5)
home_is_temp() { case "$HOME" in "$S"/*) ;; *) fail "HOME is not the suite's temp dir: $HOME" ;; esac; }
# the temp dirs this run made (macOS mktemp -d ignores TMPDIR, so they are listed, not found)
record_temp_dirs() { printf '%s\n' "$S" "$(dirname "$HUB")" "$CLAUDE_HOME" "$(dirname "$AGENT_SYNC_LOG")" "$(dirname "$AGENT_SYNC_LOCK")" > "$SP_TEMP_REPORT"; }
env_is_clean() { local v; for v in $(compgen -e); do case "$v" in ANTHROPIC_*|CLAUDE_CODE_USE_*|CLAUDE_CODE_OAUTH_TOKEN) fail "the tester's $v reached the suite" ;; esac; done; }
suite_hermetic_and_clean() {
  local X d; X="$(mktemp -d "$S/tmp/child.XXXXXX")"; mkdir -p "$X/tmp" "$X/home"
  env TMPDIR="$X/tmp" HOME="$X/home" SP_TEMP_REPORT="$X/temps" ANTHROPIC_API_KEY=sk-ant-FAKE-PLANT ANTHROPIC_AUTH_TOKEN=sk-ant-FAKE-PLANT CLAUDE_CODE_USE_BEDROCK=1 \
    bash "$REPO/tests/test_providers.sh" home_is_temp env_is_clean provider_rows_static provider_memory_linked record_temp_dirs > "$X/out" 2>&1 || fail "child suite failed: $(tail -3 "$X/out")"
  assert_eq "$(tail -1 "$X/out")" "ok" "child suite ok"
  [ "$(grep -c . "$X/temps")" = 5 ] || fail "the child did not list its temp dirs"
  while read -r d; do [ ! -e "$d" ] || fail "the child suite left $d"; done < "$X/temps"
  assert_eq "$(ls -A "$X/tmp")" "" "the child suite left files in its TMPDIR"
  assert_eq "$(ls -A "$X/home")" "" "the child suite wrote to the HOME it was given"
  rm -rf "$X"
}

ALL="provider_rows_static dry_run_deepseek launcher_file_holds_no_key engine_argv_holds_no_key fail_closed_on_missing_key
fail_closed_on_empty_key key_checked_once_before_launch single_merged_settings_keeps_hooks checkout_base_url_conflict_refused
provider_implies_no_remote provider_rejects_wrapper_from_each_source provider_model_rules hub_model_not_passed
provider_effort_accepted provider_effort_refused hub_provider_model_override hub_provider_model_checked no_base_url_override
provider_env_not_trusted provider_not_allowed no_go_pair_refused_by_work agents_provider_check doctor_provider_rows_name_only
meta_row_only_with_a_go allowed_tools_applied readme_provider_section adr_0002_provider_section
hermetic_fake_engine_only provider_config_dir_isolated provider_memory_linked provider_resume_refused provider_layer_flags
anthropic_path_unchanged deepseek_client_hub_refused deepseek_owned_hub_allowed owned_by_owner_env_not_trusted
doctor_flags_client_hub_deepseek provider_env_creds_scrubbed folder_env_creds_dropped checkout_env_creds_refused
helper_pins_hub_and_service merged_settings_removed_after_launch agents_no_go_refused no_settings_left_behind
hub_env_mismatch_refused owner_only_default_refuses config_dir_symlink_refused suite_hermetic_and_clean
kimi_qwen_rows kimi_qwen_dry_run kimi_qwen_feature_go muse_gone doctor_flags_dropped_provider
glm_minimax_rows glm_minimax_dry_run glm_minimax_no_go providers_documented glm_minimax_recorded
sp5_rows any_model_pattern openrouter_dry_run ollama_fixed_key no_key_no_word_refused model_unset_refused cloud_ids_refused any_model_agents
checkout_subagent_model_refused checkout_agent_files_checked loopback_never_proxied agent_run_on_ollama
root_settings_checked main_checkout_models_checked added_repo_agents_checked ordinary_checkouts_allowed sp5_gates sp5_keys_doctor sp5_documented"
for c in ${*:-$ALL}; do "$c"; done
echo ok
