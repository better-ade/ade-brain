#!/bin/bash
# Story OP1: the 1password store in bin/secret (HUB_SECRET_STORE=1password; contract in .ade/context/platform.md,
# "Secrets"). bash tests/test_secret_op.sh [check ...] runs only the named checks (all of them by default).
# A stand-in `op` on PATH, never the real one: the PATH below holds no other op, and the stand-in reaches no account,
# app or network. Two sentinels: VAL is a stored value (it may only reach bin/secret's stdout); NOISE is what the
# stand-in puts on its stderr and in every field nobody asked for (it may reach no output at all).
. "$(dirname "$0")/helpers.sh"
make_hub; cd "$HUB"
stub_security   # a stray Keychain call meets the fake, never the login keychain
SEC="$(dirname "$STORE")"
S="$(mktemp -d)"; S="$(cd "$S" && pwd -P)"; O="$S/op"; mkdir -p "$S/bin" "$S/home" "$S/state" "$O"
export HOME="$S/home" AGENT_STATE="$S/state" S
unset HUB_OP_TIMEOUT HUB_OP_VAULT
# the system tools without any op: a folder that holds one is replaced by a copy of its links without it
SYS=""; for d in /usr/bin /bin; do
  if [ -e "$d/op" ]; then c="$(mktemp -d)"; for f in "$d"/*; do [ "${f##*/}" = op ] || ln -s "$f" "$c/${f##*/}" 2>/dev/null; done; d="$c"; fi
  SYS="${SYS:+$SYS:}$d"; done
NOOP="$SEC:$SYS"; export PATH="$S/bin:$NOOP"
VAL="op-VALUE-$RANDOM$RANDOM-c0ffee"; VAL2="op-VALUE2-$RANDOM$RANDOM-beef"; NOISE="op-NOISE-$RANDOM$RANDOM-feed"
printf '%s' "$NOISE" > "$O/noise"
# the stand-in: vaults are the lines of $O/vaults; an item is the file $O/items/<vault>/<title> (its value). Knobs, files
# in $O: locked (every call fails, as a locked or signed-out app does), sleep.<call> (seconds before answering: vault,
# list, read), nofield.<title> (the item has no field password). Every call logs its argv ($O/argv), its whole
# environment ($O/env) and its pid ($O/pids); an unexpected call is logged to $O/unexpected and fails.
cat > "$S/bin/op" <<'STUB'
#!/bin/bash
O="$S/op"; printf '%s\n' "$*" >> "$O/argv"; { env; echo ---; } >> "$O/env"; echo "$$" >> "$O/pids"
N="$(cat "$O/noise")"
case "${1:-} ${2:-}" in "vault list") call=vault ;; "item list") call=list ;; "read "*) call=read ;; *) call="" ;; esac
[ -n "$call" ] && [ "${1:-}" != --version ] || { echo "$*" >> "$O/unexpected"; echo "[ERROR] stand-in: unexpected call ($N)" >&2; exit 2; }
s="$(cat "$O/sleep.$call" 2>/dev/null)"; [ -z "$s" ] || sleep "$s" </dev/null >/dev/null 2>&1
echo "[ERROR] 2026/12/10 12:00:00 a note on stderr ($N)" >&2
[ ! -e "$O/locked" ] || { echo "[ERROR] authorization prompt dismissed, please try again ($N)" >&2; exit 1; }
vid() { printf 'v%s' "$(printf '%s' "$1" | cksum | cut -d' ' -f1)"; }
vault_of() { local v; while IFS= read -r v; do [ -n "$v" ] || continue; [ "$1" = "$v" ] || [ "$1" = "$(vid "$v")" ] && { printf '%s' "$v"; return 0; }; done < "$O/vaults"; return 1; }
opt() { local want="$1"; shift; while [ $# -gt 0 ]; do [ "$1" = "$want" ] && { printf '%s' "${2:-}"; return 0; }; shift; done; return 1; }
case "$call" in
  vault) [ "$(opt --format "$@")" = json ] || { echo "[ERROR] JSON only ($N)" >&2; exit 2; }
    printf '['; sep=""
    while IFS= read -r v; do [ -n "$v" ] || continue
      printf '%s\n  {"id": "%s", "name": "%s", "content_version": 7, "type": "USER_CREATED", "description": "%s"}' "$sep" "$(vid "$v")" "$v" "$N"; sep=","
    done < "$O/vaults"; printf '\n]\n' ;;
  list) [ "$(opt --format "$@")" = json ] && v="$(vault_of "$(opt --vault "$@")")" || { echo "[ERROR] no vault given, or no such vault ($N)" >&2; exit 1; }
    printf '['; sep=""
    for p in "$O/items/$v"/*; do [ -f "$p" ] || continue; t="${p##*/}"
      printf '%s\n  {"id": "i%s", "title": "%s", "version": 2, "vault": {"id": "%s", "name": "%s"}, "category": "PASSWORD", "last_edited_by": "%s", "additional_information": "%s", "tags": ["%s"]}' \
        "$sep" "$(printf '%s' "$t" | cksum | cut -d' ' -f1)" "$t" "$(vid "$v")" "$v" "$N" "$N" "$N"; sep=","
    done; printf '\n]\n' ;;
  read) r="${2:-}"; [ $# -eq 2 ] && [ "${r#op://}" != "$r" ] || { echo "[ERROR] not a secret reference ($N)" >&2; exit 1; }
    r="${r#op://}"; v="$(vault_of "${r%%/*}")"; r="${r#*/}"; t="${r%%/*}"; f="${r#*/}"
    [ -n "$v" ] && [ "$f" = password ] && [ -f "$O/items/$v/$t" ] && [ ! -e "$O/nofield.$t" ] || { echo "[ERROR] could not read secret 'op://...': no such item or field ($N)" >&2; exit 1; }
    cat "$O/items/$v/$t"; echo ;;
esac
STUB
chmod +x "$S/bin/op"
item() { mkdir -p "$O/items/$1"; printf '%s' "$3" > "$O/items/$1/$2"; }   # <vault> <title> <value>
printf 'Private\nShared Team\n' > "$O/vaults"
item Private ade.hub.api-token "$VAL"; item Private ade.hub.second "$VAL2"; item Private ade.other.third "$VAL2"
item Private unrelated "$VAL2"; item "Shared Team" ade.hub.api-token "$VAL"
conf() { printf 'HUB_SECRET_STORE=1password\nHUB_OP_VAULT=%s\n' "$(printf '%q' "${1-Private}")" > hub.conf; rm -f .local/hub.conf; }
reset_op() { rm -f "$O/argv" "$O/env" "$O/pids" "$O/unexpected" "$O/locked" "$O"/sleep.* "$O"/nofield.*; }
calls() { cat "$O/argv" 2>/dev/null; }
no_op_call() { [ ! -s "$O/argv" ] || fail "$1: op was called: $(calls)"; }
# clean <what> <file|-> ...: no sentinel (VAL, VAL2, NOISE) in the files (- is stdin)
clean() { local w="$1" f; shift; for f in "$@"; do
  if [ "$f" = - ]; then f="$S/clean.in"; cat > "$f"; fi
  grep -qF -e "$VAL" -e "$VAL2" -e "$NOISE" -- "$f" && fail "$w: a sentinel in $f: $(cat "$f")"; done; rm -f "$S/clean.in"; return 0; }
lib() { bash -c ". bin/lib.sh; $1"; }
# sshref <rc> <what>: bin/secret refused a server password in an agent session (exit 1, says why, called no op, no value)
sshref() { assert_eq "$1" 1 "$2: refused in an agent session"; assert_contains "$S/err" "server password" "$2: says why"
  no_op_call "$2"; clean "$2" "$S/out" "$S/err"; }
assert_eq "$(command -v op)" "$S/bin/op" "the stand-in is the only op on PATH"
assert_eq "$(PATH="$NOOP" /bin/bash -c 'command -v op')" "" "no op on the test's PATH without the stand-in"

store_accepted() {   # AC1
  conf; reset_op
  assert_eq "$(lib secret_store)" 1password "1password is a store"
  assert_eq "$(lib secret_store_refusal)" "" "usable with op on PATH and HUB_OP_VAULT"
  lib secret_store_label | grep -qF '1Password (vault Private)' || fail "the label names 1Password and the vault: $(lib secret_store_label)"
  printf 'HUB_SECRET_STORE=bogus\n' > hub.conf; bin/secret --list >/dev/null 2> "$S/err"; assert_eq "$?" 1 "an unknown store"
  assert_contains "$S/err" "it must be keychain, pass, file or 1password" "the invalid-store message lists 1password"
  # the environment cannot choose the store or the vault, nor can .local/hub.conf
  rm -f hub.conf; assert_eq "$(HUB_SECRET_STORE=1password HUB_OP_VAULT=Private lib secret_store)" keychain "the environment cannot choose the store"
  printf 'HUB_SECRET_STORE=1password\n' > hub.conf; HUB_OP_VAULT=Private bin/secret --list >/dev/null 2> "$S/err"; assert_eq "$?" 1 "no vault in hub.conf"
  assert_contains "$S/err" "HUB_SECRET_STORE=1password needs HUB_OP_VAULT in hub.conf" "the environment cannot name the vault"
  mkdir -p .local; printf 'HUB_SECRET_STORE=1password\nHUB_OP_VAULT=Private\n' > .local/hub.conf; rm -f hub.conf
  assert_eq "$(lib secret_store)" keychain ".local/hub.conf cannot choose the store"
  printf 'HUB_SECRET_STORE=1password\n' > hub.conf; printf 'HUB_OP_VAULT=Private\n' > .local/hub.conf
  bin/secret --list >/dev/null 2> "$S/err"; assert_eq "$?" 1 ".local/hub.conf cannot name the vault"; rm -f .local/hub.conf
  lib hub_policy_vars | tr ' ' '\n' | grep -qx HUB_OP_VAULT || fail "HUB_OP_VAULT is a hub policy variable"
  lib checkout_gate_vars | tr ' ' '\n' | grep -qx HUB_OP_VAULT || fail "a checkout's settings may not set HUB_OP_VAULT"
  lib checkout_gate_vars | tr ' ' '\n' | grep -qx HUB_SECRET_STORE || fail "nor HUB_SECRET_STORE"
  # the other stores work as before: the Keychain (the fake security) and the file store
  rm -f hub.conf; printf 'kv-1\n' | bin/secret --set k1 2>/dev/null || fail "the Keychain store still sets"
  assert_eq "$(bin/secret k1)" kv-1 "the Keychain store still reads"
  printf 'HUB_SECRET_STORE=file\n' > hub.conf; printf 'fv-1\n' | bin/secret --set f1 2>/dev/null || fail "the file store still sets"
  assert_eq "$(bin/secret f1)" fv-1 "the file store still reads"; bin/secret --list | grep -qx f1 || fail "the file store still lists"
  no_op_call "the other stores"; rm -rf "$HOME/.config"; rm -f hub.conf
}
get_by_reference() {   # AC2
  conf; reset_op
  got="$(bin/secret api-token 2> "$S/err")"; assert_eq "$?" 0 "get exits 0"
  [ "$got" = "$VAL" ] || fail "get prints the stored value (got another)"
  grep -qxF 'read op://Private/ade.hub.api-token/password' "$O/argv" || fail "op read with the reference in argv: $(calls)"
  assert_eq "$(calls)" "$(printf 'vault list --format json\nread op://Private/ade.hub.api-token/password')" "one check, then one read"
  clean "get: stderr" "$S/err"; clean "get: op argv" "$O/argv"; clean "get: op environment" "$O/env"
  # a vault name with a space is one argument
  conf "Shared Team"; reset_op; got="$(bin/secret api-token 2> "$S/err")"; assert_eq "$?" 0 "get from a vault with a space"
  [ "$got" = "$VAL" ] || fail "the value from Shared Team"; grep -qxF 'read op://Shared Team/ade.hub.api-token/password' "$O/argv" || fail "the reference: $(calls)"
  # a vault named by its id
  conf "$(bash -c 'printf "v%s" "$(printf "%s" Private | cksum | cut -d" " -f1)"')"; reset_op
  got="$(bin/secret api-token 2> "$S/err")"; assert_eq "$?" 0 "get from a vault named by its id: $(cat "$S/err")"
}
has_list_names_only() {   # AC3
  conf; reset_op
  bin/secret --has api-token > "$S/out" 2> "$S/err" || fail "--has a stored name: $(cat "$S/err")"
  bin/secret --has third >> "$S/out" 2>> "$S/err"; assert_eq "$?" 1 "--has another service's item"
  bin/secret --has nope >> "$S/out" 2>> "$S/err"; assert_eq "$?" 1 "--has a missing name"
  assert_eq "$(cat "$S/out" "$S/err")" "" "--has prints nothing"
  got="$(bin/secret --list 2> "$S/err")"; assert_eq "$?" 0 "--list exits 0"
  assert_eq "$got" "$(printf 'api-token\nsecond')" "--list prints this hub's bare names only"
  clean "--has/--list: stdout" - <<< "$got"; clean "--has/--list: output" "$S/out" "$S/err"
  calls | grep -v -e '^vault list --format json$' -e '^item list --vault Private --format json$' && fail "--has and --list call op item list only (after the check): $(calls)"
  calls | grep -q '^item list' || fail "--has and --list use op item list"
  clean "--has/--list: op argv" "$O/argv"; clean "--has/--list: op environment" "$O/env"
}
set_and_forget_refuse() {   # AC4
  conf; reset_op
  out="$(printf '%s\n' "$VAL" | { bin/secret --set fresh 2> "$S/err"; echo "rc=$?"; cat; })"
  printf '%s\n' "$out" | grep -qx 'rc=3' || fail "--set exits 3: $out"
  printf '%s\n' "$out" | grep -qxF -- "$VAL" || fail "--set read the value from stdin"
  assert_contains "$S/err" "add the item ade.hub.fresh in the 1Password app (field password); bin/secret never passes a value to op" "--set says where to add it"
  grep -q 'value for' "$S/err" && fail "--set prompted for a value"
  clean "--set: stderr" "$S/err"; no_op_call "--set"; [ ! -e "$O/items/Private/ade.hub.fresh" ] || fail "--set stored something"
  bin/secret --forget api-token 2> "$S/err"; assert_eq "$?" 3 "--forget exits 3"
  assert_contains "$S/err" "delete the item in 1Password; bin/secret never deletes there" "--forget says where"
  no_op_call "--forget"; [ -f "$O/items/Private/ade.hub.api-token" ] || fail "--forget removed the item"
  # op missing, or no vault: still the same refusal, still no op
  out="$(printf '%s\n' "$VAL" | { PATH="$NOOP" bin/secret --set fresh 2> "$S/err"; echo "rc=$?"; cat; })"
  printf '%s\n' "$out" | grep -qx 'rc=3' || fail "--set without op exits 3: $out"; no_op_call "--set without op"
}
no_value_anywhere() {   # AC5
  conf; reset_op; mkdir -p journal
  got="$(bin/secret api-token 2> "$S/e1")"; [ "$got" = "$VAL" ] || fail "the value read"
  bin/secret --has second 2> "$S/e2" || fail "--has"; bin/secret --list > "$S/o3" 2> "$S/e3"
  printf '%s\n' "$VAL" | bin/secret --set second > "$S/o4" 2> "$S/e4"
  printf '%s\n' "$VAL" | bin/keys set mine-one > "$S/o5" 2> "$S/e5"
  CLAUDECODE=1 bin/secret second > /dev/null 2> "$S/e6"
  [ -s "$O/argv" ] && [ -s "$O/env" ] || fail "the stand-in logged nothing"
  grep -qF -e "$VAL" -e "$VAL2" -- "$O/argv" && fail "a value in op's argv: $(calls)"
  grep -qF -e "$VAL" -e "$VAL2" -- "$O/env" && fail "a value in op's environment"
  # no file anywhere under the test's temp folder (hub, journal, state, logs, HOME, the stores) holds a value, except
  # the stand-in's own items (1Password's vault)
  hits="$(grep -rlF -e "$VAL" -e "$VAL2" -- "$TMPDIR" 2>/dev/null | grep -vF "$O/items/")"
  assert_eq "$hits" "" "no file, log or journal holds a value"
  clean "no_value_anywhere: outputs" "$S/e1" "$S/e2" "$S/o3" "$S/e3" "$S/o4" "$S/e4" "$S/o5" "$S/e5" "$S/e6"
}
failures() {   # AC6
  local v
  conf; reset_op; got="$(PATH="$NOOP" bin/secret api-token 2> "$S/err")"; assert_eq "$?" 1 "op missing"
  assert_contains "$S/err" "HUB_SECRET_STORE=1password, but the op command is not installed" "op missing: the message"
  assert_eq "$got" "" "op missing: no output"; clean "op missing" "$S/err"
  for v in '' 'a/b' '../x' '-v' ' lead' 'trail ' 'x?y' 'op://x' "$(printf 'a\nb')" "$(printf '%0129d' 0)"; do
    conf "$v"; reset_op; bin/secret api-token > "$S/out" 2> "$S/err"; assert_eq "$?" 1 "HUB_OP_VAULT [$v]"
    assert_contains "$S/err" "HUB_SECRET_STORE=1password needs HUB_OP_VAULT in hub.conf" "HUB_OP_VAULT [$v]: the message"
    no_op_call "HUB_OP_VAULT [$v]"; clean "HUB_OP_VAULT [$v]" "$S/out" "$S/err"; done
  printf 'HUB_SECRET_STORE=1password\n' > hub.conf; bin/secret --has api-token 2> "$S/err"; assert_eq "$?" 1 "HUB_OP_VAULT unset"
  assert_contains "$S/err" "needs HUB_OP_VAULT in hub.conf" "HUB_OP_VAULT unset: the message"
  conf; reset_op; touch "$O/locked"
  for a in api-token "--has api-token" --list; do bin/secret $a > "$S/out" 2> "$S/err"; assert_eq "$?" 5 "locked: bin/secret $a"
    assert_contains "$S/err" "1Password is locked or not signed in: unlock the app, approve the prompt, run again" "locked: the message ($a)"
    clean "locked ($a)" "$S/out" "$S/err"; done
  reset_op; printf 20 > "$O/sleep.vault"; HUB_OP_TIMEOUT=1 bin/secret api-token > "$S/out" 2> "$S/err"; assert_eq "$?" 5 "deadline passed"
  assert_contains "$S/err" "1Password did not answer in 1 s" "deadline: the message"; clean "deadline" "$S/out" "$S/err"
  conf Elsewhere; reset_op; bin/secret api-token > "$S/out" 2> "$S/err"; assert_eq "$?" 1 "no such vault"
  assert_contains "$S/err" "no vault named Elsewhere" "no such vault: the message"; clean "no such vault" "$S/out" "$S/err"
  calls | grep -q '^read' && fail "no read after the vault check failed: $(calls)"
  conf; reset_op; bin/secret nope > "$S/out" 2> "$S/err"; assert_eq "$?" 1 "item not found"
  assert_contains "$S/err" "nope not stored (add ade.hub.nope in 1Password)" "item not found: the message"; clean "item not found" "$S/out" "$S/err"
  # an item that is there but has no field password is not called missing
  reset_op; touch "$O/nofield.ade.hub.second"; bin/secret second > "$S/out" 2> "$S/err"; assert_eq "$?" 1 "an item without the field"
  grep -q 'not stored' "$S/err" && fail "an item that is there is not called missing: $(cat "$S/err")"
  assert_contains "$S/err" "ade.hub.second" "names the item"; clean "no field" "$S/out" "$S/err"; reset_op
}
deadline() {   # AC7
  local c t0 el p
  conf
  for c in vault read list; do reset_op; printf 20 > "$O/sleep.$c"
    if [ "$c" = list ]; then a="--has api-token"; else a=api-token; fi
    t0=$SECONDS; HUB_OP_TIMEOUT=1 bin/secret $a > "$S/out" 2> "$S/err"; rc=$?; el=$((SECONDS - t0))
    assert_eq "$rc" 5 "a stand-in that sleeps in $c is stopped"
    [ "$el" -le 10 ] || fail "the deadline holds for $c: $el s"
    assert_contains "$S/err" "1Password did not answer in 1 s" "the deadline message ($c)"; clean "deadline ($c)" "$S/out" "$S/err"
    for p in $(cat "$O/pids"); do n=0; while kill -0 "$p" 2>/dev/null && [ "$n" -lt 30 ]; do sleep 0.1; n=$((n + 1)); done
      kill -0 "$p" 2>/dev/null && fail "the op past its deadline is still running ($c)"; done
  done
  for t in 0 301 abc -1 1.5 ' 3' 1000 '30 s'; do reset_op; HUB_OP_TIMEOUT="$t" bin/secret api-token > "$S/out" 2> "$S/err"
    assert_eq "$?" 2 "HUB_OP_TIMEOUT=[$t] exits 2"; assert_contains "$S/err" "HUB_OP_TIMEOUT" "names HUB_OP_TIMEOUT [$t]"
    no_op_call "HUB_OP_TIMEOUT=[$t]"; assert_eq "$(cat "$S/out")" "" "no output [$t]"; done
  assert_eq "$(lib op_secs)" 30 "the default deadline is 30 s"; assert_eq "$(HUB_OP_TIMEOUT=300 lib op_secs)" 300 "300 s is the most"
  reset_op; got="$(HUB_OP_TIMEOUT=5 bin/secret api-token 2>/dev/null)"; [ "$got" = "$VAL" ] || fail "a good HUB_OP_TIMEOUT reads"
}
agent_session() {   # AC8
  conf; reset_op
  got="$(CLAUDE_CODE_SESSION_ID=t bin/secret api-token 2> "$S/err")"; assert_eq "$?" 0 "get in an agent session"
  [ "$got" = "$VAL" ] || fail "the value in an agent session"
  item Private ade.hub.ssh.box "$VAL2"; reset_op
  CLAUDE_CODE_SESSION_ID=t bin/secret ssh.box > "$S/out" 2> "$S/err"; assert_eq "$?" 1 "ssh.* is refused in an agent session"
  assert_contains "$S/err" "server password" "says why"; no_op_call "ssh.* in an agent session"; clean "ssh.*" "$S/out" "$S/err"
  rm -f "$O/items/Private/ade.hub.ssh.box"
  # the same item by another spelling (fix round M1): a service ending in .ssh (from the environment, or from a hub.conf
  # through HUB=) or the name in another case is still a server password; none reaches op
  item Private ade.hub.ssh.prod "$VAL2"; mkdir -p "$S/hub2"
  printf 'HUB_SECRET_STORE=1password\nHUB_OP_VAULT=Private\nHUB_KEYCHAIN_SERVICE=hub.ssh\n' > "$S/hub2/hub.conf"
  reset_op; CLAUDE_CODE_SESSION_ID=t AGENT_KEYCHAIN_SERVICE=hub.ssh bin/secret prod > "$S/out" 2> "$S/err"; sshref $? "a service ending in .ssh"
  reset_op; CLAUDE_CODE_SESSION_ID=t HUB="$S/hub2" bin/secret prod > "$S/out" 2> "$S/err"; sshref $? "HUB= with a service ending in .ssh"
  for n in Ssh.prod SSH.prod; do reset_op; CLAUDE_CODE_SESSION_ID=t bin/secret "$n" > "$S/out" 2> "$S/err"; sshref $? "$n"; done
  rm -f "$O/items/Private/ade.hub.ssh.prod" "$S/hub2/hub.conf"
  reset_op; printf 20 > "$O/sleep.read"; t0=$SECONDS; CLAUDE_CODE_SESSION_ID=t HUB_OP_TIMEOUT=1 bin/secret api-token > "$S/out" 2> "$S/err"; rc=$?
  assert_eq "$rc" 5 "the deadline holds in an agent session"; [ $((SECONDS - t0)) -le 10 ] || fail "stopped in time in an agent session"
  clean "agent session deadline" "$S/out" "$S/err"; reset_op
}
keys_set_line() {   # AC9
  conf; reset_op; : > "$STORE"
  out="$(printf '%s\n' "$VAL" | { bin/keys set deepseek 2> "$S/err"; echo "rc=$?"; cat; })"
  printf '%s\n' "$out" | grep -qx 'rc=3' || fail "bin/keys set exits 3: $out"
  printf '%s\n' "$out" | grep -qxF -- "$VAL" || fail "bin/keys set read the value"
  assert_contains "$S/err" "add the item ade.hub.deepseek-api-key in the 1Password app (field password); bin/secret never passes a value to op" "the 1Password line"
  grep -q 'stored in' "$S/err" && fail "bin/keys set says stored: $(cat "$S/err")"
  no_op_call "bin/keys set"; [ ! -e "$O/items/Private/ade.hub.deepseek-api-key" ] || fail "stored in 1Password"
  [ ! -s "$STORE" ] || fail "stored in the Keychain"; [ ! -e "$HOME/.config/ade/secrets" ] || fail "stored in the file store"
  clean "bin/keys set" "$S/err"
}
keys_own_note() {   # SP4 review: a secret under a tool's bare name is named; here it is removed in the app, not by --forget
  conf; reset_op; item Private ade.hub.minimax "$VAL"
  bin/keys > "$S/out" 2> "$S/err"; assert_eq "$?" 0 "bin/keys lists"
  assert_contains "$S/out" "stored as minimax: bin/secret minimax reads it, remove it in the 1Password app" "the list's note"
  bin/keys forget minimax > "$S/out2" 2> "$S/err2"; assert_contains "$S/err2" "remove it in the 1Password app" "forget's note"
  clean "the note" "$S/out" "$S/err" "$S/out2" "$S/err2"; rm -f "$O/items/Private/ade.hub.minimax"; reset_op
}
doctor_op() {   # AC10
  conf; reset_op
  out="$(PATH="$S/bin:$NOOP" DOCTOR_OFFLINE=1 bin/doctor 2>&1)"; assert_eq "$?" 0 "doctor exits 0"
  printf '%s\n' "$out" | grep -qE '^OK +secrets +1Password, vault Private .*op vault list' || fail "op vault list ok: $(printf '%s\n' "$out" | grep -i secret)"
  calls | grep -vx 'vault list --format json' && fail "doctor asks op vault list only: $(calls)"
  clean "doctor ok" - <<< "$out"
  touch "$O/locked"; out="$(PATH="$S/bin:$NOOP" DOCTOR_OFFLINE=1 bin/doctor 2>&1)"
  printf '%s\n' "$out" | grep -qE '^WARN +secrets +1Password is locked or not signed in' || fail "locked: WARN: $(printf '%s\n' "$out" | grep -i secret)"
  clean "doctor locked" - <<< "$out"; reset_op
  printf 20 > "$O/sleep.vault"; out="$(PATH="$S/bin:$NOOP" HUB_OP_TIMEOUT=1 DOCTOR_OFFLINE=1 bin/doctor 2>&1)"
  printf '%s\n' "$out" | grep -qE '^WARN +secrets +1Password did not answer in 1 s' || fail "no answer: WARN: $(printf '%s\n' "$out" | grep -i secret)"
  reset_op; out="$(PATH="$NOOP" DOCTOR_OFFLINE=1 bin/doctor 2>&1)"
  printf '%s\n' "$out" | grep -qE '^WARN +secrets +HUB_SECRET_STORE=1password, but the op command is not installed' || fail "op missing: WARN: $(printf '%s\n' "$out" | grep -i secret)"
  clean "doctor op missing" - <<< "$out"; reset_op
}

ALL="store_accepted get_by_reference has_list_names_only set_and_forget_refuse no_value_anywhere failures deadline agent_session keys_set_line keys_own_note doctor_op"
for t in ${@:-$ALL}; do "$t"; done
[ ! -e "$O/unexpected" ] || fail "unexpected op calls: $(cat "$O/unexpected")"
echo ok
