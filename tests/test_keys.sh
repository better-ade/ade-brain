#!/bin/bash
# bin/keys: one place to set each AI tool's key. It stores through bin/secret, shows status only, and enables nothing.
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"; stub_security
K=sk-test-VALUE-123
out=$(bin/keys) || fail "list"
for t in anthropic deepseek kimi qwen glm minimax openrouter gemini; do echo "$out" | grep -qE "^$t " || fail "no $t line [$out]"; done
echo "$out" | grep -E '^deepseek ' | grep -q missing || fail "deepseek starts missing [$out]"
echo "$out" | grep -E '^anthropic ' | grep -q missing || fail "anthropic starts missing [$out]"
echo "$out" | grep -A2 -E '^anthropic ' | grep -qi "claude login" || fail "without a key anthropic uses the Claude login [$out]"
echo "$out" | grep -q "bin/keys set kimi" || fail "list says how to set a key [$out]"
for pair in anthropic:anthropic-api-key deepseek:deepseek-api-key kimi:kimi-api-key qwen:qwen-api-key gemini:gemini-api-key; do
  t=${pair%%:*}; n=${pair#*:}; printf '%s-%s\n' "$K" "$t" | bin/keys set "$t" >o 2>e || fail "set $t [$(cat e)]"
  assert_eq "$(bin/secret "$n")" "$K-$t" "$t is stored under $n"; grep -q "$K" o e && fail "set $t printed the key"; done
grep -q "$K" "$STORE.argv" && fail "a key reached a security argument"
out=$(bin/keys); echo "$out" | grep -q "$K" && fail "list printed a key"
echo "$out" | grep -E '^kimi ' | grep -q stored || fail "kimi is stored [$out]"
echo "$out" | grep -Eq '^anthropic +stored' || fail "anthropic is stored [$out]"
echo "$out" | grep -q "gemini is not connected yet" && fail "gemini is an engine now (story E1) [$out]"
echo "$out" | grep -A2 -E '^gemini ' | grep -q "not usable yet: gemini is not in HUB_PROVIDERS_ALLOWED" || fail "a stored key does not enable gemini [$out]"
echo "$out" | grep -q "HUB_PROVIDERS_ALLOWED" || fail "a stored key does not enable deepseek [$out]"
[ ! -e hub.conf ] || ! grep -q deepseek hub.conf || fail "set changed hub.conf"
printf 'HUB_PROVIDERS_ALLOWED="anthropic deepseek"\nHUB_OWNED_BY_OWNER=1\n' > hub.conf
bin/keys | grep -A1 -E '^deepseek ' | grep -q ready || fail "an allowed provider with a key is ready [$(bin/keys)]"
bin/keys forget kimi 2>/dev/null || fail "forget"; bin/secret --has kimi-api-key && fail "forget left the key"
bin/keys forget kimi >/dev/null 2>&1; assert_eq "$?" "1" "forgetting a missing key exits 1"
out=$(bin/keys set kimi "$K" 2>&1); assert_eq "$?" "2" "a key as an argument is refused"; echo "$out" | grep -q "$K" && fail "the refusal repeated the key"
out=$(bin/keys set "$K" </dev/null 2>&1); assert_eq "$?" "2" "unknown tool"; echo "$out" | grep -q "$K" && fail "a key typed as the tool was repeated"
bin/secret --has gemini-api-key || fail "forgetting kimi removed another tool's key"
printf '\n' | bin/keys set kimi >/dev/null 2>&1; assert_eq "$?" "1" "an empty key is refused"; bin/secret --has kimi-api-key && fail "an empty key was stored"
printf 'x\n' | SECURITY_FAIL=1 bin/keys set kimi >/dev/null 2>e; assert_eq "$?" "1" "a failed store exits 1"; assert_contains e "could not store" "a failed store says so"
NS="$(mktemp -d)"; for c in bash dirname sed grep awk tr cat python3 git; do ln -s "$(command -v "$c")" "$NS/$c"; done
PATH="$NS" bin/keys bogus >/dev/null 2>&1; assert_eq "$?" "2" "without security, a bad command is still a usage error"
PATH="$NS" bin/keys >/dev/null 2>e; assert_eq "$?" "1" "without security, the list stops"; assert_contains e "macOS Keychain" "it says why"
bin/keys set anthropic "$K" </dev/null >/dev/null 2>&1; assert_eq "$?" "2" "an Anthropic key as an argument is refused"
bin/keys bogus >/dev/null 2>&1; assert_eq "$?" "2" "unknown command"
in_a_hub || assert_contains README.md "bin/keys set" "README documents bin/keys"   # the template's README (story H4)
assert_contains templates/hub/CLAUDE.md "bin/keys" "hub rules name bin/keys"
# --- story K1: users are told how their keys are kept safe ---
readme_keys_safe() {
  local sec rest n p
  in_a_hub && return 0   # the template's README section (story H4)
  grep -n '^## ' README.md | grep -A1 -x '[0-9]*:## Keeping your keys safe' | tail -n 1 | grep -q ':## Handing keys to another person$' ||
    fail "README: 'Keeping your keys safe' comes just before 'Handing keys to another person'"
  sec="$(awk '/^## Keeping your keys safe$/{x=1; next} /^## /{x=0} x' README.md)"
  for p in "Type a key once, in your own terminal." "It lives in a real secret store." "\`bin/keys\` never prints it." \
           "Agents are kept away from it." "Agents are told never to read or ask for a key." "To give a key to someone, seal it."; do printf '%s' "$sec" | grep -qF -- "$p" || fail "README section says: $p"; done
  # every command and setting it names exists
  for n in set forget share; do printf '%s' "$sec" | grep -qF "bin/keys $n" || fail "README names bin/keys $n"
    grep -q "^  $n) " bin/keys || fail "bin/keys has no $n command"; done
  printf '%s' "$sec" | grep -qF 'HUB_SECRET_STORE' && grep -q 'HUB_SECRET_STORE:-' bin/lib.sh || fail "HUB_SECRET_STORE is named and read by bin/lib.sh"
  printf '%s' "$sec" | grep -qF '`0700`' && printf '%s' "$sec" | grep -qF '`0600`' || fail "README names 0700 and 0600"
  grep -q 'dirs 0700, files 0600' bin/lib.sh && grep -q '= 700 \]' bin/lib.sh && grep -q '= 600 \]' bin/lib.sh || fail "0700/0600 match bin/lib.sh"
  grep -q 'never read or print a key' templates/hub/CLAUDE.md || fail "the hub rules tell agents never to read a key, as the README says"
  printf '%s' "$sec" | grep -qF 'weaker store' && grep -q 'the weaker store' bin/doctor || fail "bin/doctor calls the file store the weaker store"
  # each deny pattern it names is one of the hub's deny rules (bin/agent's secret-file names; a folder/ is folder/**)
  rest="$(printf '%s' "$sec" | tr '\n' ' ' | sed -n 's/.*deny rules also keep secret files (\([^)]*\)).*/\1/p')"
  [ -n "$rest" ] || fail "README names the deny patterns"
  for p in $(printf '%s' "$rest" | grep -o '`[^`]*`' | tr -d '`'); do case "$p" in */) p="$p**" ;; esac
    grep -E '^names = \[' bin/agent | grep -qF "\"$p\"" || fail "README deny pattern $p is not in bin/agent's deny names"; done
}
set_says_where() {
  local line="keys: qwen stored in the Keychain; agents never see it. Share it sealed: bin/keys share <github-user> qwen"
  printf '%s\n' "$K-k1" | bin/keys set qwen >o 2>e || fail "set qwen [$(cat e)]"
  assert_eq "$(bin/secret qwen-api-key)" "$K-k1" "set qwen stores the key"
  grep -qxF -- "$line" e || fail "set qwen says where, on stderr [$(cat e)]"; grep -q "stored in" o && fail "the line is on stderr only"
  # the label comes from secret_store_label: the Linux file store names its folder
  local FH; FH="$(mktemp -d)"; chmod 700 "$FH"
  printf '%s\n' "$K-k1f" | HOME="$FH" AGENT_SECRETS_DIR= AGENT_PLATFORM=linux bin/keys set qwen >o 2>e || fail "set qwen in the file store [$(cat e)]"
  grep -qxF -- "keys: qwen stored in the file store ($FH/.config/ade/secrets); agents never see it. Share it sealed: bin/keys share <github-user> qwen" e ||
    fail "the file store's label [$(cat e)]"
  assert_eq "$(HOME="$FH" AGENT_SECRETS_DIR= AGENT_PLATFORM=linux bin/secret qwen-api-key)" "$K-k1f" "stored in the file store"
  grep -rlF -- "$K-k1f" "$FH" | grep -v "^$FH/.config/ade/secrets/" | grep -q . && fail "the value is in a file outside the store"
  rm -rf "$FH"
}
set_fail_quiet() {
  local rc
  printf 'x\n' | SECURITY_FAIL=1 bin/keys set qwen >o 2>e; assert_eq "$?" 1 "a failed store exits 1 (bin/secret's status)"
  grep -q "stored in" o e && fail "a failed store says stored in [$(cat e)]"
  printf '\n' | bin/keys set qwen >o 2>e; assert_eq "$?" 1 "a cancelled (empty) store exits 1"
  grep -q "stored in" o e && fail "a cancelled store says stored in [$(cat e)]"
  bin/keys set qwen </dev/null >o 2>e; assert_eq "$?" 1 "no input exits 1"
  grep -q "stored in" o e && fail "no input says stored in [$(cat e)]"
  # a refused store (the file store's folder is loose)
  local FH; FH="$(mktemp -d)"; chmod 700 "$FH"; mkdir -p "$FH/.config/ade/secrets"; chmod 755 "$FH/.config/ade/secrets"
  printf 'x\n' | HOME="$FH" AGENT_SECRETS_DIR= AGENT_PLATFORM=linux bin/keys set qwen >o 2>e; rc=$?; [ "$rc" != 0 ] || fail "a refused store exits non-zero"
  grep -q "stored in" o e && fail "a refused store says stored in [$(cat e)]"; rm -rf "$FH"
  # a TERM while it waits for the value: nothing stored, nothing said
  bin/secret --forget qwen-api-key >/dev/null 2>&1
  { sleep 3; printf 'sk-TERM-k1\n'; } | bin/keys set qwen >o 2>e & local pid=$!
  sleep 1; kill -TERM "$pid" 2>/dev/null; wait "$pid"; rc=$?; [ "$rc" != 0 ] || fail "a TERM exits non-zero"; sleep 3
  bin/secret --has qwen-api-key && fail "a key was stored after a TERM"; grep -q "stored" e && fail "a TERM says stored [$(cat e)]"
  return 0
}
set_no_value() {
  local V="$K-nolk-$$" FH; FH="$(mktemp -d)"; chmod 700 "$FH"
  : > "$STORE.argv"
  # every command the scripts start goes through a wrapper that logs its arguments and environment (none is called by
  # an absolute path, so PATH reaches them all)
  local W c r E; W="$(mktemp -d)"; : > "$W.log"; E="$(type -P env)"   # the wrappers log with the real env
  for c in security pass gpg python3 cat mv cp chmod rm mkdir stat id dirname basename uname sed grep awk tr head tail cut \
           sort git mktemp ls find env echo printf tee date wc readlink realpath perl xargs; do r="$(type -P "$c")" || continue
    # (not what the test's own Keychain stub runs: the real security reads its commands on stdin)
    printf '#!/bin/bash\ncase "$(ps -o command= -p $PPID)" in *%q*) ;; *) { printf "ARGV %%s\\n" "$0 $*"; %q; } >> %q ;; esac\nexec %q "$@"\n' \
      "$(dirname "$STORE")/security" "$E" "$W.log" "$r" > "$W/$c"; chmod +x "$W/$c"; done
  [ -z "$(grep -nE '(^|[;|&(!] *|\$\()/(usr/|opt/)?s?bin/' bin/keys bin/secret bin/lib.sh | grep -v ':1:#!')" ] ||
    fail "bin/keys, bin/secret and bin/lib.sh call nothing by an absolute path"
  printf '%s\n' "$V" | PATH="$W:$PATH" env SHELLOPTS=xtrace bin/keys set deepseek >o 2>e || fail "set under xtrace [$(head -c 300 e)]"
  printf '%s\n' "$V" | PATH="$W:$PATH" bin/keys set qwen >>o 2>>e || fail "set qwen"
  printf '%s\n' "$V" | PATH="$W:$PATH" HOME="$FH" AGENT_SECRETS_DIR= AGENT_PLATFORM=linux env SHELLOPTS=xtrace bin/keys set gemini >>o 2>>e ||
    fail "set gemini in the file store"
  grep -q '^ARGV .*/security -i' "$W.log" && grep -q '^ARGV .*/mv ' "$W.log" || fail "the wrappers saw the store's commands"
  grep -qF -- "$V" "$W.log" && fail "the value reached a process argument or environment: $(grep -F -- "$V" "$W.log" | head -n 3)"
  grep -qF -- "$V" o e && fail "the value was printed"
  grep -qF -- "$V" "$STORE.argv" && fail "the value reached a process argument"
  grep -q 'stored in' e || fail "the line was printed"
  # outside the stores: the Keychain stub's file and the file store's folder
  # (the whole TMPDIR only under tests/run.sh, which gives each test file its own)
  local where=("$(dirname "$HUB")" "$(dirname "$STORE")" "$FH" "$CLAUDE_HOME"); case "${TMPDIR:-}" in */ade-test.*) where+=("$TMPDIR") ;; esac
  outside() { grep -rlF -- "$V" "${where[@]}" 2>/dev/null | grep -v "^$FH/.config/ade/secrets/" | grep -vxF -- "$STORE"; }
  [ -z "$(outside)" ] || fail "the value is in a file outside the store: $(outside)"
  git grep --untracked -qF -- "$V" && fail "the value is in the hub (git grep)"
  rm -rf "$FH" "$W" "$W.log"
}
# --- story SP2: Kimi and Qwen keys; Muse gone ---
kimi_qwen_keys() {
  local t n out V="$K-sp2-$$"
  for t in kimi qwen; do bin/keys forget "$t" >/dev/null 2>&1; done
  out=$(bin/keys) || fail "list"
  for t in kimi qwen; do echo "$out" | grep -E "^$t " | grep -q missing || fail "$t starts missing [$out]"; done
  for t in kimi qwen; do n="$t-api-key"; printf '%s-%s\n' "$V" "$t" | bin/keys set "$t" >o 2>e || fail "set $t [$(cat e)]"
    assert_eq "$(bin/secret "$n")" "$V-$t" "$t is stored under $n"; grep -qF -- "$V" o e && fail "set $t printed the key"; done
  out=$(bin/keys); echo "$out" | grep -qF -- "$V" && fail "list printed a key"
  for t in kimi qwen; do echo "$out" | grep -E "^$t " | grep -q stored || fail "$t is stored [$out]"
    echo "$out" | grep -A2 -E "^$t " | grep -q "not usable yet" || fail "a stored key does not enable $t [$out]"; done
  grep -qF -- "$V" "$STORE.argv" && fail "a key reached a security argument"
  return 0
}
# --- story K4: a key of your own (bin/keys set fishaudio), stored and listed under its own name ---
other_key_set() {
  local V="$K-k4-$$" line='keys: fishaudio stored in the Keychain; agents never see it. Share it sealed: bin/keys share <github-user> fishaudio. A script reads it at run time: $(bin/secret fishaudio)'
  printf '%s\n' "$V" | bin/keys set fishaudio >o 2>e || fail "set fishaudio [$(cat e)]"
  assert_eq "$(bin/secret fishaudio)" "$V" "fishaudio is stored under its own name"
  grep -qxF -- "$line" e || fail "set fishaudio says where, and that bin/secret fishaudio reads it [$(cat e)]"
  grep -qF -- "$V" o e && fail "set fishaudio printed the value"
  grep -qF -- "$V" "$STORE.argv" && fail "the value reached a security argument"
  return 0
}
other_key_listed() {
  local FH V="$K-k4l-$$" out n; FH="$(mktemp -d)"; chmod 700 "$FH"
  fs() { HOME="$FH" AGENT_SECRETS_DIR= AGENT_PLATFORM=linux "$@"; }   # the file store: the Keychain stub cannot list
  printf '%s\n' "$V" | fs bin/keys set fishaudio >/dev/null 2>e || fail "set fishaudio in the file store [$(cat e)]"
  printf '%s\n' "$V-kimi" | fs bin/keys set kimi >/dev/null 2>&1 || fail "set kimi in the file store"
  # stored straight through bin/secret: a server password, a key-shaped name, a tool's name; none is a key of your own
  for n in ssh.web "sk-""abcdefghijklmnopqrs1" telegram; do printf '%s\n' "$V-x" | fs bin/secret --set "$n" >/dev/null 2>&1 || fail "bin/secret --set $n"; done
  out="$(fs bin/keys)" || fail "list in the file store [$out]"
  echo "$out" | grep -qxE 'fishaudio +stored +fishaudio' || fail "lists fishaudio, its name only [$out]"
  echo "$out" | grep -A1 -E '^fishaudio ' | grep -qF 'bin/secret fishaudio' || fail "says that bin/secret fishaudio reads it [$out]"
  echo "$out" | grep -qxE 'kimi +stored +kimi-api-key' || fail "kimi is still a tool line [$out]"
  echo "$out" | grep -qF -- "$V" && fail "the list printed a value [$out]"
  echo "$out" | grep -qE '^(kimi-api-key|ssh\.web) ' && fail "the list shows a tool secret or a server password as a key of your own [$out]"
  echo "$out" | grep -qF "sk-""abcdefghijklmnopqrs1" && fail "the list repeated a key-shaped name [$out]"
  echo "$out" | grep -qE '^telegram +stored' && fail "a secret named like a tool reads as the tool's key [$out]"
  rm -rf "$FH"; return 0
}
other_key_forget() {
  printf 'x-k4f\n' | bin/keys set fishaudio >/dev/null 2>&1; bin/secret --has fishaudio || fail "fishaudio is stored before forget"
  bin/keys forget fishaudio >/dev/null 2>e || fail "forget fishaudio [$(cat e)]"
  bin/secret --has fishaudio && fail "forget left fishaudio"
  bin/keys forget fishaudio >/dev/null 2>&1; assert_eq "$?" 1 "forgetting a missing key of your own exits 1"
  return 0
}
other_key_name_refused() {
  local n i=0 V="$K-k4r-$$"; cp "$STORE" "$STORE.k4"
  # uppercase, 25 characters, 32 hex, 5 digits, a server password, a tool's secret, a key, a key only the scan sees
  for n in FishAudio abcdefghijklmnopqrstuvwxy deadbeef0123456789abcdef01234567 fish12345 ssh.web kimi-api-key \
           "sk-""ant-api03-abcdefghijklmnopqrstuvwxyz" "sk-""abcdefghijklmnopqrs1"; do i=$((i + 1))
    printf '%s-%s\n' "$V" "$i" | bin/keys set "$n" >o 2>e; assert_eq "$?" 2 "set: name $i is refused"
    grep -qF -- "$n" o e && fail "set repeated refused name $i [$(cat e)]"
    bin/keys forget "$n" >o 2>e; assert_eq "$?" 2 "forget: name $i is refused"
    grep -qF -- "$n" o e && fail "forget repeated refused name $i [$(cat e)]"
  done
  cmp -s "$STORE" "$STORE.k4" || fail "a refused name changed the store"
  grep -qF -- "$V" "$STORE" "$STORE.argv" && fail "a refused name's value reached the store"
  rm -f "$STORE.k4"; return 0
}
other_key_scan_unsure() {
  local P; P="$(mktemp -d)"; printf '#!/bin/sh\nexit 1\n' > "$P/python3"; chmod +x "$P/python3"   # no usable python3
  bin/secret --forget fishaudio >/dev/null 2>&1
  printf 'x-k4u\n' | PATH="$P:$PATH" bin/keys set fishaudio >o 2>e; assert_eq "$?" 2 "a name the scan cannot check is refused"
  grep -qF "not a name for a key of your own" e || fail "the refusal says why [$(cat e)]"
  bin/secret --has fishaudio && fail "a name the scan could not check was stored"
  rm -rf "$P"; return 0
}
# review F2: the Keychain's list reads each dump-keychain item whole (Apple's order: an item's "acct" before its "svce");
# another app's item and an internet password are never this hub's keys
other_key_keychain_listed() {
  local out D="$REPO/tests/fixtures/keychain-dump.txt"
  out="$(SECURITY_DUMP="$D" AGENT_KEYCHAIN_SERVICE=hub bin/keys)" || fail "list [$out]"
  echo "$out" | grep -qxE 'fishaudio +stored +fishaudio' || fail "lists the hub's fishaudio from the Keychain [$out]"
  echo "$out" | grep -qE '^(alice|bob-work) ' && fail "lists another app's account or an internet password [$out]"
  assert_eq "$(SECURITY_DUMP="$D" AGENT_KEYCHAIN_SERVICE=hub bin/secret --list | tr '\n' ' ')" "fishaudio kimi-api-key " \
    "bin/secret --list names this hub's items only"
  return 0
}
# review F4: the name rule spells out a-z, so a UTF-8 locale (glibc's [a-z] takes é) cannot widen it
other_key_name_ascii() {
  locale -a 2>/dev/null | grep -qixE 'en_US\.utf-?8' || { echo "skip other_key_name_ascii: no en_US.UTF-8 locale"; return 0; }
  local n="fish""é"; cp "$STORE" "$STORE.k4a"
  printf 'x-k4a\n' | LC_ALL=en_US.UTF-8 bin/keys set "$n" >o 2>e; assert_eq "$?" 2 "a name with é is refused under en_US.UTF-8"
  grep -qF -- "$n" o e && fail "the refusal repeated the name [$(cat e)]"
  cmp -s "$STORE" "$STORE.k4a" || fail "a refused name changed the store"
  rm -f "$STORE.k4a"; return 0
}
# --- story SP4: GLM and MiniMax keys ---
glm_minimax_keys() {
  local t n src out V="$K-sp4-$$"
  for t in glm minimax; do bin/keys forget "$t" >/dev/null 2>&1; done
  out=$(bin/keys) || fail "list"
  for t in glm minimax; do case "$t" in glm) src="z.ai, a Standard API key (pay as you go)" ;; *) src="platform.minimax.io, an M Plan key" ;; esac
    echo "$out" | grep -E "^$t " | grep -q missing || fail "$t starts missing [$out]"
    echo "$out" | grep -A2 -E "^$t " | grep -qF "$src" || fail "the list says where to get the $t key [$out]"; done
  for t in glm minimax; do n="$t-api-key"; printf '%s-%s\n' "$V" "$t" | bin/keys set "$t" >o 2>e || fail "set $t [$(cat e)]"
    assert_eq "$(bin/secret "$n")" "$V-$t" "$t is stored under $n"; grep -qF -- "$V" o e && fail "set $t printed the key"
    bin/secret --has "$t" && fail "set $t stored a key of your own named $t"
    # the tool's secret name is no name for a key of your own either
    printf 'x\n' | bin/keys set "$n" >/dev/null 2>&1; assert_eq "$?" 2 "bin/keys set $n is refused"
    assert_eq "$(bin/secret "$n")" "$V-$t" "a refused name left the $t key alone"; done
  out=$(bin/keys); echo "$out" | grep -qF -- "$V" && fail "list printed a key"
  for t in glm minimax; do echo "$out" | grep -qxE "$t +stored +$t-api-key" || fail "$t is stored, as a tool [$out]"
    echo "$out" | grep -A2 -E "^$t " | grep -q "not usable yet" || fail "a stored key does not enable $t [$out]"
    echo "$out" | grep -qF "bin/secret $t " && fail "$t is listed as a key of your own [$out]"; done
  grep -qF -- "$V" "$STORE.argv" && fail "a key reached a security argument"
  for t in glm minimax; do bin/keys forget "$t" >/dev/null 2>&1 || fail "forget $t"; bin/secret --has "$t-api-key" && fail "forget $t left the key"; done
  return 0
}
# SP4 fix round: a hub that stored a key of its own as "minimax" before minimax was a tool (a tool's bare name): the list, set
# and forget say so, with commands that work, and nothing is renamed, moved or removed
own_key_under_tool_name() {
  local O="$K-own-$$" N="$K-tool-$$" FH out w t; FH="$(mktemp -d)"; chmod 700 "$FH"
  fs() { HOME="$FH" AGENT_SECRETS_DIR= AGENT_PLATFORM=linux "$@"; }   # the file store: the Keychain stub cannot list
  says() { printf '%s\n' "$1" | grep -q "own.*stored as $2:.*bin/secret $2 reads it.*bin/secret --forget $2 removes it"; }
  out=$(fs bin/keys); says "$out" minimax && fail "a note with no such secret [$out]"
  printf '%s\n' "$O" | fs bin/secret --set minimax >/dev/null 2>&1 || fail "the own minimax key is stored"
  # the list: the tool stays missing, and the next lines name the own key, once
  out=$(fs bin/keys); echo "$out" | grep -qE "^minimax +missing +minimax-api-key" || fail "the own key is not the tool's [$out]"
  says "$(echo "$out" | awk '/^minimax /{p=1; print; next} /^[^ ]/{p=0} p')" minimax || fail "the list does not name the own minimax key [$out]"
  assert_eq "$(echo "$out" | grep -c 'stored as')" 1 "one note, for the one tool it is about"
  # forget with no tool key: still exit 1, and it says what is stored
  out=$(fs bin/keys forget minimax 2>&1); assert_eq "$?" 1 "no tool key to forget"
  echo "$out" | grep -q "no key stored for minimax" || fail "forget says the tool has no key [$out]"; says "$out" minimax || fail "forget does not name the own key [$out]"
  assert_eq "$(fs bin/secret minimax)" "$O" "forget left the own key"
  # set: the tool's key is stored next to it
  out=$(printf '%s\n' "$N" | fs bin/keys set minimax 2>&1) || fail "set minimax [$out]"; says "$out" minimax || fail "set does not name the own key [$out]"
  assert_eq "$(fs bin/secret minimax)/$(fs bin/secret minimax-api-key)" "$O/$N" "both are stored, each under its name"
  w=$(fs bin/keys); says "$w" minimax || fail "the list names the own key next to a stored tool key [$w]"
  # forget with a tool key: only that one goes, and the own one is named
  out="$out$w$(fs bin/keys forget minimax 2>&1)"; fs bin/secret --has minimax-api-key && fail "forget removed nothing"
  says "$(fs bin/keys forget minimax 2>&1)" minimax || fail "forget names the own key"; assert_eq "$(fs bin/secret minimax)" "$O" "the own key is still there"
  printf '%s' "$out" | grep -qF -e "$O" -e "$N" && fail "a value was printed"
  # the command it names removes it; then nothing is said. The same for any tool's bare name, the first (optional) one too
  fs bin/secret --forget minimax >/dev/null 2>&1 || fail "the named command removes it"; says "$(fs bin/keys)" minimax && fail "still named after it is gone"
  for t in anthropic deepseek openrouter; do printf '%s\n' "$O" | fs bin/secret --set "$t" >/dev/null 2>&1; says "$(fs bin/keys)" "$t" || fail "a secret under $t is not named"; fs bin/secret --forget "$t" >/dev/null 2>&1; done
  rm -rf "$FH"; return 0
}
# SP5 AC7, the bin/keys half: openrouter is a tool; ollama is a provider that takes no key
sp5_keys() {
  local out; bin/secret --forget openrouter-api-key >/dev/null 2>&1; out=$(bin/keys)
  echo "$out" | grep -qE "^openrouter +missing +openrouter-api-key" || fail "openrouter starts missing [$out]"
  echo "$out" | grep -A1 -E "^openrouter " | grep -q "bin/keys set openrouter (key from openrouter.ai/keys)" || fail "openrouter: how to set it and where to get the key [$out]"
  echo "$out" | grep -qi ollama && fail "ollama is listed [$out]"
  printf '%s-or\n' "$K" | bin/keys set openrouter >o 2>e || fail "set openrouter [$(cat e)]"
  assert_eq "$(bin/secret openrouter-api-key)" "$K-or" "openrouter is stored under openrouter-api-key"
  out=$(bin/keys); echo "$out" | grep -qE "^openrouter +stored +openrouter-api-key" || fail "openrouter is stored [$out]"
  { cat o e; echo "$out"; } | grep -qF -- "$K" && fail "bin/keys printed the key"
  printf '%s-ol\n' "$K" | bin/keys set ollama >o 2>e; assert_eq "$?" 2 "bin/keys set ollama is refused"
  grep -q "ollama needs no key" e || fail "the refusal says why [$(cat e)]"; grep -qF -- "$K" o e && fail "the refusal printed the key"
  bin/secret --has ollama && fail "bin/keys set ollama stored it"
  case " $(. bin/lib.sh; key_tools) " in *" ollama "*) fail "ollama is a key tool" ;; esac
  bin/keys forget openrouter >/dev/null 2>&1 || fail "forget openrouter"; bin/secret --has openrouter-api-key && fail "forget left the key"
  return 0
}
# SP5, a hub from before: story K4 let a person store a key of their own named ollama. It is still listed as theirs and
# removable (share --all: test_keys_share.sh); only a new one under that name is refused, so it is not taken for the provider's
own_key_named_ollama() {
  local O="$K-own-ollama" FH out; FH="$(mktemp -d)"; chmod 700 "$FH"
  fs() { HOME="$FH" AGENT_SECRETS_DIR= AGENT_PLATFORM=linux "$@"; }   # the file store: the Keychain stub cannot list
  printf '%s\n' "$O" | fs bin/secret --set ollama >/dev/null 2>&1 || fail "the own ollama key is stored"
  out=$(fs bin/keys); echo "$out" | grep -A1 -E "^ollama +stored +ollama$" | grep -q "your own key: bin/secret ollama reads it" || fail "the own ollama key is not listed as the person's [$out]"
  printf 'x\n' | fs bin/keys set ollama >/dev/null 2>e; assert_eq "$?" 2 "set is refused with an own ollama key stored"
  grep -qF "bin/secret --set ollama" e || fail "set does not say how to replace an own key of that name [$(cat e)]"
  assert_eq "$(fs bin/secret ollama)" "$O" "the own key is unchanged"
  fs bin/keys forget ollama >/dev/null 2>e || fail "the own ollama key cannot be removed [$(cat e)]"
  fs bin/secret --has ollama && fail "forget left the own ollama key"; fs bin/keys | grep -q '^ollama' && fail "still listed after it is gone"
  printf '%s' "$out$(cat e)" | grep -qF -- "$O" && fail "a value was printed"
  rm -rf "$FH"
}
# muse is no tool (story SP2); ade-cli still reads "<name> stored" as its provider key, so it is not a name for a key
# of your own either (story K4, review F1 (a))
muse_gone() {
  local out; out=$(bin/keys)
  echo "$out" | grep -qE "^muse " && fail "bin/keys lists muse [$out]"
  printf 'x\n' | bin/keys set muse >/dev/null 2>&1; assert_eq "$?" 2 "bin/keys set muse is refused"
  bin/secret --has muse && fail "bin/keys set muse stored it"
  . bin/lib.sh; key_secret muse >/dev/null && fail "muse has a key name"
  case " $(key_tools) " in *" muse "*) fail "muse is a key tool [$(key_tools)]" ;; esac
  return 0
}
readme_keys_safe; set_says_where; set_fail_quiet; set_no_value; kimi_qwen_keys; glm_minimax_keys; own_key_under_tool_name
sp5_keys; own_key_named_ollama
other_key_set; other_key_listed; other_key_forget; other_key_name_refused; other_key_scan_unsure
other_key_keychain_listed; other_key_name_ascii; muse_gone
echo ok
