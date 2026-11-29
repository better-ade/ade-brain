#!/bin/bash
# bin/agent's printer (bin/agent.py): what a delegated run's output may show. Story SP2: Kimi and Qwen key shapes.
# bash tests/test_agent.sh [check ...] runs only the named checks (all of them by default). No vendor is reached.
. "$(dirname "$0")/helpers.sh"
redact() { python3 -I "$REPO/bin/agent.py" --redact; }
# fake keys, built at run time so no key-shaped literal sits in the repo
hex() { python3 -c 'import secrets, sys; print(secrets.token_hex(int(sys.argv[1]) // 2))' "$1"; }
aln() { python3 -c 'import secrets, string, sys; a = string.ascii_letters + string.digits; print("".join(secrets.choice(a) for _ in range(int(sys.argv[1]))))' "$1"; }

# SP2 AC5: Qwen (Model Studio) documents its key as "sk-..."; Kimi documents no shape, so a key is hidden wherever it is
# named as one (a key header, a Bearer token, a *_API_KEY or *_AUTH_TOKEN assignment), whatever its length
kimi_qwen_redaction() {
  local Q K1 K2 K3 out
  Q="sk-$(hex 32)"; K1="$(aln 12)7"; K2="$(aln 10)3"; K3="$(aln 9)1"
  out="$(printf 'qwen said %s\nx-api-key: %s\nAuthorization: Bearer %s\nMOONSHOT_API_KEY=%s\nANTHROPIC_AUTH_TOKEN="%s"\nDASHSCOPE_API_KEY: %s\n' \
    "$Q" "$K1" "$K2" "$K3" "$K1" "$K2" | redact)"
  local k; for k in "$Q" "$K1" "$K2" "$K3"; do printf '%s' "$out" | grep -qF -- "$k" && fail "a key is shown: $k in [$out]"; done
  assert_eq "$(printf '%s\n' "$out" | grep -c '<hidden key>')" "6" "each key is hidden [$out]"
  printf '%s' "$out" | grep -qF "x-api-key: <hidden key>" || fail "the header name stays, its value is hidden [$out]"
  printf '%s' "$out" | grep -qF "MOONSHOT_API_KEY=<hidden key>" || fail "the variable name stays [$out]"
  # ordinary prose and short words are not hidden
  assert_eq "$(printf 'the bearer of news; api key rotation is due\n' | redact)" "the bearer of news; api key rotation is due" "prose is untouched"
}

ALL="kimi_qwen_redaction"
for c in ${*:-$ALL}; do "$c"; done
echo ok
