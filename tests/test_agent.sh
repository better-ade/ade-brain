#!/bin/bash
# bin/agent's printer (bin/agent.py): what a delegated run's output may show. Stories SP2 and SP4: the vendors' key shapes.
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
  # a key after an explicit name is hidden even with no digit (SP2 fix round); a bare "bearer <word>" still needs one
  local D; D="$(python3 -c 'import secrets, string; print("".join(secrets.choice(string.ascii_letters) for _ in range(14)))')"
  for l in "x-api-key: $D" "Authorization: Bearer $D" "MOONSHOT_API_KEY=$D" "ANTHROPIC_AUTH_TOKEN='$D'"; do
    out="$(printf '%s\n' "$l" | redact)"; printf '%s' "$out" | grep -qF -- "$D" && fail "a digit-free key is shown: [$out]"
    printf '%s' "$out" | grep -qF '<hidden key>' || fail "a digit-free key is hidden: [$out]"
  done
  assert_eq "$(printf 'call the bearer whenever\n' | redact)" "call the bearer whenever" "a bare bearer word with no digit stays"
  # JSON-quoted names
  for l in "\"ANTHROPIC_AUTH_TOKEN\": \"$K1\"" "{\"x-api-key\":\"$K2\"}" "{\"DASHSCOPE_API_KEY\": \"$D\"}"; do
    out="$(printf '%s\n' "$l" | redact)"
    for k in "$K1" "$K2" "$D"; do printf '%s' "$out" | grep -qF -- "$k" && fail "a JSON-quoted key is shown: [$out]"; done
    printf '%s' "$out" | grep -qF '<hidden key>' || fail "a JSON-quoted key is hidden: [$out]"
  done
}

# SP4 AC5: neither Z.ai nor MiniMax documents a key shape (engines.md), so their keys are hidden wherever they are named
# as one, whatever they look like: short, dotted, or with the characters a token may hold
glm_minimax_redaction() {
  local G1 G2 M1 M2 out k l
  G1="$(aln 11)4"; G2="$(aln 12)7.$(aln 9)"; M1="$(aln 9)2"; M2="$(aln 10)5.$(aln 8)_$(aln 6)-$(aln 5)"
  out="$(printf 'x-api-key: %s\nAuthorization: Bearer %s\nZAI_API_KEY=%s\nGLM_API_KEY: %s\nMINIMAX_API_KEY="%s"\nANTHROPIC_AUTH_TOKEN=%s\n{"ANTHROPIC_AUTH_TOKEN": "%s"}\nBearer %s\n' \
    "$G1" "$M2" "$G2" "$G1" "$M2" "$M1" "$G2" "$M1" | redact)"
  for k in "$G1" "$G2" "$M1" "$M2" "${G2#*.}" "${M2#*.}"; do printf '%s' "$out" | grep -qF -- "$k" && fail "a key is shown: $k in [$out]"; done
  assert_eq "$(printf '%s\n' "$out" | grep -c '<hidden key>')" "8" "each key is hidden [$out]"
  for l in "x-api-key: <hidden key>" "ZAI_API_KEY=<hidden key>" "GLM_API_KEY: <hidden key>" 'MINIMAX_API_KEY="<hidden key>"'; do
    printf '%s\n' "$out" | grep -qxF -- "$l" || fail "the name stays, only its value is hidden: [$l] in [$out]"; done
}

# SP5 AC8: an OpenRouter key is "sk-or-v1-" and 64 hex characters; hidden bare and named, its tail too
openrouter_redaction() {
  local O out l; O="sk-or-v1-$(hex 64)"; assert_eq "${#O}" "73" "the key's shape"
  out="$(printf 'it said %s\nAuthorization: Bearer %s\nOPENROUTER_API_KEY=%s\nx-api-key: %s\n{"ANTHROPIC_AUTH_TOKEN": "%s"}\n' "$O" "$O" "$O" "$O" "$O" | redact)"
  for l in "$O" "${O#sk-or-v1-}" "${O: -12}"; do printf '%s' "$out" | grep -qF -- "$l" && fail "an OpenRouter key is shown: $l in [$out]"; done
  assert_eq "$(printf '%s\n' "$out" | grep -c '<hidden key>')" "5" "each key is hidden [$out]"
}

# SP2 fix round: a long single line is redacted in linear time (it was quadratic)
redaction_is_linear() {
  local f t; f="$(mktemp)"
  for g in '"API_KEY="*3000' '"a"*240000' '"Bearer "*34000' '("A"*20+"."+"b"*20+" ")*5000' '"x-api-key: "*20000'; do
    python3 -c "print($g)" > "$f"
    t="$(python3 -c 'import subprocess, sys, time
s = time.time(); subprocess.run([sys.executable, "-I", sys.argv[1], "--redact"], stdin=open(sys.argv[2]), stdout=subprocess.DEVNULL, check=True)
print(int((time.time() - s) * 1000))' "$REPO/bin/agent.py" "$f")" || fail "redact failed on $g"
    [ "$t" -lt 1500 ] || fail "redacting $g took $t ms"
  done
  rm -f "$f"
}


ALL="kimi_qwen_redaction glm_minimax_redaction openrouter_redaction redaction_is_linear"
for c in ${*:-$ALL}; do "$c"; done
echo ok
